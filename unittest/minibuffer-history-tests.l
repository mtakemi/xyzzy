;;; -*- Mode: Lisp; Package: user; Encoding: utf-8 -*-
;;;
;;; This file is part of xyzzy.
;;;
;;; ミニバッファの履歴の検索 (lisp/minibuf.l の minibuffer-search-history) のテスト

(defvar *minibuffer-history-tests-files*
  '("C:/src/main.c" "D:/doc/memo.txt" "/ssh:dev:/home/a/Memo-remote.txt" "C:/src/memory.c"))

(defun minibuffer-history-tests--files (input &optional default)
  "ファイル名の履歴を INPUT で検索した結果を、順に並べて返す。"
  (mapcar #'(lambda (n) (nth n *minibuffer-history-tests-files*))
	  (ed::minibuffer-history-matches input *minibuffer-history-tests-files*
					  '*minibuffer-file-name-history* default)))

(defmacro minibuffer-history-tests--read (keys)
  "今のフォルダが C:/src/ のバッファで、ファイル名の入力に KEYS を打って確定した結果を返す。"
  `(let ((*minibuffer-file-name-history* (copy-list *minibuffer-history-tests-files*))
	 (ed:*minibuffer-enable-add-to-menu* nil)
	 (result nil))
     (declare (special *minibuffer-file-name-history* ed:*minibuffer-enable-add-to-menu*))
     (with-temp-buffer
       (set-default-directory (si:system-root))
       (setf (symbol-function 'minibuffer-history-tests--command)
	     #'(lambda ()
		 (interactive)
		 (setq result (read-file-name "File: "))))
       (let ((map (make-sparse-keymap)))
	 (define-key map #\F20 'minibuffer-history-tests--command)
	 (use-keymap map))
       (command-execute (concat (string #\F20) ,@keys (string #\RET))))
     result))

;; 先頭が一致するものが先、途中が一致するものが後。どちらも新しい順
(deftest minibuffer-history-prefix-first ()
  (minibuffer-history-tests--files "c:/src/mem")
  => ("C:/src/memory.c"))

(deftest minibuffer-history-partial ()
  (minibuffer-history-tests--files "memo")
  => ("D:/doc/memo.txt" "/ssh:dev:/home/a/Memo-remote.txt" "C:/src/memory.c"))

(deftest minibuffer-history-prefix-then-partial ()
  (mapcar #'(lambda (n) (nth n '("xfoo" "foo1" "yfoo" "foo2")))
	  (ed::minibuffer-history-matches "foo" '("xfoo" "foo1" "yfoo" "foo2")
					  '*minibuffer-buffer-name-history*))
  => ("foo1" "foo2" "xfoo" "yfoo"))

(deftest minibuffer-history-remote ()
  (list (minibuffer-history-tests--files "ssh:")
	(minibuffer-history-tests--files "remote")
	(minibuffer-history-tests--files "dev:/home"))
  => (("/ssh:dev:/home/a/Memo-remote.txt")
      ("/ssh:dev:/home/a/Memo-remote.txt")
      ("/ssh:dev:/home/a/Memo-remote.txt")))

(deftest minibuffer-history-backslash ()
  (minibuffer-history-tests--files "c:\\src\\")
  => ("C:/src/main.c" "C:/src/memory.c"))

;; 最初に入っていたディレクトリに続けて入力したら、入力した部分でも探す
(deftest minibuffer-history-default-directory ()
  (minibuffer-history-tests--files "C:/src/memo" "C:/src/")
  => ("C:/src/memory.c" "D:/doc/memo.txt" "/ssh:dev:/home/a/Memo-remote.txt"))

(deftest minibuffer-history-default-directory-remote ()
  (minibuffer-history-tests--files "/ssh:dev:/etc/memo" "/ssh:dev:/etc/")
  => ("D:/doc/memo.txt" "/ssh:dev:/home/a/Memo-remote.txt" "C:/src/memory.c"))

;; ディレクトリを自分で入力したら、その文字列だけで探す
(deftest minibuffer-history-other-directory ()
  (minibuffer-history-tests--files "D:/tmp/memo" "C:/src/")
  => nil)

;; 大文字と小文字の区別は、今までどおり
(deftest minibuffer-history-case ()
  (list (ed::minibuffer-history-matches "foo" '("Foo" "xfoo" "xFoo")
					'*minibuffer-search-string-history*)
	(ed::minibuffer-history-matches "." '("a.b" "ab") '*minibuffer-search-string-history*)
	(ed::minibuffer-history-matches "" '("a" "b") '*minibuffer-search-string-history*))
  => ((1) (0) (0 1)))

(deftest minibuffer-history-next-number ()
  (let ((m '(3 5 1)))
    (list (mapcar #'(lambda (n) (ed::minibuffer-next-history-number 'ed::up n m)) '(-1 3 5 1))
	  (mapcar #'(lambda (n) (ed::minibuffer-next-history-number 'ed::down n m)) '(-1 3 5 1))
	  (ed::minibuffer-next-history-number 'ed::up -1 nil)
	  (ed::minibuffer-next-history-number 'ed::up 4 m)
	  (ed::minibuffer-next-history-number 'ed::down 0 m)))
  => ((3 5 1 nil) (nil -1 3 5) nil 5 -1))

;; 実際のミニバッファで、今のフォルダ名が入ったところに続けて入力する
(deftest minibuffer-history-read-partial ()
  (minibuffer-history-tests--read ("doc/me" (string #\Up)))
  => "D:/doc/memo.txt")

(deftest minibuffer-history-read-remote ()
  (minibuffer-history-tests--read ("remote" (string #\Up)))
  => "/ssh:dev:/home/a/Memo-remote.txt")

;; ↑ で行き過ぎても ↓ で戻れて、最後は入力した文字列に戻る
(deftest minibuffer-history-read-back ()
  (minibuffer-history-tests--read ("memo" (string #\Up) (string #\Up) (string #\Down)))
  => "D:/doc/memo.txt")

(deftest minibuffer-history-read-restore ()
  (equal (minibuffer-history-tests--read ("memo" (string #\Up) (string #\Down)))
	 (merge-pathnames "memo" (si:system-root)))
  => t)

;; 検索しないたどり方 (C-Up) は、入力した文字列に関係なく 1 つずつたどる
(deftest minibuffer-history-read-no-search ()
  (minibuffer-history-tests--read ("zzz" (string #\C-Up) (string #\C-Up)))
  => "D:/doc/memo.txt")

;;; 履歴のインクリメンタルサーチ (C-r と C-s)。最後の RET で確定するので、検索を終える RET も
;;; 入れる。期待値は、Emacs 30.1 に同じ履歴とキーを与えて確かめたもの。

(deftest minibuffer-isearch-backward ()
  (minibuffer-history-tests--read ((string #\C-r) "memo" (string #\RET)))
  => "D:/doc/memo.txt")

(deftest minibuffer-isearch-backward-repeat ()
  (minibuffer-history-tests--read ((string #\C-r) "mem" (string #\C-r) (string #\C-r)
				   (string #\RET)))
  => "C:/src/memory.c")

;; 端で一度止まり、もう一度押すと反対の端から探す
(deftest minibuffer-isearch-backward-wrap ()
  (list (minibuffer-history-tests--read ((string #\C-r) "mem" (string #\C-r) (string #\C-r)
					 (string #\C-r) (string #\RET)))
	(minibuffer-history-tests--read ((string #\C-r) "mem" (string #\C-r) (string #\C-r)
					 (string #\C-r) (string #\C-r) (string #\RET))))
  => ("C:/src/memory.c" "D:/doc/memo.txt"))

;; C-s で始めると、新しいほうには何もないので、もう一度押すと一番古いものから探す
(deftest minibuffer-isearch-forward ()
  (list (equal (minibuffer-history-tests--read ((string #\C-s) "memo-" (string #\RET) "x"))
	       (merge-pathnames "x" (si:system-root)))
	(minibuffer-history-tests--read ((string #\C-s) "mem" (string #\C-s) (string #\RET)))
	(minibuffer-history-tests--read ((string #\C-s) "mem" (string #\C-s) (string #\C-s)
					 (string #\RET))))
  => (t "C:/src/memory.c" "/ssh:dev:/home/a/Memo-remote.txt"))

;; 向きを変える
(deftest minibuffer-isearch-change-direction ()
  (minibuffer-history-tests--read ((string #\C-r) "mem" (string #\C-r) (string #\C-r)
				   (string #\C-s) (string #\RET)))
  => "/ssh:dev:/home/a/Memo-remote.txt")

;; 今の入力に含まれていれば、まずそこで止まる
(deftest minibuffer-isearch-current-input ()
  (list (equal (minibuffer-history-tests--read ("memo-new" (string #\C-r) "memo" (string #\RET)))
	       (merge-pathnames "memo-new" (si:system-root)))
	(minibuffer-history-tests--read ("memo-new" (string #\C-r) "memo" (string #\C-r)
					 (string #\RET))))
  => (t "D:/doc/memo.txt"))

(deftest minibuffer-isearch-remote ()
  (list (minibuffer-history-tests--read ((string #\C-r) "ssh:" (string #\RET)))
	(minibuffer-history-tests--read ((string #\C-r) "remote" (string #\RET))))
  => ("/ssh:dev:/home/a/Memo-remote.txt" "/ssh:dev:/home/a/Memo-remote.txt"))

;; 大文字を含めば区別する。ファイル名では \ と / を区別しない
(deftest minibuffer-isearch-case-and-slash ()
  (list (minibuffer-history-tests--read ((string #\C-r) "Mem" (string #\RET)))
	(minibuffer-history-tests--read ((string #\C-r) "src\\mem" (string #\RET))))
  => ("/ssh:dev:/home/a/Memo-remote.txt" "C:/src/memory.c"))

;; BS で 1 つ前の状態に戻る
(deftest minibuffer-isearch-backspace ()
  (list (minibuffer-history-tests--read ((string #\C-r) "memor" (string #\C-h) (string #\RET)))
	(minibuffer-history-tests--read ((string #\C-r) "mem" (string #\C-r) (string #\C-h)
					 (string #\RET))))
  => ("D:/doc/memo.txt" "D:/doc/memo.txt"))

;; 見つからないときの C-g は、見つかっていたところまで戻る
(deftest minibuffer-isearch-failing-quit ()
  (minibuffer-history-tests--read ((string #\C-r) "memzz" (string #\C-g) "ory" (string #\RET)))
  => "C:/src/memory.c")

(deftest minibuffer-isearch-failing ()
  (list (minibuffer-history-tests--read ((string #\C-r) "memox" (string #\RET)))
	(equal (minibuffer-history-tests--read ("new.txt" (string #\C-r) "zz" (string #\RET)))
	       (merge-pathnames "new.txt" (si:system-root))))
  => ("D:/doc/memo.txt" t))

;; 文字を打たずに続けて押すと、前に探した文字列で探す
(deftest minibuffer-isearch-last-string ()
  (progn
    (minibuffer-history-tests--read ((string #\C-r) "main" (string #\RET)))
    (minibuffer-history-tests--read ((string #\C-r) (string #\C-r) (string #\RET))))
  => "C:/src/main.c")

;; ほかのキーを押すと、検索を終えてからそのキーを実行する
(deftest minibuffer-isearch-other-key ()
  (minibuffer-history-tests--read ((string #\C-r) "main" (string #\C-b) (string #\C-d) "h"))
  => "C:/src/main.h")

;; 検索を終えたところから、履歴をたどれる
(deftest minibuffer-isearch-then-history ()
  (minibuffer-history-tests--read ((string #\C-r) "main" (string #\RET) (string #\C-Up)))
  => "D:/doc/memo.txt")

;;; 何も入力せずにたどる。最初に入っているフォルダ名だけでも、エラーにならないこと

(deftest minibuffer-history-default-only ()
  (list (minibuffer-history-tests--files "C:/src/" "C:/src/")
	(minibuffer-history-tests--files "D:/none/" "D:/none/")
	(minibuffer-history-tests--files "C:/sr" "C:/src/")
	(minibuffer-history-tests--files "" "C:/src/"))
  => (("C:/src/main.c" "C:/src/memory.c")
      nil
      ("C:/src/main.c" "C:/src/memory.c")
      ("C:/src/main.c" "D:/doc/memo.txt" "/ssh:dev:/home/a/Memo-remote.txt" "C:/src/memory.c")))

(deftest minibuffer-history-read-untouched ()
  (let* ((new (merge-pathnames "new.txt" (si:system-root)))
	 (old (merge-pathnames "old.txt" (si:system-root)))
	 (*minibuffer-history-tests-files* (list "C:/src/main.c" new "D:/doc/memo.txt" old)))
    (declare (special *minibuffer-history-tests-files*))
    (list (equal (minibuffer-history-tests--read ((string #\Up))) new)
	  (equal (minibuffer-history-tests--read ((string #\C-p))) new)
	  (equal (minibuffer-history-tests--read ((string #\M-p) (string #\M-p))) old)
	  (equal (minibuffer-history-tests--read ((string #\C-p) (string #\C-p) (string #\C-n))) new)
	  (equal (minibuffer-history-tests--read ((string #\Up) (string #\Down) "x"))
		 (merge-pathnames "x" (si:system-root)))))
  => (t t t t t))

;;; 入力の種類、入力した文字列、履歴の有無と、履歴をたどるキーの組み合わせをすべて試す。
;;; 候補がないときの警告音 (plain-error) 以外のエラーが出たら、その組み合わせを返す。

(defvar *minibuffer-history-tests-commands* nil)
(defvar *minibuffer-history-tests-errors* nil)
(defvar *minibuffer-history-tests-count* 0)

(defvar *minibuffer-history-tests-readers*
  '((read-file-name "p: ")
    (read-file-name "p: " :default "C:/src/")
    (read-file-name "p: " :default "/ssh:dev:/etc/")
    (read-file-name-list "p: ")
    (read-exist-file-name "p: ")
    (read-directory-name "p: ")
    (read-buffer-name "p: ")
    (read-buffer-name "p: " :default "*scratch*")
    (read-exist-buffer-name "p: ")
    (read-command-name "p: ")
    (read-function-name "p: ")
    (read-variable-name "p: ")
    (read-symbol-name "p: ")
    (read-string "p: ")
    (read-string "p: " :default "me" :history 'ed::search)
    (read-string "p: " :history 'ed::execute)
    (read-integer "p: ")
    (read-sexp "p: ")
    (read-char-encoding "p: ")
    (completing-read "p: " '("a" "b") :default "a")))

(defun minibuffer-history-tests--run-commands ()
  (interactive)
  (dolist (command *minibuffer-history-tests-commands*)
    (incf *minibuffer-history-tests-count*)
    (handler-case
	(cond ((stringp command)
	       ;; 入れ替える
	       (delete-region (point-min) (point-max))
	       (insert command))
	      ((consp command)
	       ;; 最初に入っていたものに続けて入力する
	       (when (pre-selection-p)
		 (delete-region (point-min) (point-max)))
	       (insert (car command)))
	      (t
	       (call-interactively command)))
      (plain-error (c) nil)
      (error (c)
	(push (list command (format nil "~A" c)) *minibuffer-history-tests-errors*))))
  (ed::quit-recursive-edit))

(defun minibuffer-history-tests--try-all (reader history)
  (let ((up 'ed::minibuffer-previous-line-or-search-history)
	(down 'ed::minibuffer-next-line-or-search-history)
	(c-up 'ed::minibuffer-previous-line-or-history)
	(c-down 'ed::minibuffer-next-line-or-history))
    (let ((*minibuffer-file-name-history* history)
	  (*minibuffer-directory-name-history* history)
	  (*minibuffer-search-string-history* history)
	  (*minibuffer-buffer-name-history* history)
	  (*minibuffer-symbol-name-history* history)
	  (*minibuffer-lisp-sexp-history* history)
	  (*minibuffer-execute-history* history)
	  (*minibuffer-default-history* history))
      (declare (special *minibuffer-file-name-history*
			*minibuffer-directory-name-history*
			*minibuffer-search-string-history*
			*minibuffer-buffer-name-history*
			*minibuffer-symbol-name-history*
			*minibuffer-lisp-sexp-history*
			*minibuffer-execute-history*
			*minibuffer-default-history*))
      (with-temp-buffer
	(set-default-directory (si:system-root))
	(setf (symbol-function 'minibuffer-history-tests--command)
	      #'(lambda () (interactive) (eval reader)))
	(let ((map (make-sparse-keymap)))
	  (define-key map #\F20 'minibuffer-history-tests--command)
	  (use-keymap map))
	(let ((keys (list up up up down down down c-up up c-down down)))
	  (dolist (commands (list (append keys
					  (mapcan #'(lambda (typed) (cons typed (copy-list keys)))
						  '("" "me" "C:/src/" "[" "\\")))
				  (cons '("me") keys)
				  (cons '("\\") keys)))
	    (setq *minibuffer-history-tests-commands* commands)
	    (handler-case
		(command-execute (concat (string #\F20) (string #\F19)))
	      (quit (c) nil))))))))

(deftest minibuffer-history-no-unexpected-errors ()
  (let ((maps (list ed::minibuffer-local-map
		    ed::minibuffer-local-completion-map
		    ed::minibuffer-local-must-match-map
		    ed::minibuffer-local-command-line-map))
	;; run-tests.bat の -trace は、警告音のたびに呼び出し履歴を書き出して遅い
	(si:*trace-on-error* nil))
    (declare (special si:*trace-on-error*))
    (setq *minibuffer-history-tests-errors* nil)
    (setq *minibuffer-history-tests-count* 0)
    (dolist (map maps)
      (define-key map #\F19 'minibuffer-history-tests--run-commands))
    (unwind-protect
	(dolist (reader *minibuffer-history-tests-readers*)
	  (dolist (history (list *minibuffer-history-tests-files* nil))
	    (let ((before *minibuffer-history-tests-errors*))
	      (minibuffer-history-tests--try-all reader history)
	      (unless (eq before *minibuffer-history-tests-errors*)
		(push reader *minibuffer-history-tests-errors*)))))
      (dolist (map maps)
	(undefine-key map #\F19)))
    ;; 数も確かめて、何も実行しないまま成功することを防ぐ
    (list *minibuffer-history-tests-errors* *minibuffer-history-tests-count*))
  => (nil 3480))
