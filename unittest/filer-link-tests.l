;;; -*- Mode: Lisp; Package: user; Encoding: utf-8 -*-
;;;
;;; This file is part of xyzzy.
;;;
;;; ジャンクションの参照先の中身を、削除・移動しないことのテスト (xyzzy-022/xyzzy#421)

(defun filer-link-tests--write (file)
  (with-open-file (s file :direction :output)
    (princ "x" s)))

(defun filer-link-tests--list (dir)
  (sort (directory dir :recursive t) #'string<))

(defun filer-link-tests--cleanup (dir)
  "DIR を、リンクの参照先をたどらずに消す。"
  (unless (si:*directory-link-p dir)
    (dolist (f (directory dir :absolute t))
      (if (file-directory-p f)
	  (filer-link-tests--cleanup f)
	(delete-file f :if-access-denied :force))))
  (delete-directory dir :if-does-not-exist :skip :if-access-denied :force))

(defun filer-link-tests--call (fn)
  "次の構成の一時フォルダを作り、そのフォルダを引数にして FN を呼ぶ。
  target/keep.txt  target/sub/keep2.txt
  top/a.txt  top/link/ (target へのジャンクション)"
  (let ((dir (append-trail-slash (make-temp-file-name nil nil nil t))))
    (unwind-protect
	(progn
	  (create-directory (concat dir "target/"))
	  (create-directory (concat dir "target/sub/"))
	  (create-directory (concat dir "top/"))
	  (create-directory (concat dir "dest/"))
	  (filer-link-tests--write (concat dir "target/keep.txt"))
	  (filer-link-tests--write (concat dir "target/sub/keep2.txt"))
	  (filer-link-tests--write (concat dir "top/a.txt"))
	  (call-process (format nil "cmd.exe /c mklink /J \"~A\" \"~A\""
				(map-slash-to-backslash (concat dir "top/link"))
				(map-slash-to-backslash (concat dir "target")))
			:wait t :show :hide)
	  (funcall fn dir))
      (filer-link-tests--cleanup dir))))

(defun filer-link-tests--target (dir)
  (filer-link-tests--list (concat dir "target/")))

(defun filer-link-tests--delete (path &optional mask (non-empty :force))
  (let ((ed::if-access-denied :error)
	(ed::delete-non-empty-directory non-empty)
	(ed::*filer-delete-mask* mask)
	(ed::*filer-use-recycle-bin* nil))
    (declare (special ed::if-access-denied ed::delete-non-empty-directory
		      ed::*filer-delete-mask* ed::*filer-use-recycle-bin*))
    (ed::filer-do-delete (list path))))

(deftest directory-link-p ()
  (filer-link-tests--call
   #'(lambda (dir)
       (mapcar #'(lambda (f) (si:*directory-link-p (concat dir f)))
	       '("top/link" "top/link/" "top/link/sub/" "target/" "top/a.txt" "none" "none/"))))
  => (t t nil nil nil nil nil))

(deftest directory-link-p-root ()
  (list (si:*directory-link-p "C:/") (si:*directory-link-p "C:/*"))
  => (nil nil))

(deftest filer-delete-directory-containing-junction ()
  (filer-link-tests--call
   #'(lambda (dir)
       (filer-link-tests--delete (concat dir "top/"))
       (list (file-exist-p (concat dir "top")) (filer-link-tests--target dir))))
  => (nil ("keep.txt" "sub/" "sub/keep2.txt")))

(deftest filer-delete-junction ()
  (filer-link-tests--call
   #'(lambda (dir)
       (filer-link-tests--delete (concat dir "top/link/"))
       (list (file-exist-p (concat dir "top/link"))
	     (filer-link-tests--list (concat dir "top/"))
	     (filer-link-tests--target dir))))
  => (nil ("a.txt") ("keep.txt" "sub/" "sub/keep2.txt")))

;; 参照先がなくなったリンクも消せる
(deftest filer-delete-dangling-junction ()
  (filer-link-tests--call
   #'(lambda (dir)
       (filer-link-tests--delete (concat dir "target/"))
       (filer-link-tests--delete (concat dir "top/link/"))
       (filer-link-tests--list (concat dir "top/"))))
  => ("a.txt"))

;; マスクに一致するファイルだけを消すときは、リンクにも参照先にも触らない
(deftest filer-delete-mask-keeps-junction ()
  (filer-link-tests--call
   #'(lambda (dir)
       (filer-link-tests--delete (concat dir "top/") '("*.txt"))
       (list (directory (concat dir "top/")) (filer-link-tests--target dir))))
  => (("link/") ("keep.txt" "sub/" "sub/keep2.txt")))

;; 別のドライブへの移動 (rename-file がディレクトリで access-denied になる) では、参照先の
;; 中身をコピーする
(deftest filer-move-junction-to-another-drive ()
  (filer-link-tests--call
   #'(lambda (dir)
       (let ((ed::if-exists :error)
	     (ed::if-access-denied :error)
	     (rename (symbol-function 'rename-file)))
	 (declare (special ed::if-exists ed::if-access-denied))
	 (with-fake-functions
	     ((rename-file (from to &rest rest)
	       (if (file-directory-p from)
		   (error 'access-denied :pathname from)
		 (apply rename from to rest))))
	   (ed::filer-do-move (list (concat dir "top/")) (concat dir "dest/") (length dir))))
       (list (file-exist-p (concat dir "top"))
	     (filer-link-tests--list (concat dir "dest/"))
	     (si:*directory-link-p (concat dir "dest/top/link"))
	     (filer-link-tests--target dir))))
  => (nil
      ("top/" "top/a.txt" "top/link/" "top/link/keep.txt" "top/link/sub/"
       "top/link/sub/keep2.txt")
      nil
      ("keep.txt" "sub/" "sub/keep2.txt")))

(deftest delete-extracted-directory-keeps-link-target ()
  (filer-link-tests--call
   #'(lambda (dir)
       (ed::delete-extracted-directory (concat dir "top/"))
       (list (file-exist-p (concat dir "top")) (filer-link-tests--target dir))))
  => (nil ("keep.txt" "sub/" "sub/keep2.txt")))

(deftest netinst-delete-tree-keeps-link-target ()
  (progn
    (require "netinst/lib")
    (filer-link-tests--call
     #'(lambda (dir)
	 (funcall (find-symbol "delete-tree" "netinst") (concat dir "top/"))
	 (list (file-exist-p (concat dir "top")) (filer-link-tests--target dir)))))
  => (nil ("keep.txt" "sub/" "sub/keep2.txt")))
