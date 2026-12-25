;;; -*- Mode: Lisp; Package: user; Encoding: utf-8 -*-
;;;
;;; 新しいファイルと、文字コードを判定できないファイルの文字コード
;;; (*find-file-default-encoding*) と、保存するときの確認 (*confirm-encoding-alist*)。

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
  "新しいファイルは、種類によらず UTF-8"
  (with-files-encoding-tests-directory (dir)
    (mapcar #'(lambda (name)
		(find-file (concat dir name))
		(files-encoding-tests--name))
	    '("a.txt" "noext" "a.bat" "a.l" ".xyzzy" "a.ini" "a.ps1")))
  => ("utf8n" "utf8n" "utf8n" "utf8n" "utf8n" "utf8n" "utf8n"))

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
       (visit "a.bat" "echo a\r\n"))))
  => ("utf8n" nil 0)
  => ("utf8n" nil 0)
  => ("sjis" nil 0)
  => ("utf8n" nil 0)
  => ("sjis" nil 0)
  => ("utf8n" nil 0))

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
	 (files-encoding-tests--name)))))
  => "sjis"
  => "euc-jp"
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

(defvar *files-encoding-tests-asked* nil)

(defmacro with-files-encoding-tests-answer ((answer) &body body)
  "保存するときの確認に ANSWER (t / nil / :cancel) と答える。聞かれた内容は
*files-encoding-tests-asked* に入れる。"
  `(let ((*files-encoding-tests-asked* nil))
     (with-fake-functions
	 ((yes-no-or-cancel-p (fmt &rest args)
	    (push args *files-encoding-tests-asked*)
	    (let ((answer ,answer))
	      (if (eq answer :cancel) (quit) answer))))
       ,@body)))

(deftest find-file-default-encoding-save-new-buffer ()
  "ファイルのないバッファを、利用者が名前を付けて保存すると UTF-8 にする"
  (with-files-encoding-tests-directory (dir)
    (flet ((bytes (name) (files-encoding-tests--bytes (concat dir name)))
	   (type (command name) (files-encoding-tests--type command (concat dir name))))
      (with-files-encoding-tests-answer (t)
	(values
	 (progn
	   (set-buffer (create-new-buffer "*files-encoding-tests*"))
	   (insert "あ")
	   (type "write-file" "a.l")
	   (list (bytes "a.l") (files-encoding-tests--name)))
	 (progn
	   (type "emacs-write-file" "b")
	   (list (bytes "b") (files-encoding-tests--name)))
	 ;; メニューの「新規作成」
	 (progn
	   (new-file)
	   (insert "あ")
	   (list (files-encoding-tests--name)
		 (progn (type "write-file" "c") (bytes "c"))
		 (progn (type "emacs-write-file" "d") (bytes "d"))
		 (files-encoding-tests--name)))
	 ;; 自分で選んだ文字コードは変えず、聞かない
	 (progn
	   (new-file)
	   (insert "あ")
	   (set-buffer-fileio-encoding *encoding-euc-jp*)
	   (type "emacs-write-file" "e.bat")
	   (bytes "e.bat"))
	 *files-encoding-tests-asked*))))
  => ((227 129 130) "sjis")
  => ((227 129 130) "utf8n")
  => ("utf8n" (227 129 130) (227 129 130) "utf8n")
  => (164 162)
  => nil)

(deftest confirm-encoding-yes ()
  "日本語を含む .bat を保存するときは、1 回だけ確認し、「はい」なら Shift_JIS にする"
  (with-files-encoding-tests-directory (dir)
    (let ((file (concat dir "a.bat")))
      (with-files-encoding-tests-answer (t)
	(find-file file)
	(insert "echo a\n")
	(save-buffer)
	(values
	 ;; 日本語がなければ聞かない
	 (list *files-encoding-tests-asked* (files-encoding-tests--name))
	 (progn
	   ;; モードを変えても、確認する
	   (kill-all-local-variables)
	   (delete-region (point-min) (point-max))
	   (insert "あ")
	   (save-buffer)
	   (list (files-encoding-tests--bytes file) (files-encoding-tests--name)
		 (length *files-encoding-tests-asked*) (caar *files-encoding-tests-asked*)))
	 (progn
	   (insert "い")
	   (save-buffer)
	   (list (files-encoding-tests--bytes file) (length *files-encoding-tests-asked*)))))))
  => (nil "utf8n")
  => ((130 160) "sjis" 1 "a.bat")
  => ((130 160 130 162) 1))

(deftest confirm-encoding-no-and-cancel ()
  "「いいえ」なら UTF-8 のまま。「キャンセル」なら保存せず、次にまた確認する"
  (with-files-encoding-tests-directory (dir)
    (let ((file (concat dir "a.ini"))
	  (reply :cancel))
      (with-files-encoding-tests-answer (reply)
	(find-file file)
	(insert "あ")
	(values
	 (list (handler-case (progn (save-buffer) :saved) (quit () :quit))
	       (file-exist-p file) (and (buffer-modified-p) t) (files-encoding-tests--name))
	 (progn
	   (setq reply nil)
	   (save-buffer)
	   (insert "い")
	   (save-buffer)
	   (list (files-encoding-tests--bytes file) (files-encoding-tests--name)
		 (length *files-encoding-tests-asked*)))))))
  => (:quit nil t "utf8n")
  => ((227 129 130 227 129 132) "utf8n" 2))

(deftest confirm-encoding-not-asked ()
  "聞かなくてよいファイル"
  (with-files-encoding-tests-directory (dir)
    (flet ((save (name)
	     (find-file (concat dir name))
	     (goto-char (point-max))
	     (insert "あ")
	     (save-buffer)
	     (files-encoding-tests--name)))
      (with-files-encoding-tests-answer (t)
	(files-encoding-tests--write (concat dir "sjis.bat") #x93 #xfa #x96 #x7b #x8c #xea #x82 #xcc)
	(files-encoding-tests--write (concat dir "utf8.bat")
				     #xe6 #x97 #xa5 #xe6 #x9c #xac #xe8 #xaa #x9e)
	(values
	 (mapcar #'save '("a.txt" "a.l" ".xyzzy" "a.bat.txt"))
	 ;; 今あるファイルは、判定した文字コードのまま
	 (mapcar #'save '("sjis.bat" "utf8.bat"))
	 ;; WSL のファイル
	 (with-fake-functions ((editor::wsl-file-name-p (name) t))
	   (save "wsl.ini"))
	 (let ((*confirm-encoding-alist* nil))
	   (save "b.bat"))
	 ;; Shift_JIS にない文字があれば、勧めない
	 (progn
	   (find-file (concat dir "c.bat"))
	   (insert (code-char #x100) (convert-encoding-to-internal *encoding-utf8n* "\xe2\x98\xba"))
	   (save-buffer)
	   (files-encoding-tests--name))
	 *files-encoding-tests-asked*))))
  => ("utf8n" "utf8n" "utf8n" "utf8n")
  => ("sjis" "utf8n")
  => "utf8n"
  => "utf8n"
  => "utf8n"
  => nil)

(deftest confirm-encoding-powershell ()
  "PowerShell のスクリプトには、BOM 付きの UTF-8 を勧める"
  (with-files-encoding-tests-directory (dir)
    (with-files-encoding-tests-answer (t)
      (find-file (concat dir "a.PS1"))
      (insert "あ")
      (save-buffer)
      (list (files-encoding-tests--bytes (concat dir "a.PS1")) (files-encoding-tests--name))))
  => ((239 187 191 227 129 130) "utf8"))

(deftest confirm-encoding-when-renamed ()
  "名前を変えて .bat などになったときと、C-x C-w で書き出すときも確認する"
  (with-files-encoding-tests-directory (dir)
    (flet ((bytes (name) (files-encoding-tests--bytes (concat dir name)))
	   (type (command name) (files-encoding-tests--type command (concat dir name))))
      (with-files-encoding-tests-answer (t)
	(find-file (concat dir "a.txt"))
	(insert "あ")
	(save-buffer)
	(list (progn (type "write-file" "b.bat")
		     (list (bytes "b.bat") (files-encoding-tests--name)))
	      (progn (type "emacs-write-file" "c.bat")
		     (list (bytes "c.bat") (files-encoding-tests--name)))
	      (length *files-encoding-tests-asked*)))))
  => (((130 160) "utf8n") ((130 160) "sjis") 2))

(deftest find-file-default-encoding-save-as-dialog ()
  "ダイアログの初期値は UTF-8 で、表示どおりに保存する。.bat などは確認する"
  (with-files-encoding-tests-directory (dir)
    (let ((shown nil) (reply nil))
      (with-files-encoding-tests-answer (reply)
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
	  (list (save "a.txt" nil)
		(save "a.bat" nil)
		(progn (setq reply t) (save "b.bat" nil))
		(length *files-encoding-tests-asked*)
		;; 選び直したら、聞かない
		(save "c.bat" *encoding-euc-jp*)
		(save "c.txt" *encoding-sjis*)
		(length *files-encoding-tests-asked*)
		shown)))))
  => ((227 129 130) (227 129 130) (130 160) 2 (164 162) (130 160) 2
      ("utf8n" "utf8n" "utf8n" "utf8n" "utf8n")))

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
