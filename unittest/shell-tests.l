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

;;; 補完 (lisp/shell-complete.l)

(require "shell-complete")

(deftest shell-split-words ()
  "引用符とエスケープを除き、コマンド名の位置を見分ける"
  (flet ((try (string syntax)
	   (mapcar #'(lambda (w)
		       (list (ed::shell-word-text w) (and (ed::shell-word-command w) t)
			     (ed::shell-word-start w) (ed::shell-word-name w)))
		   (ed::shell-split-words string syntax))))
    (list (try "ls a\\ b/c" :sh)
	  (try "A=1 sudo ls|wc 'x y'/\"z" :sh)
	  (try "x 2>/dev/nu" :sh)
	  (try "cc --dir=/us" :sh)
	  (try "dir \"C:\\Program Files\\a" :cmd)
	  (try "a & " :cmd)
	  (try "" :cmd)))
  => ((("ls" t 0 0) ("a b/c" nil 3 8))
      (("1" nil 2 2) ("sudo" t 4 4) ("ls" t 9 9) ("wc" t 12 12) ("x y/z" nil 15 22))
      (("x" t 0 0) ("/dev/nu" nil 4 9))
      (("cc" t 0 0) ("/us" nil 9 10))
      (("dir" t 0 0) ("C:\\Program Files\\a" nil 4 22))
      (("a" t 0 0) ("" t 4 4))
      (("" t 0 0))))

(deftest shell-resolve-directory ()
  (let ((ed::*remote-file-handlers* nil)
	(ed::*remote-file-methods-regexp* nil)
	(ed::*remote-file-prefixes* nil))
    (register-remote-file-handler '("ssh") 'shell-tests--remote-handler)
    (mapcar #'(lambda (x) (apply #'ed::shell-resolve-directory x))
	  '(("src/../lib" "C:/a/" :cmd) ("..\\b" "C:/a/" :cmd) ("\\x" "D:/a/" :cmd)
	    ("d:" "C:/a/" :cmd) ("d:foo" "C:/a/" :cmd) ("../../.." "C:/a/" :cmd)
	    ("/c/foo" "D:/a/" :sh)
	    ("/etc" "/ssh:h:/tmp/" :sh) ("a" "/ssh:u@h#22|sudo:root@h:/tmp/" :sh)
	    ("~" "/ssh:h:/tmp/" :sh) ("../x" "/ssh:h:~/a/" :sh) (".." "/ssh:h:" :sh)
	    ("../etc" "//wsl$/Ubuntu/usr/" :sh) ("/" "//wsl.localhost/Ubuntu" :sh))))
  => ("C:/a/lib/" "C:/b/" "D:/x/" "d:/" nil "C:/" "c:/foo/"
      "/ssh:h:/etc/" "/ssh:u@h#22|sudo:root@h:/tmp/a/" "/ssh:h:~/" "/ssh:h:~/x/" "/ssh:h:../"
      "//wsl$/Ubuntu/etc/" "//wsl.localhost/Ubuntu/"))

(deftest shell-wsl-names ()
  "Windows で使えない文字を含む WSL のファイルの名前は、U+F000 を足した文字で表す"
  (let* ((name "a\"*:<>?\\|日本")
	 (path (ed::shell-resolve-directory name "//wsl$/Ubuntu/" :sh)))
    (list (string-match "[\"*:<>?\\|]" path)
	  (string= (ed::shell-decode-wsl-name path) (concat "//wsl$/Ubuntu/" name "/"))
	  (ed::shell-decode-wsl-name "普通.txt")))
  => (nil t "普通.txt"))

