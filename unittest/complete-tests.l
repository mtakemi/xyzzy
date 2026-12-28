;;; -*- Mode: Lisp; Package: user; Encoding: utf-8 -*-

(deftest *do-completion-matched-list-order ()
  (*do-completion "1" :list nil '("100" "12" "123" "222" "111" "333" "11"))
  => "1"
  => ("11" "111" "123" "12" "100")
  => nil)

;;; ファイル名の補完での * と ? による絞り込み

(defmacro with-complete-tests-files ((dir &rest files) &body body)
  "空の FILES (末尾が / ならディレクトリ) のある一時フォルダを DIR にして、BODY を実行する。"
  `(let ((,dir (append-trail-slash (make-temp-file-name nil nil nil t))))
     (unwind-protect
	 (progn
	   (dolist (f ',files)
	     (if (string-match "/$" f)
		 (create-directory (concat ,dir f))
	       (with-open-file (s (concat ,dir f) :direction :output))))
	   ,@body)
       (dolist (f (directory ,dir :absolute t))
	 (if (file-directory-p f)
	     (delete-directory f)
	   (delete-file f)))
       (delete-directory ,dir))))

(defun complete-tests--tab (dir input &optional (type :file-name-list))
  "DIR のあとに INPUT を入力して補完したときの、結果、DIR を除いた入力、表示する一覧
を返す。"
  (let ((shown nil))
    (with-temp-buffer
      (insert dir input)
      (let ((result (with-fake-functions ((ed::print-completion-list
					   (list prefix &rest args)
					   (setq shown (cons (string= prefix (subseq (concat dir input) 0 (length prefix)))
							     (sort (copy-list list) #'string<)))))
		      (ed::do-completion-internal (point-min) (point-max) type))))
	(list result
	      (subseq (buffer-substring (point-min) (point-max)) (length dir))
	      shown)))))

(deftest complete-wildcard-list ()
  "2 つ以上あれば、入力を変えずに一覧を表示する"
  (with-complete-tests-files (dir "a.c" "b.c" "b.h" "c.c/" "日本 語.c" ".x.c")
    (values (complete-tests--tab dir "*.c")
	    (complete-tests--tab dir "?.C")
	    (complete-tests--tab dir "b*")
	    (complete-tests--tab dir "*.c" :directory-name)))
  => (t "*.c" (t "a.c" "b.c" "c.c/" "日本 語.c"))
  => (t "?.C" (t "a.c" "b.c" "c.c/"))
  => (t "b*" (t "b.c" "b.h"))
  => (t "c.c/" nil))

(deftest complete-wildcard-solo ()
  "1 つなら、それに置き換える"
  (with-complete-tests-files (dir "a.c" "日本 語.txt" "sub/")
    (values (complete-tests--tab dir "*.c")
	    (complete-tests--tab dir "*本*")
	    (complete-tests--tab dir "s*")
	    (complete-tests--tab (concat "C:/foo/" dir) "*.c")))
  => (t "a.c" nil)
  => (t "日本 語.txt" nil)
  => (t "sub/" nil)
  => (t "a.c" nil))

(deftest complete-wildcard-no-match ()
  (with-complete-tests-files (dir "a.c")
    (values (complete-tests--tab dir "*.h")
	    (complete-tests--tab dir "x")))
  => (:no-match "*.h" nil)
  => (:no-match "x" nil))

(deftest complete-wildcard-dot-files ()
  ". で始まる名前は、. から入力したときだけ候補にする。./ と ../ は候補にしない"
  (with-complete-tests-files (dir ".x.c" ".y.c" "a.c" "b.c")
    (values (complete-tests--tab dir ".*")
	    (complete-tests--tab dir "*")))
  => (t ".*" (t ".x.c" ".y.c"))
  => (t "*" (t "a.c" "b.c")))

(deftest complete-wildcard-ignored-extensions ()
  "候補にしない拡張子のファイルは、それだけに一致するときに候補にする"
  (with-complete-tests-files (dir "a.l" "a.lc" "b.lc")
    (let ((ignored-extensions '(".lc")))
      (declare (special ignored-extensions))
      (values (complete-tests--tab dir "*.l*")
	      (complete-tests--tab dir "*.lc"))))
  => (t "a.l" nil)
  => (t "*.lc" (t "a.lc" "b.lc")))

(deftest complete-wildcard-not-in-minibuffer ()
  "ミニバッファ以外では、ファイル名のほかの補完の * は普通の文字のまま"
  (with-temp-buffer
    (insert "a*")
    (values (ed::do-completion-internal (point-min) (point-max) :list '("ab" "ac"))
	    (buffer-substring (point-min) (point-max))))
  => :no-match
  => "a*")

(deftest complete-wildcard-start ()
  (mapcar #'ed::completion-wildcard-start
	  '("*.c" "C:/a/b?" "C:*.c" "a\\*.c" "C:/*/a.c" "C:/a/" "" "a.c"))
  => (0 5 2 2 nil nil nil nil))

(deftest complete-wildcard-select-from-list ()
  "一覧の候補を RET で選ぶと、入力を置き換える。入力を変えたあとは選べない"
  (with-complete-tests-files (dir "a.c" "b.c")
    (flet ((choose (edit)
	     (let ((buffer (get-buffer-create "*complete-tests*")))
	       (save-window-excursion
		 (unwind-protect
		     (progn
		       (set-buffer buffer)
		       (erase-buffer buffer)
		       (insert dir "*.c")
		       (ed::do-completion-internal (point-min) (point-max) :file-name)
		       (insert edit)
		       (pop-to-buffer " *Completion*")
		       (goto-line 3)
		       (goto-column 40)
		       (handler-case (ed::completion-list-copy)
			 (error () nil))
		       (set-buffer buffer)
		       (subseq (buffer-substring (point-min) (point-max)) (length dir)))
		   (delete-buffer buffer))))))
      (values (choose "") (choose "x"))))
  => "b.c"
  => "*.cx")

(deftest complete-wildcard-find-file ()
  "C-x C-f で TAB を押して、1 つに決まったファイルを開く"
  (with-complete-tests-files (dir "only.zzz" "b.c")
    (save-window-excursion
      (save-excursion
	(command-execute (concat (string #\C-x) (string #\C-f) (string #\C-a) (string #\C-k)
				 dir "*.zzz" (string #\TAB) (string #\RET)))
	(prog1 (file-namestring (get-buffer-file-name))
	  (delete-buffer (selected-buffer))))))
  => "only.zzz")

;;; ミニバッファで入力する、ファイル名以外の名前での * と ?

(defun complete-tests--minibuffer-tab (input type &optional compl)
  "ミニバッファに INPUT を入力して TYPE の補完をしたときの、結果、入力、表示する一覧
(先頭は、候補の前に付く部分) を返す。"
  (let ((shown nil))
    (with-temp-buffer
      (insert input)
      (let ((result (with-fake-functions ((ed::print-completion-list
					   (list prefix &rest args)
					   (setq shown (cons prefix (sort (copy-list list) #'string<))))
					  (minibuffer-completion-type (&optional buffer)
					   type))
		      (ed::do-completion-internal (point-min) (point-max) type compl))))
	(list result (buffer-substring (point-min) (point-max)) shown)))))

(deftest complete-minibuffer-wildcard-list ()
  "2 つ以上あれば一覧を表示し、1 つならそれに置き換える。大文字と小文字は区別しない"
  (let ((names '("foo-bar" "Foo-baz" ("bar-foo" . 1) quux "a+b")))
    (values (complete-tests--minibuffer-tab "*foo*" :list names)
	    (complete-tests--minibuffer-tab "foo-ba?" :list-ignore-case names)
	    (complete-tests--minibuffer-tab "q*x" :list names)
	    (complete-tests--minibuffer-tab "*+*" :list names)
	    (complete-tests--minibuffer-tab "*foo" :list names)
	    (complete-tests--minibuffer-tab "*zz" :list names)
	    (complete-tests--minibuffer-tab "zz" :list names)
	    (complete-tests--minibuffer-tab "*" :list nil)))
  => (t "*foo*" ("" "Foo-baz" "bar-foo" "foo-bar"))
  => (t "foo-ba?" ("" "Foo-baz" "foo-bar"))
  => (t "quux" nil)
  => (t "a+b" nil)
  => (t "bar-foo" nil)
  => (:no-match "*zz" nil)
  => (:no-match "zz" nil)
  => (:no-completions "*" nil))

(deftest complete-minibuffer-wildcard-literal ()
  "* を含む名前の途中までの入力なら、今までどおりその名前を補完する"
  (values (complete-tests--minibuffer-tab "*sc" :list '("*scratch*" "abc-sc"))
	  (complete-tests--minibuffer-tab "*a" :list '("*ab*" "*ac*" "xa")))
  => (t "*scratch*" nil)
  => (t "*a" (nil "*ab*" "*ac*")))

(deftest complete-minibuffer-wildcard-symbols ()
  "コマンドだけ、変数だけなどを候補にする。パッケージの名前は残す"
  (values (complete-tests--minibuffer-tab "find-*-other-win*" :command-name)
	  (complete-tests--minibuffer-tab "*completion-wildcard-st*" :command-name)
	  (complete-tests--minibuffer-tab "ed::completion-wildcard-*" :function-name)
	  (complete-tests--minibuffer-tab "*completion-auto-h*p?" :variable-name)
	  (complete-tests--minibuffer-tab ":file-na??" :symbol-name)
	  (complete-tests--minibuffer-tab "no-such-package:*" :symbol-name))
  => (t "find-file-other-window" nil)
  => (:no-match "*completion-wildcard-st*" nil)
  => (t "ed::completion-wildcard-*" ("ed::" "completion-wildcard-regexp" "completion-wildcard-start"))
  => (t "*completion-auto-help*" nil)
  => (t ":file-name" nil)
  => (:no-completions "no-such-package:*" nil))

(deftest complete-minibuffer-wildcard-buffer-names ()
  "空白で始まる内部のバッファは、空白から入力したときだけ候補にする"
  (let ((buffers (mapcar #'create-new-buffer '("Complete Test.1" "complete test.2" " complete test.3"))))
    (unwind-protect
	(values (complete-tests--minibuffer-tab "*te test*" :buffer-name)
		(complete-tests--minibuffer-tab "*test.1" :exist-buffer-name)
		(complete-tests--minibuffer-tab " *te test*" :buffer-name)
		(complete-tests--minibuffer-tab "*test.3" :buffer-name))
      (mapc #'delete-buffer buffers)))
  => (t "*te test*" ("" "Complete Test.1" "complete test.2"))
  => (t "Complete Test.1" nil)
  => (t " complete test.3" nil)
  => (:no-match "*test.3" nil))

(deftest complete-minibuffer-wildcard-char-encoding ()
  (complete-tests--minibuffer-tab "*f8n" :char-encoding)
  => (t "*f8n" ("" "std-utf8n" "utf8n")))

(deftest complete-minibuffer-wildcard-command-line ()
  "コマンドラインの * は、コマンドに渡すワイルドカードなので変えない"
  (with-temp-buffer
    (insert "zz*")
    (values (with-fake-functions ((minibuffer-completion-type (&optional buffer) :command-line))
	      (ed::do-completion-internal (point-min) (point-max) :list-ignore-case '("zz1")))
	    (buffer-substring (point-min) (point-max))))
  => :no-match
  => "zz*")

(defvar *complete-tests-called* nil)
(defun complete-tests-zz-command ()
  (interactive)
  (incf *complete-tests-called*))

(deftest complete-minibuffer-wildcard-keys ()
  "M-x と C-x b で実際に入力する。RET だけを押すと、名前に置き換えるだけで実行しない"
  (let ((*complete-tests-called* 0)
	(buffer (create-new-buffer "complete-tests-zz-buffer")))
    (declare (special *complete-tests-called*))
    (unwind-protect
	(save-window-excursion
	  (save-excursion
	    (command-execute (concat (string #\ESC) "x*tests-zz-c*" (string #\TAB) (string #\RET)))
	    (command-execute (concat (string #\ESC) "x*tests-zz-c*" (string #\RET) (string #\RET)))
	    (command-execute (concat (string #\C-x) "b*tests-zz-b*" (string #\TAB) (string #\RET)))
	    (list *complete-tests-called* (buffer-name (selected-buffer)))))
      (delete-buffer buffer)))
  => (2 "complete-tests-zz-buffer"))

(deftest complete-minibuffer-wildcard-select-from-list ()
  "一覧の候補を RET で選ぶと、入力を置き換える"
  (let ((buffer (get-buffer-create "*complete-tests*")))
    (with-fake-functions ((minibuffer-completion-type (&optional b) :list))
      (save-window-excursion
	(unwind-protect
	    (progn
	      (set-buffer buffer)
	      (erase-buffer buffer)
	      (insert "*c*")
	      (ed::do-completion-internal (point-min) (point-max) :list '("ac" "bc" "d"))
	      (pop-to-buffer " *Completion*")
	      (goto-line 3)
	      (goto-column 40)
	      (ed::completion-list-copy)
	      (set-buffer buffer)
	      (buffer-substring (point-min) (point-max)))
	  (delete-buffer buffer)))))
  => "bc")

;;; ミニバッファの補完の一覧を閉じる

(defvar *complete-tests-log* nil)
(defvar *complete-tests-windows* nil)

(defun complete-tests-tab ()
  "キーボードマクロの実行中でも一覧を表示して、補完する。"
  (interactive)
  (let ((ed::*executing-macro* nil))
    (declare (special ed::*executing-macro*))
    (ed::minibuffer-complete)
    (complete-tests-log)))

(defun complete-tests-log ()
  "ミニバッファの入力、カーソルがその末尾にあるか、一覧を表示しているか、ほかのウィンドウが
入力を始める前と同じかを記録する。"
  (interactive)
  (push (list (buffer-substring (point-min) (point-max))
	      (and (minibuffer-window-p (selected-window)) (eobp))
	      (and (ed::completion-list-window) t)
	      (equal *complete-tests-windows* (complete-tests--windows)))
	*complete-tests-log*))

(defun complete-tests-choose ()
  "一覧の最初の候補を選ぶ。"
  (interactive)
  (set-window (ed::completion-list-window))
  (goto-line 3)
  (ed::completion-list-copy)
  (complete-tests-log))

(defun complete-tests--windows ()
  "ミニバッファ以外のウィンドウの、バッファ、ポイント、先頭の行を返す。"
  (let* ((selected (selected-window))
	 (first (next-window (minibuffer-window)))
	 (w first)
	 (r nil))
    (unwind-protect
	(loop
	  (set-window w)
	  (push (list (buffer-name (selected-buffer)) (point) (get-window-start-line)) r)
	  (setq w (next-window w))
	  (when (or (eq w first) (minibuffer-window-p w))
	    (return (nreverse r))))
      (set-window selected))))

(defun complete-tests--session (split &rest keys)
  "ウィンドウを 1 つか、SPLIT なら 2 つにして、completing-read で KEYS を入力する。
結果と記録を返す。C-t が TAB、C-r が候補の選択。"
  (let* ((map ed::minibuffer-local-completion-map)
	 (old-t (lookup-keymap map #\C-t))
	 (old-r (lookup-keymap map #\C-r))
	 (buffers (list (create-new-buffer "complete-tests-1") (create-new-buffer "complete-tests-2")))
	 (*complete-tests-log* nil)
	 (*complete-tests-windows* nil)
	 (result nil))
    (declare (special *complete-tests-log* *complete-tests-windows*))
    (save-window-excursion
      (unwind-protect
	  (progn
	    (define-key map #\C-t 'complete-tests-tab)
	    (define-key map #\C-r 'complete-tests-choose)
	    (delete-other-windows)
	    (when split
	      (split-window))
	    (dolist (b buffers)
	      (set-buffer b)
	      (dotimes (i 200)
		(insert (format nil "~D~%" i)))
	      (goto-line 100)
	      (recenter 0)
	      (when split
		(other-window 1)))
	    (setq *complete-tests-windows* (complete-tests--windows))
	    (setf (symbol-function 'complete-tests-read)
		  #'(lambda ()
		      (interactive)
		      (setq result (completing-read "Test: " '("abc-1" "abc-2" "xyz-abc" "single")))))
	    (command-execute (concat (string #\ESC) "xcomplete-tests-read" (string #\RET)
				     (apply #'concat keys) (string #\RET))))
	(define-key map #\C-t old-t)
	(define-key map #\C-r old-r)
	(dolist (b buffers)
	  (set-buffer-modified-p nil b)
	  (delete-buffer b))))
    (list result (reverse *complete-tests-log*))))

(defvar *complete-tests-clear* (concat (string #\C-a) (string #\C-k)))

(deftest complete-close-list-solo ()
  "1 つに決まったら、一覧を閉じる"
  (values (complete-tests--session nil "abc-" (string #\C-t) *complete-tests-clear* "si" (string #\C-t))
	  (complete-tests--session t "abc-" (string #\C-t) *complete-tests-clear* "si" (string #\C-t))
	  (complete-tests--session nil "*abc*" (string #\C-t) *complete-tests-clear* "x*c" (string #\C-t))
	  (complete-tests--session nil "abc-" (string #\C-t) *complete-tests-clear* "single" (string #\C-t)))
  => ("single" (("abc-" t t nil) ("single" t nil t)))
  => ("single" (("abc-" t t nil) ("single" t nil t)))
  => ("xyz-abc" (("*abc*" t t nil) ("xyz-abc" t nil t)))
  => ("single" (("abc-" t t nil) ("single" t nil t))))

(deftest complete-close-list-no-match ()
  "一致する候補がなくなったら、一覧を閉じる。もう一度表示できる"
  (complete-tests--session nil "abc-" (string #\C-t) "9" (string #\C-t) *complete-tests-clear*
			   "*abc*" (string #\C-t) "?z" (string #\C-t))
  => ("*abc*?z" (("abc-" t t nil) ("abc-9" t nil t) ("*abc*" t t nil) ("*abc*?z" t nil t))))

(deftest complete-close-list-choose ()
  "一覧から選んだら、一覧を閉じる"
  (values (complete-tests--session nil "abc-" (string #\C-t) (string #\C-r))
	  (complete-tests--session t "*abc*" (string #\C-t) (string #\C-r)))
  => ("abc-1" (("abc-" t t nil) ("abc-1" t nil t)))
  => ("abc-1" (("*abc*" t t nil) ("abc-1" t nil t))))

(deftest complete-close-list-keep ()
  "候補が複数残っているあいだは、一覧を閉じない"
  (complete-tests--session t "*c*" (string #\C-t) *complete-tests-clear* "ab" (string #\C-t) (string #\C-t))
  => ("abc-" (("*c*" t t nil) ("abc-" t t nil) ("abc-" t t nil))))

(deftest complete-close-list-not-in-minibuffer ()
  "ミニバッファ以外での補完では、一覧を閉じない"
  (let ((ed::*executing-macro* nil))
    (declare (special ed::*executing-macro*))
    (with-temp-buffer
      (delete-other-windows)
      (insert "abc-")
      (do-completion (point-min) (point-max) :list '("abc-1" "abc-2" "single"))
      (delete-region (point-min) (point-max))
      (insert "si")
      (let ((shown (and (ed::completion-list-window) t)))
	(do-completion (point-min) (point-max) :list '("abc-1" "abc-2" "single"))
	(list shown (buffer-substring (point-min) (point-max)) (and (ed::completion-list-window) t)))))
  => (t "single" t))
