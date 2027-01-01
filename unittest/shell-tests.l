;;; -*- Mode: Lisp; Package: user; Encoding: utf-8 -*-
;;; shell-tests.l
;;;
;;; lisp/shell.l (M-x shell) のコマンドの履歴のテスト。本物の cmd.exe を動かし、
;;; 実際のキーで操作する。

(require "shell")

(defun shell-tests--wait (regexp &optional (count 1))
  "シェルの出力に REGEXP が COUNT 回現れるまで待つ。"
  (let ((limit (+ (get-internal-real-time)
		  (* 10 internal-time-units-per-second))))
    (loop
      (when (save-excursion
	      (goto-char (point-min))
	      (let ((n 0))
		(while (scan-buffer regexp :regexp t :no-dup (> n 0))
		  (incf n))
		(>= n count)))
	(return t))
      (when (> (get-internal-real-time) limit)
	(error "シェルの出力が届きません: ~A ~S" regexp
	       (buffer-substring (point-min) (point-max))))
      (sit-for 0.05)
      (do-events))))

(defun shell-tests--marker ()
  (marker-point (process-marker (buffer-process (selected-buffer)))))

(defun shell-tests--input ()
  "入力中の行"
  (buffer-substring (shell-tests--marker) (point-max)))

(defun shell-tests--keys (&rest keys)
  "KEYS (文字か文字列) を順に打ち、そのあとの入力中の行を返す。"
  (dolist (key keys)
    (command-execute (string key)))
  (shell-tests--input))

(defun shell-tests--stop (buffer)
  (let ((process (buffer-process buffer)))
    (when (and process (eq (process-status process) :run))
      (kill-process process)
      (while (eq (process-status process) :run)
	(sit-for 0.05)
	(do-events)))))