(deftest shell-directory-commands ()
  "分からない移動先と、( ) の中は無視する"
  (append
   (mapcar #'(lambda (x) (ed::shell-directory-commands x :sh))
	   '("cd" "cd /a && make; cd -" "pushd x\\ y" "popd" "(cd /tmp; ls)" "cd $X" "echo cd /a"
	     "A=1 cd -P 'b c'" "cd a b"))
   (mapcar #'(lambda (x) (ed::shell-directory-commands x :cmd))
	   '("cd" "cd.." "cd\\a" "CD /D d:\\x y" "d:" "cd %TEMP%")))
  => (((:cd "~")) ((:cd "/a") (:cd "-")) ((:pushd "x y")) ((:popd nil)) nil nil nil
      ((:cd "b c")) nil
      ((:cd nil)) ((:cd "..")) ((:cd "\\a")) ((:cd "d:\\x y")) ((:cd "d:")) nil))

(deftest shell-prompt-directory ()
  (with-temp-buffer
    (mapcar #'(lambda (x)
		(erase-buffer (selected-buffer))
		(insert "前の行\n" (car x))
		(ed::shell-prompt-directory (point) (second x)))
	    '(("C:\\a b>" :cmd) ("PS D:\\x> " :powershell) (">" :cmd)
	      ("u@h:~$ " :sh) ("(venv) u@h:/a b# " :sh) ("h:~/.../c$ " :sh) ("bash-5.1$ " :sh)
	      ("[u@h tmp]$ " :sh) ("Password: " :sh))))
  => ("C:\\a b" "D:\\x" nil "~" "/a b" nil nil nil nil))

(defun shell-tests--delete-directory (dir)
  (dolist (name (directory dir))
    (if (string-match "/$" name)
	(shell-tests--delete-directory (concat dir name))
      (delete-file (concat dir name))))
  (delete-directory dir))

