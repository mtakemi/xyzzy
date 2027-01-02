;;; -*- Mode: Lisp; Package: user; Encoding: utf-8 -*-
;;;
;;; This file is part of xyzzy.
;;;
;;; 2GB 以上のファイルを、途中までの短いファイルとして開かないことのテスト (xyzzy-022/xyzzy#348)

(defun large-file-tests--call (size fn)
  "SIZE バイトのスパースファイル (ディスクはほとんど使わない) を作り、その名前で FN を呼ぶ。"
  (let ((file (make-temp-file-name)))
    (unwind-protect
	(progn
	  (with-open-file (s file :direction :output :if-exists :supersede)
	    (princ "head" s))
	  (call-process (format nil "cmd.exe /c fsutil sparse setflag \"~A\" && fsutil file seteof \"~:*~A\" ~D"
				(map-slash-to-backslash file) size)
			:wait t :show :hide)
	  (unless (eql (file-length file) size)
	    (error "スパースファイルを作れません"))
	  (funcall fn file))
      (delete-file file :if-does-not-exist :skip))))

(defun large-file-tests--open (size)
  "find-file の結果と、ファイルを開いたバッファが残っていないことを返す。"
  (large-file-tests--call size
   #'(lambda (file)
       (list (handler-case (progn (find-file file) :opened)
	       (file-error (c) :file-error))
	     (get-file-buffer file)))))

(deftest find-file-over-4gb ()
  (large-file-tests--open 4294967316)
  => (:file-error nil))

(deftest find-file-3gb ()
  (large-file-tests--open 3221225472)
  => (:file-error nil))

(deftest find-file-2gb ()
  (large-file-tests--open 2147483648)
  => (:file-error nil))

;; 読む範囲を指定すれば、大きなファイルの一部を読める
#+win64
(deftest insert-file-contents-part-of-large-file ()
  (large-file-tests--call 4294967316
   #'(lambda (file)
       (with-temp-buffer
	(insert-file-contents file nil 1 6)
	(list (buffer-size) (buffer-substring 0 3)))))
  => (6 "ead"))

;; 読めないときに、今のバッファの内容を消さない (revert-buffer も使う)
(deftest read-file-large-file-keeps-buffer ()
  (large-file-tests--call 4294967316
   #'(lambda (file)
       (with-temp-buffer
	(insert "abc")
	(set-buffer-modified-p nil)
	(list (handler-case (progn (ed::read-file file) :read)
		(error (c) :error))
	      (buffer-size)))))
  => (:error 3))

#+win64
(deftest compare-file-large-file ()
  (large-file-tests--call 4294967300
   #'(lambda (file)
       (let ((small (make-temp-file-name)))
	 (unwind-protect
	     (progn
	       (with-open-file (s small :direction :output :if-exists :supersede)
		 (princ "head" s))
	       (compare-file file small))
	   (delete-file small)))))
  => nil)
