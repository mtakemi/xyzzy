;;; -*- Mode: Lisp; Package: EDITOR; Encoding: utf-8 -*-
;;;
;;; This file is part of xyzzy.
;;;
;;; netinst/cab.l --- cab を書庫 DLL なしで読む
;;;
;;; cab32.dll には 64bit 版がないので、Windows の setupapi.dll を使う。ファイルごとに
;;; 展開先を指定できるので、書庫に書かれた名前がそのまま保存先になることはない。

(eval-when (:compile-toplevel :load-toplevel :execute)
  (require "netinst/defs")
  (require "netinst/macro")
  (require "foreign"))
(require "netinst/lib")
(require "netinst/zip")

(provide "netinst/cab")

(in-package "netinst")

;; SetupIterateCabinet の通知と、その答え
(defconstant *cab-notify-cabinet-info* #x10)
(defconstant *cab-notify-file* #x11)
(defconstant *cab-notify-need-cabinet* #x12)
(defconstant *cab-notify-extracted* #x13)
(defconstant *cab-abort* 0)
(defconstant *cab-extract* 1)
(defconstant *cab-skip* 2)
(defconstant *cab-error-cancelled* 1223)

(defconstant *cab-pointer-size* #+win64 8 #-win64 4)

;; FILE_IN_CABINET_INFO の大きさ (末尾の詰め物を除く)
(defconstant *cab-info-size* (+ *cab-pointer-size* 14 260))

(defvar *cab-file-function* nil)
(defvar *cab-error* nil)

(c:define-dll-entry
  c:int
  cab-setup-iterate (c:char* c:u_long c:void* c:void*)
  "setupapi" "SetupIterateCabinetA")

(defun cab-error (fmt &rest args)
  (ni-error "cab を読めません: ~A" (apply #'format nil fmt args)))

(defun cab-pointer (chunk offset)
  #+win64 (si:unpack-uint64 chunk offset)
  #-win64 (si:unpack-uint32 chunk offset))

(defun cab-notify-file (address)
  "書庫のファイル 1 つの通知に答える。"
  (let* ((info (si:make-chunk nil *cab-info-size* nil address))
	 (name (map-backslash-to-slash
		(si:unpack-string (si:make-chunk nil 260 nil (cab-pointer info 0)) 0)))
	 (target (funcall *cab-file-function* name
			  (si:unpack-uint32 info *cab-pointer-size*))))
    (if target
	(let ((bytes (si:make-string-chunk (map-slash-to-backslash target))))
	  (unless (< (si:chunk-size bytes) 260)
	    (cab-error "展開先の名前が長すぎます: ~A" target))
	  (si:pack-string info (+ *cab-pointer-size* 14) (map-slash-to-backslash target))
	  *cab-extract*)
      *cab-skip*)))

(c:defun-c-callable
  c:u_int
  cab-callback ((c:void* context) (c:u_int code) (c:void* param1) (c:void* param2))
  ;; C の関数の中から呼ばれるので、エラーは覚えておいて、戻ってから知らせる
  (handler-case
      (cond (*cab-error* *cab-error-cancelled*)
	    ((= code *cab-notify-file*)
	     (cab-notify-file param1))
	    ((= code *cab-notify-need-cabinet*)
	     (cab-error "分割された書庫には対応していません"))
	    (t 0))
    ((or error quit) (c)
      (setq *cab-error* c)
      (if (= code *cab-notify-file*) *cab-abort* *cab-error-cancelled*))))

(defun cab-iterate (file fn)
  "書庫 FILE のファイルごとに、名前と大きさを引数にして FN を呼ぶ。FN が返した
パスに展開し、nil なら展開しない。"
  (let ((*cab-file-function* fn)
	(*cab-error* nil)
	(path (si:make-string-chunk (map-slash-to-backslash file))))
    (let ((result (cab-setup-iterate path 0 #'cab-callback 0)))
      (when *cab-error*
	(error *cab-error*))
      (when (zerop result)
	(cab-error "壊れているか、対応していない形式です")))
    t))

(defun cab-names (file)
  "書庫 FILE にあるファイルの名前のリストを返す。区切りは /。"
  (let ((names nil)
	(total 0))
    (cab-iterate file
		 #'(lambda (name size)
		     (push name names)
		     (when (> (length names) *zip-max-entries*)
		       (cab-error "ファイルが多すぎます (~D 個まで)" *zip-max-entries*))
		     (when (> (incf total size) *zip-max-total-size*)
		       (cab-error "展開すると大きすぎます (合計 ~D バイトまで)" *zip-max-total-size*))
		     nil))
    (nreverse names)))

(defun cab-extract (file names dir)
  "書庫 FILE の NAMES のファイルを DIR に展開する。"
  (let ((wanted (make-hash-table :test #'equal)))
    (dolist (name names)
      (setf (gethash name wanted) t))
    (cab-iterate file
		 #'(lambda (name size)
		     (when (gethash name wanted)
		       (let ((path (merge-pathnames name dir)))
			 (ni-message "extracting ~A" name)
			 (ensure-directory (directory-namestring path))
			 path))))))