(defmacro with-shell-complete-tests ((&rest names) &body body)
  "NAMES のファイル (/ で終わればフォルダ) がある一時フォルダに cd した cmd.exe で、BODY を
実行する。"
  `(with-shell-tests ()
     (let* ((root (append-trail-slash (truename (make-temp-file-name nil nil nil t))))
	    (names ',names))
       (flet ((tab (string)
		;; 入力中の行を STRING にして TAB を押す
		(goto-char (point-max))
		(delete-region (shell-tests--marker) (point-max))
		(insert string)
		(shell-tests--keys #\TAB)))
	 (unwind-protect
	     (progn
	       (dolist (name names)
		 (if (string-match "/$" name)
		     (create-directory (concat root name))
		   (with-open-file (s (concat root name) :direction :output))))
	       (insert "cd /d \"" (map-slash-to-backslash root) "\"")
	       (shell-tests--keys #\RET)
	       (shell-tests--wait (concat (regexp-quote
					   (string-right-trim
					    "\\" (map-slash-to-backslash root)))
					  "\\\\?>$"))
	       (goto-char (point-max))
	       (progn ,@body))
	   ;; シェルのカレントディレクトリになっているフォルダは消せない
	   (shell-tests--stop (selected-buffer))
	   ;; 終わった直後は、まだ消せないことがある
	   (dotimes (i 50)
	     (when (ignore-errors (shell-tests--delete-directory root) t)
	       (return))
	     (sit-for 0.1)))))))

(deftest shell-complete-file-names-in-cmd ()
  "プロンプトに出ているフォルダから補完する。大文字と小文字は区別せず、記号は引用符で囲む"
  (with-shell-complete-tests ("alpha1.txt" "alpha2.txt" "Beta.txt" "dir1/" "dir1/in&side.txt"
			      "my file.txt" "日本語 名.txt" ".hidden" "50%TEMP%.txt")
    (list (tab "type a") (tab "type alpha1") (tab "type b") (tab "type DI")
	  (tab "type dir1\\") (tab "type dir1/i") (tab "type my") (tab "type \"my f")
	  (tab "type 日") (tab "type .h") (tab "type none") (tab "type 50")
	  (tab "cd ") (tab "type x>al") (tab "echo a&type be")))
  => ("type alpha" "type alpha1.txt " "type Beta.txt " "type dir1\\"
      "type \"dir1\\in&side.txt\" " "type \"dir1\\in&side.txt\" " "type \"my file.txt\" "
      "type \"my file.txt\" " "type \"日本語 名.txt\" " "type .hidden " "type none" "type 50"
      "cd dir1\\" "type x>alpha" "echo a&type Beta.txt "))

(deftest shell-complete-commands-in-cmd ()
  "最初の単語は、内部コマンド、カレントディレクトリ、PATH から補完する"
  (with-shell-complete-tests ("zqtool1.bat" "zqdata.txt" "zzz.txt")
    (list (tab "zqt") (tab "zqtool1.b") (tab "xcop") (tab "mkl") (tab "zzz") (tab "dir zqt")))
  => ("zqtool1 " "zqtool1.bat " "xcopy " "mklink " "zzz.txt " "dir zqtool1.bat "))

(deftest shell-complete-variables-in-cmd ()
  (with-shell-complete-tests ()
    (list (string-upcase (tab "echo %COMSP") :start 5)
	  (string-upcase (tab "cd %SystemRoo") :start 3) (string-match "^dir %SystemRoot%\\\\System32\\\\$"
								  (tab "dir %SystemRoot%\\system32"))
	  (tab "echo 100%")))
  => ("echo %COMSPEC%" "cd %SYSTEMROOT%\\" 0 "echo 100%"))

(deftest shell-complete-follows-cd-without-prompt ()
  "プロンプトからフォルダが分からなければ、cd をたどる。失敗した cd は無視する"
  (with-shell-complete-tests ("sub/" "sub/inner.txt" "top.txt")
    (insert "prompt $G")
    (shell-tests--keys #\RET)
    (shell-tests--wait "^>$")
    (setq ed::*shell-directory* root)
    (let (r)
      (flet ((send (string)
	       (goto-char (point-max))
	       (delete-region (shell-tests--marker) (point-max))
	       (insert string)
	       (shell-tests--keys #\RET)
	       (sit-for 0.3)
	       (do-events)))
	(push (tab "type i") r)
	(send "cd sub") (push (tab "type i") r)
	(send "cd nonexistent") (push (tab "type i") r)
	(send "cd ..") (push (tab "type t") r)
	(send "pushd sub") (push (tab "type i") r)
	(send "popd") (push (tab "type t") r))
      (nreverse r)))
  => ("type i" "type inner.txt " "type inner.txt " "type top.txt " "type inner.txt "
      "type top.txt "))

(deftest shell-complete-outside-input ()
  "前の出力の中と、終わったシェルでは、何も変えない"
  (with-shell-tests ()
    (let ((before (buffer-substring (point-min) (point-max))))
      (goto-char (point-min))
      (command-execute (string #\TAB))
      (shell-tests--stop (selected-buffer))
      (goto-char (point-max))
      (let ((text (buffer-substring (point-min) (point-max))))
	(list (and (string-match (concat "^" (regexp-quote before)) text) t)
	      (handler-case (shell-complete) (error () :error))
	      (string= text (buffer-substring (point-min) (point-max)))))))
  => (t :error t))

(defvar *shell-tests-remote-files* nil)

(defun shell-tests--remote-handler (operation &rest args)
  (let ((name (car args)))
    (case operation
      (:shell-buffer-p t)
      (:buffer-directory "/fake:h:/home/u/")
      (:connected-p t)
      (:filer-directory-p (and (assoc name *shell-tests-remote-files* :test #'string=) t))
      (:complete
       (let* ((dir (string-right-trim "." name))
	      (dots (and (string/= dir name) t)))
	 (values nil
		 (remove-if #'(lambda (x) (not (eq dots (char= (char x 0) #\.))))
			    (cdr (assoc dir *shell-tests-remote-files* :test #'string=)))
		 ""))))))

(defmacro with-shell-remote-tests (&body body)
  "リモートのシェルに見せかけたバッファで BODY を実行する (中身は cmd.exe)。"
  `(let ((ed::*remote-file-handlers* nil)
	 (ed::*remote-file-methods-regexp* nil)
	 (ed::*remote-file-prefixes* nil)
	 (*shell-tests-remote-files*
	  '(("/fake:h:/home/u/" "a b.txt" "A.txt" "sub/" "it's" "$(reboot)" "x;y" "esc\x1b" "-rf"
	     ".profile")
	    ("/fake:h:/home/u/sub/" "deep")
	    ("/fake:h:~/" "home.txt")
	    ("/fake:h:/usr/bin/" "zqless" "zqmore" "zqdir/"))))
     (with-shell-tests ()
       (register-remote-file-handler '("fake") 'shell-tests--remote-handler)
       (flet ((tab (string)
		(goto-char (point-max))
		(delete-region (shell-tests--marker) (point-max))
		(insert string)
		(shell-tests--keys #\TAB)))
	 (setq ed::*shell-directory* nil)
	 ,@body))))

(deftest shell-complete-remote ()
  "リモートのファイルで補完する。大文字と小文字を区別し、記号はエスケープする"
  (with-shell-remote-tests
    (list (tab "cat a") (tab "cat 'a") (tab "cat \"a") (tab "cat A") (tab "cat i") (tab "cat 'i")
	  (tab "cat \"\\$") (tab "cat \\$") (tab "cat x") (tab "cat esc") (tab "cat .p")
	  (tab "cat sub/") (tab "cat s") (tab "cat ~/h") (tab "cat $HOME/h") (tab "cat ~")
	  (tab "zq") (tab "zql") (tab "echo $HOM") (tab "echo ${HOM") (tab "echo $NOPE")
	  (tab "cat $NOPE/h")))
  => ("cat a\\ b.txt " "cat 'a b.txt' " "cat \"a b.txt\" " "cat A.txt " "cat it\\'s "
      "cat 'it'\\''s' " "cat \"\\$(reboot)\" " "cat \\$\\(reboot\\) " "cat x\\;y " "cat esc"
      "cat .profile " "cat sub/deep " "cat sub/" "cat ~/home.txt " "cat $HOME/home.txt "
      "cat ~/" "zq" "zqless " "echo $HOME/" "echo ${HOME}/" "echo $NOPE" "cat $NOPE/h"))

(deftest shell-complete-remote-follows-cd ()
  (with-shell-remote-tests
    (flet ((after (&rest commands)
	     (setq ed::*shell-directory* nil
		   ed::*shell-directory-commands* (reverse commands))
	     (list (tab "cat d") (tab "cat ho"))))
      (list (after "cd sub") (after "cd nope" "cd sub") (after "cd sub" "cd") (after "cd sub" "cd -" "cd sub"))))
  => (("cat deep " "cat ho") ("cat deep " "cat ho") ("cat d" "cat home.txt ")
      ("cat deep " "cat ho")))

(deftest shell-complete-list-window ()
  "候補の一覧を表示してもシェルのウィンドウのままで、送るか 1 つに決まると一覧を閉じる"
  (with-shell-complete-tests ("alpha1.txt" "alpha2.txt")
    (delete-other-windows)
    (flet ((state () (list (and (ed::completion-list-window) t) (count-windows)
			   (buffer-name (selected-buffer)) (shell-tests--input))))
      (let ((*popup-completion-list-default* nil)
	    (name (buffer-name (selected-buffer)))
	    r)
	(insert "type alpha")
	(shell-complete)
	(push (state) r)
	(insert "1")
	(shell-complete)
	(push (state) r)
	(tab "type alpha")
	(shell-complete)
	(push (state) r)
	(shell-tests--keys #\C-a #\C-k #\RET)
	(push (state) r)
	(mapcar #'(lambda (x) (list (first x) (second x) (string= (third x) name) (fourth x)))
		(nreverse r)))))
  => ((t 2 t "type alpha") (nil 1 t "type alpha1.txt ") (t 2 t "type alpha") (nil 1 t "")))

(defun shell-tests--select (name &optional direct)
  "候補の一覧に移り、NAME の上で RET を押す。キー入力ではエラーが分からないので、DIRECT なら
コマンドを直接呼ぶ。"
  (set-window (ed::completion-list-window))
  (goto-char (point-min))
  (scan-buffer name)
  (if direct
      (ed::completion-list-copy)
    (command-execute (string #\RET))))

(deftest shell-complete-select-from-list ()
  "一覧で RET を押すと、その候補を引用符なども付けて入力し、一覧を閉じてシェルに戻る"
  (with-shell-complete-tests ("al one.txt" "al&two.txt" "al3/")
    (delete-other-windows)
    (let ((*popup-completion-list-default* nil)
	  (shell-buffer (selected-buffer)))
      (mapcar #'(lambda (x)
		  (goto-char (point-max))
		  (delete-region (shell-tests--marker) (point-max))
		  (insert (car x))
		  (shell-complete)
		  (shell-tests--select (second x))
		  (list (eq (selected-buffer) shell-buffer) (count-windows) (eobp)
			(shell-tests--input)))
	      '(("type al" "al one") ("type al" "al&two") ("cd & dir al" "al3") ("type \"al" "al&two")))))
  => ((t 1 t "type \"al one.txt\" ") (t 1 t "type \"al&two.txt\" ") (t 1 t "cd & dir al3\\")
      (t 1 t "type \"al&two.txt\" ")))

(deftest shell-complete-select-after-change ()
  "一覧を出したあとで入力が変わっていたら、選んでも何も変えない。見出しの行も選べない"
  (with-shell-complete-tests ("alpha1.txt" "alpha2.txt")
    (delete-other-windows)
    (let ((*popup-completion-list-default* nil)
	  window
	  r)
      (insert "type alpha")
      (shell-complete)
      (setq window (selected-window))
      (push (handler-case (shell-tests--select "Possible" t) (error () :error)) r)
      (set-window window)
      (insert "x")
      (push (handler-case (shell-tests--select "alpha1" t) (error () :error)) r)
      (set-window window)
      (push (shell-tests--input) r)
      (delete-other-windows)
      (nreverse r)))
  => (:error :error "type alphax"))

(deftest minibuffer-completion-list-still-works ()
  "シェルで一覧を使ったあとも、ほかの一覧に選ぶ関数が残らない"
  (with-shell-complete-tests ("alpha1.txt" "alpha2.txt")
    (delete-other-windows)
    (let ((*popup-completion-list-default* nil) r)
      (flet ((fn () (save-excursion (set-buffer " *Completion*")
			       (and ed::*completion-select-function* t))))
	(insert "type alpha")
	(shell-complete)
	(push (fn) r)
	(print-completion-list (list "x" "y") nil "")
	(push (fn) r))
      (delete-other-windows)
      (nreverse r)))
  => (t nil))

(deftest shell-default-directory-follows-cd ()
  "ローカルのシェルでは、default-directory が cd に合わせて変わる"
  (with-shell-complete-tests ("sub dir/" "sub dir/inner/")
    (let (r)
      (flet ((dir ()
	       (ed::shell-track-directory)
	       (let ((d (default-directory)))
		 (if (eql (string-not-equal root d) (length root))
		     (subseq d (length root))
		   (if (string-equal root d) :root d))))
	     (send (string regexp)
	       (goto-char (point-max))
	       (insert string)
	       (shell-tests--keys #\RET)
	       (shell-tests--wait regexp)
	       (goto-char (point-max))))
	(push (dir) r)
	(send "cd \"sub dir\"" "sub dir>$") (push (dir) r)
	(send "cd nonexistent" "sub dir>$") (push (dir) r)
	(send "cd inner" "inner>$") (push (dir) r)
	;; 自分で変えたものは、次に cd するまで変えない
	(set-default-directory root) (push (dir) r)
	(send "cd .." "inner>cd \\.\\.\n+.*sub dir>$") (push (dir) r)
	(send "cd /d C:\\" "^C:\\\\>$") (push (dir) r))
      (nreverse r)))
  => (:root "sub dir/" "sub dir/" "sub dir/inner/" :root "sub dir/" "C:/"))

(deftest shell-find-file-starts-at-current-directory ()
  "リモートのシェルでは、C-x C-f などの既定のディレクトリが cd に合わせて変わる。
使えるかどうかは、拡張の関数に従う"
  (let ((*minibuffer-default-directory-function*
	 #'(lambda (buffer type) (and (eq type :file-name-list) "/fake:h:/home/u/")))
	(ed::*shell-original-default-directory-function* nil))
    (with-shell-remote-tests
      (ed::shell-mode)
      (flet ((dir (type) (funcall *minibuffer-default-directory-function*
				  (selected-buffer) type)))
	(list (dir :file-name-list)
	      (progn (push "cd sub" ed::*shell-directory-commands*)
		     (list (remote-buffer-directory) (dir :file-name-list)
			   (remote-buffer-directory)))
	      (progn (push "cd nope" ed::*shell-directory-commands*) (dir :file-name-list))
	      (dir :exist-file-name)))))
  => ("/fake:h:/home/u/" ("/fake:h:/home/u/" "/fake:h:/home/u/sub/" "/fake:h:/home/u/sub/")
      "/fake:h:/home/u/sub/" nil))
