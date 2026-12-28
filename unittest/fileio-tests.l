;;; -*- Mode: Lisp; Package: user; Encoding: utf-8 -*-
;;; fileio-tests.l
;;;
;;; ファイルの保存 (src/fileio.cc、src/vfs.cc)。

(defmacro with-fileio-tests-file ((file attributes) &body body)
  "内容が abc で、属性が ATTRIBUTES のファイル FILE を作って BODY を実行する。"
  `(let* ((dir (append-trail-slash (make-temp-file-name "fio" nil nil t)))
	  (,file (concat dir "test.txt")))
     (unwind-protect
	 (progn
	   (with-open-file (s ,file :direction :output :if-does-not-exist :create)
	     (princ "abc" s))
	   (set-file-attributes ,file ,attributes)
	   ,@body)
       (dolist (f (directory dir :absolute t :file-only t))
	 (set-file-attributes f 0)
	 (delete-file f))
       (delete-directory dir))))

(defun fileio-tests--read (file)
  (with-open-file (s file)
    (values (read-line s nil))))

(defun fileio-tests--save (attributes by-copying)
  "属性が ATTRIBUTES のファイルに X を書き足して保存し、(結果 内容 隠し・システム属性)
を返す。"
  (with-fileio-tests-file (file attributes)
    (let ((buffer nil)
	  result)
      (unwind-protect
	  (save-excursion
	    (find-file file)
	    (setq buffer (selected-buffer))
	    (setq buffer-read-only nil)
	    (make-local-variable 'make-backup-files)
	    (setq make-backup-files nil)
	    (make-local-variable 'backup-by-copying)
	    (setq backup-by-copying by-copying)
	    (goto-char (point-max))
	    (insert "X")
	    (setq result (handler-case (progn (save-buffer) :saved)
			   (error () :error))))
	(when buffer
	  (set-buffer-modified-p nil buffer)
	  (delete-buffer buffer)))
      (list result (fileio-tests--read file)
	    (logand (get-file-attributes file) 6)))))

(deftest save-hidden-file ()
  "隠しファイルやシステムファイルも、属性を残したまま保存できる"
  (list (fileio-tests--save 32 t)
	(fileio-tests--save 34 t)
	(fileio-tests--save 36 t)
	(fileio-tests--save 38 t)
	(fileio-tests--save 34 nil))
  => ((:saved "abcX" 0) (:saved "abcX" 2) (:saved "abcX" 4) (:saved "abcX" 6)
      (:saved "abcX" 2)))

(deftest save-read-only-file ()
  "書き込み禁止のファイルには、これまでどおり保存しない"
  (list (fileio-tests--save 33 t)
	(fileio-tests--save 35 t))
  => ((:error "abc" 0) (:error "abc" 2)))

(deftest overwrite-hidden-file-by-stream ()
  "write-region と with-open-file でも、隠しファイルを上書きできる"
  (values
   (with-fileio-tests-file (file 34)
     (with-open-file (s file :direction :output :if-exists :overwrite
			:if-does-not-exist :create)
       (princ "xyz" s))
     (list (fileio-tests--read file) (logand (get-file-attributes file) 6)))
   (with-fileio-tests-file (file 34)
     (let ((buffer (create-new-buffer "*fileio-tests*")))
       (unwind-protect
	   (save-excursion
	     (set-buffer buffer)
	     (insert "region")
	     (write-region (point-min) (point-max) file))
	 (set-buffer-modified-p nil buffer)
	 (delete-buffer buffer)))
     (list (fileio-tests--read file) (logand (get-file-attributes file) 6))))
  => ("xyz" 2)
  => ("region" 2))

(defun fileio-tests--save-with-backup-directory (chars by-copying)
  "長さが CHARS 文字で実在しないフォルダにバックアップを作るようにして保存し、
(結果 自動保存の結果 内容 フォルダにあるファイル) を返す。"
  (with-fileio-tests-file (file 32)
    (let ((buffer nil)
	  (backup-dir (concat "C:/" (make-sequence 'string (- chars 4)
						   :initial-element #\あ) "/"))
	  result auto-save)
      (unwind-protect
	  (save-excursion
	    (find-file file)
	    (setq buffer (selected-buffer))
	    (make-local-variable 'make-backup-files)
	    (setq make-backup-files t)
	    (make-local-variable 'backup-by-copying)
	    (setq backup-by-copying by-copying)
	    (make-local-variable 'ed::*make-backup-filename-hook*)
	    (setq ed::*make-backup-filename-hook* #'(lambda (name) backup-dir))
	    (make-local-variable 'ed::*auto-save-to-backup-directory*)
	    (setq ed::*auto-save-to-backup-directory* t)
	    (goto-char (point-max))
	    (insert "X")
	    (setq auto-save (handler-case (progn (do-auto-save) :done)
			      (error () :error)))
	    (setq result (handler-case (progn (save-buffer) :saved)
			   (error () :error))))
	(when buffer
	  (set-buffer-modified-p nil buffer)
	  (delete-buffer buffer)))
      (list result auto-save (fileio-tests--read file)
	    (directory dir :file-only t)))))

(deftest save-with-too-long-backup-directory ()
  "バックアップ先が長すぎるときは、異常終了せずにエラーにし、元のファイルを変えない"
  ;; 「あ」は 2 バイト。510 文字では、ファイル名を足すと 1024 バイトを超える
  (list (fileio-tests--save-with-backup-directory 100 nil)
	(fileio-tests--save-with-backup-directory 509 nil)
	(fileio-tests--save-with-backup-directory 510 nil)
	(fileio-tests--save-with-backup-directory 511 nil)
	(fileio-tests--save-with-backup-directory 510 t)
	(fileio-tests--save-with-backup-directory 600 nil))
  => ((:error :done "abc" ("test.txt"))
      (:error :done "abc" ("test.txt"))
      (:error :done "abc" ("test.txt"))
      (:error :done "abc" ("test.txt"))
      (:error :done "abc" ("test.txt"))
      (:error :done "abc" ("test.txt"))))
