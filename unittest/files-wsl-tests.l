;;; -*- Mode: Lisp; Package: user; Encoding: utf-8 -*-
;;;
;;; WSL のファイル (//wsl.localhost/DISTRO/PATH) の新しいファイルを LF にすることの確認。
;;; 本物の WSL は使わず、一時ファイルを WSL のファイルとみなす。

(defmacro with-files-wsl-tests-directory ((dir wsl) &body body)
  "DIR に一時ディレクトリを作って BODY を実行する。WSL が non-nil なら、すべてのファイルを
WSL のファイルとみなす。"
  `(let* ((,dir (append-trail-slash (make-temp-file-name nil nil nil t)))
	  (buffers (buffer-list)))
     (unwind-protect
	 (save-window-excursion
	   (with-fake-functions ((editor::wsl-file-name-p (name) ,wsl))
	     ,@body))
       (dolist (b (buffer-list))
	 (unless (member b buffers)
	   (set-buffer b)
	   (set-buffer-modified-p nil)
	   (delete-buffer b)))
       (dolist (f (directory ,dir :absolute t))
	 (delete-file f))
       (delete-directory ,dir))))

(defun files-wsl-tests--write (file string)
  (with-open-file (o file :direction :output :encoding :binary)
    (princ string o)))

(defun files-wsl-tests--read (file)
  (with-open-file (s file :encoding :binary)
    (let ((o (make-string-output-stream)) c)
      (while (setq c (read-char s nil nil))
	(write-char c o))
      (get-output-stream-string o))))

(deftest wsl-file-name-p ()
  (mapcar #'(lambda (x) (editor::wsl-file-name-p x))
	  '("//wsl.localhost/Ubuntu/home/me/a" "//wsl$/Ubuntu/home/me/a"
	    "//WSL.LOCALHOST/Ubuntu/a" "//wsl.localhost/" "//server/share/a"
	    "C:/wsl.localhost/a" "//wslx/a/b" "/ssh:h:/a"))
  => (t t t nil nil nil nil nil))

(defun files-wsl-tests--run (dir)
  (flet ((path (name) (concat dir name)))
    (files-wsl-tests--write (path "one") "abc")
    (files-wsl-tests--write (path "crlf") "a\r\nb\r\n")
    (list
     ;; 新しいファイル
     (progn
       (find-file (path "new"))
       (insert "a\nb\n")
       (save-buffer)
       (files-wsl-tests--read (path "new")))
     ;; 改行のないファイル。開いただけでは、変更したことにならない
     (progn
       (find-file (path "one"))
       (let ((modified (buffer-modified-p)))
	 (goto-char (point-max))
	 (insert "\n")
	 (save-buffer)
	 (list modified (files-wsl-tests--read (path "one")))))
     ;; CRLF のファイルは変えない
     (progn
       (find-file (path "crlf"))
       (goto-char (point-max))
       (insert "c\n")
       (save-buffer)
       (files-wsl-tests--read (path "crlf")))
     ;; ファイルのないバッファを保存する。write-file はバッファを変えない
     (progn
       (set-buffer (create-new-buffer "*files-wsl-tests*"))
       (insert "x\n")
       (write-file (path "w") t)
       (list (files-wsl-tests--read (path "w")) (buffer-eol-code)))
     (progn
       (emacs-write-file (path "e"))
       (list (files-wsl-tests--read (path "e")) (buffer-eol-code)))
     ;; ほかのファイルのバッファを保存しても変えない
     (progn
       (find-file (path "crlf"))
       (write-file (path "copy") t)
       (files-wsl-tests--read (path "copy"))))))

(deftest wsl-new-file-is-lf ()
  (with-files-wsl-tests-directory (dir t)
    (files-wsl-tests--run dir))
  => ("a\nb\n" (nil "abc\n") "a\r\nb\r\nc\r\n" ("x\n" 1) ("x\n" 0) "a\r\nb\r\nc\r\n"))

(deftest wsl-new-file-eol-code-disabled ()
  "*remote-default-eol-code* が nil なら、ローカルと同じ"
  (let ((*remote-default-eol-code* nil))
    (with-files-wsl-tests-directory (dir t)
      (files-wsl-tests--run dir)))
  => ("a\r\nb\r\n" (nil "abc\r\n") "a\r\nb\r\nc\r\n" ("x\r\n" 1) ("x\r\n" 1) "a\r\nb\r\nc\r\n"))

(deftest local-new-file-is-crlf ()
  "ローカルのファイルは変えない"
  (with-files-wsl-tests-directory (dir nil)
    (files-wsl-tests--run dir))
  => ("a\r\nb\r\n" (nil "abc\r\n") "a\r\nb\r\nc\r\n" ("x\r\n" 1) ("x\r\n" 1) "a\r\nb\r\nc\r\n"))
