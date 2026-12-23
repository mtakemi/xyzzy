;;; -*- Mode: Lisp; Package: user; Encoding: utf-8 -*-
;;;
;;; 新しいファイルと、文字コードを判定できないファイルの文字コード
;;; (*find-file-default-encoding*) の確認。

(defmacro with-files-encoding-tests-directory ((dir) &body body)
  "DIR に一時ディレクトリを作って BODY を実行する。"
  `(let* ((,dir (append-trail-slash (make-temp-file-name nil nil nil t)))
	  (buffers (buffer-list)))
     (unwind-protect
	 (save-window-excursion ,@body)
       (dolist (b (buffer-list))
	 (unless (member b buffers)
	   (set-buffer b)
	   (set-buffer-modified-p nil)
	   (delete-buffer b)))
       (dolist (f (directory ,dir :absolute t))
	 (delete-file f))
       (delete-directory ,dir))))

(defun files-encoding-tests--write (file &rest bytes)
  (with-open-file (o file :direction :output :encoding :binary)
    (dolist (x bytes)
      (princ (if (integerp x) (code-char x) x) o))))

(defun files-encoding-tests--bytes (file)
  (with-open-file (s file :encoding :binary)
    (let ((bytes nil) c)
      (while (setq c (read-char s nil nil))
	(push (char-code c) bytes))
      (nreverse bytes))))

(defun files-encoding-tests--name ()
  (char-encoding-name (buffer-fileio-encoding)))

(defun files-encoding-tests--type (command file)
  "COMMAND をキー入力のように実行し、ファイル名に FILE を入力する。"
  (command-execute (concat (string #\ESC) "x" command (string #\RET)
			   (string #\C-a) (string #\C-k) file (string #\RET))))

(deftest find-file-default-encoding-new-file ()
  "新しいファイルは UTF-8。その文字コードでは動かない種類のファイルは除く"
  (with-files-encoding-tests-directory (dir)
    (mapcar #'(lambda (name)
		(find-file (concat dir name))
		(files-encoding-tests--name))
	    '("a.txt" "noext" "a.html" "a.sh" "a.bat" "A.CMD" "a.l" ".xyzzy" "a.xyzzy"
	      "a.reg" "a.ini" "a.ps1" "a.psm1" "a.bat.txt" "a.lisp")))
  => ("utf8n" "utf8n" "utf8n" "utf8n" "sjis" "sjis" "sjis" "sjis" "utf8n"
      "sjis" "sjis" "utf8" "utf8" "utf8n" "utf8n"))

(deftest find-file-default-encoding-existing-file ()
  "今あるファイルは、ASCII だけのものを UTF-8 にし、判定できるものは変えない"
  (with-files-encoding-tests-directory (dir)
    (flet ((visit (name &rest bytes)
	     (let ((file (concat dir name)))
	       (apply #'files-encoding-tests--write file bytes)
	       (find-file file)
	       (list (files-encoding-tests--name) (buffer-modified-p) (point)))))
      (values
       (visit "ascii.txt" "abc\r\n")
       (visit "empty.txt")
       (visit "sjis.txt" #x93 #xfa #x96 #x7b #x8c #xea #x82 #xcc "\r\n")
       (visit "utf8.txt" #xe6 #x97 #xa5 #xe6 #x9c #xac #xe8 #xaa #x9e "\r\n")
       (visit "cookie.txt" "-*- Encoding: shift_jis -*-\r\n")
       (visit "a.bat" "echo a\r\n")
       ;; 今あるファイルに BOM は足さない
       (visit "a.ps1" "echo a\r\n"))))
  => ("utf8n" nil 0)
  => ("utf8n" nil 0)
  => ("sjis" nil 0)
  => ("utf8n" nil 0)
  => ("sjis" nil 0)
  => ("sjis" nil 0)
  => ("sjis" nil 0))

(deftest find-file-default-encoding-save ()
  "ASCII だけのファイルに日本語を足すと、UTF-8 で保存する。読み直しても変わらない"
  (with-files-encoding-tests-directory (dir)
    (let ((file (concat dir "a.txt")))
      (files-encoding-tests--write file "a\r\n")
      (find-file file)
      (goto-char (point-max))
      (insert "あ")
      (save-buffer)
      (list (files-encoding-tests--bytes file)
	    (progn (revert-buffer) (files-encoding-tests--name)))))
  => ((97 13 10 227 129 130) "utf8n"))

(deftest find-file-default-encoding-settings ()
  "nil にするか、*default-fileio-encoding* を変えていれば、そちらを使う"
  (with-files-encoding-tests-directory (dir)
    (let ((old *default-fileio-encoding*))
      (values
       (let ((*find-file-default-encoding* nil))
	 (find-file (concat dir "a"))
	 (files-encoding-tests--name))
       (unwind-protect
	   (progn
	     (setq *default-fileio-encoding* *encoding-euc-jp*)
	     (find-file (concat dir "b"))
	     (files-encoding-tests--name))
	 (setq *default-fileio-encoding* old))
       ;; 開くときに文字コードを指定すれば、それに従う
       (progn
	 (files-encoding-tests--write (concat dir "c") "abc")
	 (find-file (concat dir "c") *encoding-sjis*)
	 (files-encoding-tests--name))
       (let ((*find-file-default-encoding-alist* '(("\\.csv$" . *encoding-sjis*))))
	 (find-file (concat dir "d.csv"))
	 (files-encoding-tests--name)))))
  => "sjis"
  => "euc-jp"
  => "sjis"
  => "sjis")

(deftest find-file-default-encoding-lisp-buffers ()
  "Lisp が一時的に使うバッファと、それを書き出したファイルは変えない"
  (with-files-encoding-tests-directory (dir)
    (set-buffer (create-new-buffer "*files-encoding-tests*"))
    (insert "あ")
    (write-file (concat dir "a") t)
    (write-region (point-min) (point-max) (concat dir "b"))
    (list (files-encoding-tests--name)
	  (files-encoding-tests--bytes (concat dir "a"))
	  (files-encoding-tests--bytes (concat dir "b"))))
  => ("sjis" (130 160) (130 160)))

(deftest find-file-default-encoding-save-new-buffer ()
  "ファイルのないバッファを、利用者が名前を付けて保存すると UTF-8 にする"
  (with-files-encoding-tests-directory (dir)
    (flet ((bytes (name) (files-encoding-tests--bytes (concat dir name)))
	   (type (command name) (files-encoding-tests--type command (concat dir name))))
      (list
       (progn
	 (set-buffer (create-new-buffer "*files-encoding-tests*"))
	 (insert "あ")
	 (type "write-file" "a")
	 (list (bytes "a") (files-encoding-tests--name)))
       (progn
	 (type "write-file" "a.bat")
	 (bytes "a.bat"))
       (progn
	 (type "emacs-write-file" "b")
	 (list (bytes "b") (files-encoding-tests--name)))
       ;; メニューの「新規作成」
       (progn
	 (new-file)
	 (insert "あ")
	 (list (files-encoding-tests--name)
	       (progn (type "write-file" "c.bat") (bytes "c.bat"))
	       (progn (type "emacs-write-file" "d.l") (bytes "d.l"))
	       (files-encoding-tests--name)))
       ;; 自分で選んだ文字コードは変えない
       (progn
	 (new-file)
	 (insert "あ")
	 (set-buffer-fileio-encoding *encoding-euc-jp*)
	 (type "emacs-write-file" "e.bat")
	 (bytes "e.bat")))))
  => (((227 129 130) "sjis") (130 160) ((227 129 130) "utf8n")
      ("utf8n" (130 160) (130 160) "sjis") (164 162)))

(deftest find-file-default-encoding-save-as-dialog ()
  "ダイアログの初期値は UTF-8。選び直さなければ、.bat などは種類に合わせる"
  (with-files-encoding-tests-directory (dir)
    (let ((shown nil) (*find-file-hooks* nil))
      (flet ((save (name choose)
	       (new-file)
	       (insert "あ")
	       (with-fake-functions
		   ((file-name-dialog (&key char-encoding eol-code &allow-other-keys)
		      (push (char-encoding-name char-encoding) shown)
		      (values (concat dir name) 1 (or choose char-encoding) eol-code))
		    (add-history (&rest args) nil))
		 (save-as-dialog))
	       (files-encoding-tests--bytes (concat dir name))))
	(list (save "a.txt" nil) (save "a.bat" nil) (save "b.bat" *encoding-euc-jp*)
	      (save "c.txt" *encoding-sjis*) shown))))
  => ((227 129 130) (130 160) (164 162) (130 160) ("utf8n" "utf8n" "utf8n" "utf8n")))

(deftest execute-region-batch-encoding ()
  "execute-region は、バッファの文字コードによらず、cmd.exe が読める形で渡す"
  (with-files-encoding-tests-directory (dir)
    (let ((bytes nil))
      (find-file (concat dir "a.txt"))
      (set-buffer-eol-code *eol-lf*)
      (insert "echo あ\n")
      (with-fake-functions
	  ((execute-subprocess (batch &rest args)
	     (setq bytes (files-encoding-tests--bytes batch))
	     (error "stop")))
	(ignore-errors (execute-region (point-min) (point-max))))
      bytes))
  => (101 99 104 111 32 130 160 13 10))