(defmacro with-shell-tests ((&rest history) &body body)
  "cmd.exe のシェルのバッファで BODY を実行する。HISTORY は古い順の履歴。"
  `(let ((ed::*shell-input-history* (make-hash-table :test #'equal))
	 (*eshell* "cmd.exe")
	 (*shell-mode-hook* nil))
     (save-window-excursion
       (save-excursion
	 (let ((buffer (create-new-buffer "*shell-tests*")))
	   (unwind-protect
	       (progn
		 (set-buffer buffer)
		 (ed::shell-mode)
		 (make-process (ed::resolve-command *eshell*) :output buffer)
		 (shell-tests--wait ">$")
		 (goto-char (point-max))
		 (mapc #'ed::shell-add-input-history ',history)
		 ,@body)
	     (shell-tests--stop buffer)
	     (delete-buffer buffer)))))))

(deftest shell-history-keys ()
  "M-p で古いほう、M-n で新しいほうに移る。端では空の行を通って反対の端に回る"
  (with-shell-tests ("a" "b" "c")
    (list (shell-tests--keys #\M-p) (shell-tests--keys #\M-p) (shell-tests--keys #\M-p)
	  (shell-tests--keys #\M-p) (shell-tests--keys #\M-p)
	  (shell-tests--keys #\M-n) (shell-tests--keys #\M-n) (shell-tests--keys #\M-n)
	  (eobp)))
  => ("c" "b" "a" "" "c" "" "a" "b" t))

(deftest shell-history-prefix-argument ()
  "前置引数の数だけ移る"
  (with-shell-tests ("a" "b" "c")
    (list (progn (shell-previous-input 2) (shell-tests--input))
	  (progn (shell-next-input 2) (shell-tests--input))
	  (progn (shell-previous-input 9) (shell-tests--input))))
  => ("b" "" "c"))

(deftest shell-history-empty ()
  "履歴がなければ、何も変えない。空白だけの入力も残る"
  (with-shell-tests ()
    (list (shell-tests--keys #\M-p) (shell-tests--keys #\M-n)
	  (shell-tests--keys #\SPC #\M-p)
	  (ed::shell-input-history)))
  => ("" "" " " nil))

(deftest shell-history-keeps-draft ()
  "入力の途中でたどり始めても、その入力に戻れる"
  (with-shell-tests ("a" "b")
    (list (shell-tests--keys #\x #\y #\M-p) (shell-tests--keys #\M-p)
	  (shell-tests--keys #\M-n #\M-n)
	  (ed::shell-input-history)))
  => ("b" "a" "xy" ("xy" "b" "a")))

(deftest shell-history-keeps-edited-command ()
  "履歴から出して書き換えたものも残り、たどっていた位置から続ける"
  (with-shell-tests ("a" "b" "c")
    (list (shell-tests--keys #\M-p #\M-p) (shell-tests--keys #\z #\M-p)
	  (ed::shell-input-history)))
  => ("b" "a" ("bz" "c" "b" "a")))

(deftest shell-history-restarts-from-blank-line ()
  "出したものをすべて消したら、一番新しいものから始める"
  (with-shell-tests ("a" "b" "c")
    (shell-tests--keys #\M-p #\M-p #\C-h #\M-p))
  => "c")

(deftest shell-history-from-old-line ()
  "前の出力の中にいても、入力中の行だけを置き換える"
  (with-shell-tests ("dir")
    (let ((before (buffer-substring (point-min) (point-max))))
      (goto-char (point-min))
      (shell-tests--keys #\M-p)
      (list (string= (concat before "dir") (buffer-substring (point-min) (point-max)))
	    (eobp))))
  => (t t))

(deftest shell-history-send ()
  "送ったコマンドが履歴に入る。同じものは 1 つにまとめ、空の行は入れない"
  (with-shell-tests ()
    (insert "echo on^e")
    (shell-tests--keys #\RET)
    (shell-tests--wait "^one$")
    (shell-tests--wait "^[A-Z]:.*>$")
    (goto-char (point-max))
    (insert "echo tw^o")
    (shell-tests--keys #\RET)
    (shell-tests--wait "^two$")
    (shell-tests--wait "^[A-Z]:.*>$")
    (goto-char (point-max))
    (shell-tests--keys #\RET)
    (let ((recalled (shell-tests--keys #\M-p #\M-p)))
      (shell-tests--keys #\RET)
      (shell-tests--wait "^one$" 2)
      (list recalled (ed::shell-input-history) (shell-tests--keys #\M-p))))
  => ("echo on^e" ("echo on^e" "echo tw^o") "echo on^e"))

(deftest shell-history-not-running ()
  "シェルが終わっていたら、バッファを変えずにエラーにする"
  (with-shell-tests ("a")
    (shell-tests--stop (selected-buffer))
    (let ((before (buffer-substring (point-min) (point-max))))
      (list (handler-case (shell-previous-input) (error () :error))
	    (string= before (buffer-substring (point-min) (point-max))))))
  => (:error t))

(deftest shell-history-per-buffer-name ()
  "履歴はバッファの名前ごとで、バッファを作り直しても残る。数は上限まで"
  (let ((ed::*shell-input-history* (make-hash-table :test #'equal))
	(*minibuffer-maximum-history-count* 2)
	(names '("*shell-tests-1*" "*shell-tests-2*")))
    (flet ((history (name &rest inputs)
	     (save-excursion
	       (set-buffer (get-buffer-create name))
	       (unwind-protect
		   (progn
		     (mapc #'ed::shell-add-input-history inputs)
		     (ed::shell-input-history))
		 (delete-buffer name)))))
      (list (history (first names) "a" "b" "c" "b" "  " "日本語 dir")
	    (history (second names))
	    (history (first names)))))
  => (("日本語 dir" "b") nil ("日本語 dir" "b")))

(deftest shell-beginning-of-line ()
  "C-a は、入力中の行ではコマンドの先頭に移る。続けて押しても動かない。プロンプトの中では行頭"
  (with-shell-tests ("dir")
    (flet ((offset () (- (point) (shell-tests--marker))))
      (list (progn (shell-tests--keys #\C-a) (offset))
	    (progn (insert "日本語 abc") (shell-tests--keys #\C-a) (offset))
	    (progn (shell-tests--keys #\C-a) (offset))
	    (progn (backward-char 1) (shell-tests--keys #\C-a) (bolp))
	    (progn (goto-char (point-max)) (shell-tests--keys #\C-a) (offset))
	    (shell-tests--keys #\C-k)
	    (progn (shell-tests--keys #\M-p #\C-a) (offset)))))
  => (0 0 0 t 0 "" 0))

(deftest shell-beginning-of-line-elsewhere ()
  "ほかの行、入力の 2 行目、終わったシェルでは、行頭に移る"
  (with-shell-tests ()
    (flet ((c-a () (command-execute (string #\C-a)) (bolp)))
      (list (progn (goto-char (point-min)) (goto-eol) (c-a))
	    (current-line-number)
	    (progn (goto-char (point-max)) (insert "abc\ndef") (c-a))
	    (looking-at "def")
	    (progn (shell-tests--stop (selected-buffer))
		   (goto-char (point-max)) (insert "xyz") (c-a)))))
  => (t 1 t t t))

(deftest shell-beginning-of-line-old-prompts ()
  "前に送った行でも、コマンドの先頭に移る。> や % を含む出力の行では行頭に移る"
  (with-shell-tests ()
    (flet ((send (string)
	     (goto-char (point-max))
	     (insert string)
	     (shell-tests--keys #\RET))
	   (c-a-at (regexp)
	     ;; REGEXP の行の終わりで C-a を押し、そこから行末までを返す
	     (goto-char (point-min))
	     (scan-buffer regexp :regexp t)
	     (goto-eol)
	     (command-execute (string #\C-a))
	     (buffer-substring (point) (save-excursion (goto-eol) (point)))))
      (send "echo 100%^ a^>b")
      (shell-tests--wait "^100% a>b$")
      (shell-tests--wait "^[A-Z]:.*>$")
      (send "")
      (shell-tests--wait "^[A-Z]:.*>$" 2)
      (send "echo tw^o")
      (shell-tests--wait "^two$")
      (shell-tests--wait "^[A-Z]:.*>$" 2)
      (let ((r (list (c-a-at ">echo 100")
		     (c-a-at "^100%")
		     (list (c-a-at "^[A-Z]:.*>$") (bolp))
		     (c-a-at ">echo tw"))))
	;; 前の行から送り直した行
	(shell-tests--keys #\RET)
	(shell-tests--wait "^two$" 2)
	(goto-char (point-max))
	(scan-buffer ">echo tw" :reverse t)
	(goto-eol)
	(command-execute (string #\C-a))
	(append r (list (looking-at "echo tw^o"))
		;; シェルが終わっても使える
		(progn
		  (shell-tests--stop (selected-buffer))
		  (list (c-a-at ">echo 100")))))))
  => ("echo 100%^ a^>b" "100% a>b" ("" nil) "echo tw^o" t "echo 100%^ a^>b"))

(deftest shell-beginning-of-line-respects-global-key ()
  "C-a がほかのことに使われていれば、シェルでも置き換えない"
  (flet ((key (command)
	   (let ((ed::*shell-mode-map* nil)
		 (old (lookup-keymap *global-keymap* #\C-a)))
	     (unwind-protect
		 (progn
		   (global-set-key #\C-a command)
		   (load-library "shell")
		   (lookup-keymap ed::*shell-mode-map* #\C-a))
	       (global-set-key #\C-a old)))))
    (list (key 'beginning-of-line) (key 'selection-whole-buffer)))
  => (shell-beginning-of-line nil))
