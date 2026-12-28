;;; -*- Mode: Lisp; Package: EDITOR; Encoding: utf-8 -*-
;;;
;;; This file is part of xyzzy.
;;;
;;; netinst/archive.l --- パッケージの書庫の一覧と展開
;;;
;;; zip は netinst/zip.l、cab は netinst/cab.l で読む。ほかの形式 (lzh tgz など) は
;;; 書庫 DLL を使う。
;;; 形式は拡張子ではなく内容で見分ける。

(eval-when (:compile-toplevel :load-toplevel :execute)
  (require "netinst/defs")
  (require "netinst/macro"))
(require "netinst/lib")
(require "netinst/zip")
(require "netinst/cab")

(provide "netinst/archive")

(in-package "netinst")

(defun archive-type (file)
  "FILE の形式を返す。分からなければ nil。"
  (let ((head (read-file-bytes file 8)))
    (cond ((zip-file-p head) :zip)
	  ((string-match "^..-l[hz].-" head) :lzh)
	  ((string-match "^\x1f\x8b" head) :gzip)
	  ((string-match "^BZh" head) :bzip2)
	  ((string-match "^MSCF" head) :cab)
	  ((string-match "^7z\xbc\xaf" head) :7z)
	  ((string-match "^Rar!" head) :rar)
	  (t nil))))

(defun archive-dll (type)
  (case type
    (:lzh :unlha32)
    ((:gzip :bzip2) :tar32)
    (:7z :7-zip)
    (:rar :unrar32)
    (t nil)))

(defun archive-dll-error (file type c)
  "書庫 DLL を使って失敗したときに、DLL がないのが原因なら、必要な DLL を伝える。"
  (let ((dll (archive-dll type)))
    (if (and dll
	     (null (ignore-errors (archiver-dll-version dll))))
	(ni-error "~A 形式の書庫を展開するには、書庫 DLL の ~A が必要です。~%xyzzy.exe と同じフォルダなどに置いてください。~%~%~A"
		  (string-downcase (symbol-name type))
		  (get dll 'archiver-dll-file-name)
		  file)
      (ni-error "書庫を展開できません: ~A~%~A" file (si:*condition-string c)))))

(defun archive-names (file)
  "書庫 FILE にあるファイル (フォルダは除く) の名前のリストを返す。区切りは /。"
  (let ((type (archive-type file)))
    (remove-if #'(lambda (name) (string-match "/$" name))
	       (case type
		 (:zip
		  (mapcar #'zip-entry-name (zip-entries (read-file-bytes file))))
		 (:cab
		  (cab-names file))
		 (t
		  (handler-case
		      (mapcar #'(lambda (x) (map-backslash-to-slash (car x)))
			      (list-archive file))
		    (error (c)
		      (archive-dll-error file type c))))))))

(defun archive-directories (file dir)
  "書庫 FILE にあるフォルダの名前 (末尾は /) のリストを返す。DIR は、FILE を展開した
フォルダ。書庫 DLL の一覧にはフォルダが入らないことがあるので、展開したものを見る。
cab にフォルダはない。"
  (case (archive-type file)
    (:zip
     (mapcar #'zip-entry-name
	     (remove-if-not #'zip-directory-entry-p
			    (zip-entries (read-file-bytes file)))))
    (:cab nil)
    (t
     (remove-if-not #'(lambda (name) (string-match "/$" name))
		    (directory dir :recursive t)))))

(defun check-no-links (dir)
  "書庫 DLL が DIR に展開したものに、リンク (シンボリックリンクなど) があればエラーに
する。リンクの先は DIR の外かもしれない。"
  (dolist (path (directory dir :absolute t :recursive t))
    (unless (zerop (logand (get-file-attributes path) #x400))
      (ni-error "書庫にリンクがあるので、中止しました: ~A" path))))

(defun archive-extract (file names dir &optional check-crc)
  "書庫 FILE の NAMES のファイルを DIR に展開する。書庫 DLL を使うときは、すべての
ファイルを展開する。NAMES は、DIR の外を指さないことを確かめたものを渡すこと。"
  (let ((type (archive-type file)))
    (case type
      (:zip
       (let ((z (read-file-bytes file))
	     (wanted (make-hash-table :test #'equal)))
	 (dolist (name names)
	   (setf (gethash name wanted) t))
	 (dolist (entry (zip-entries z))
	   (let ((name (zip-entry-name entry)))
	     (when (gethash name wanted)
	       (ni-message "extracting ~A" name)
	       (write-file-bytes (merge-pathnames name dir)
				 (zip-entry-bytes z entry check-crc)
				 (zip-entry-time entry)))))))
      (:cab
       (cab-extract file names dir))
      (t
       (handler-case
	   (progn
	     (extract-archive file dir)
	     (check-no-links dir))
	 (error (c)
	   (archive-dll-error file type c)))))
    (dolist (name names t)
      (unless (file-exist-p (merge-pathnames name dir))
	(ni-error "展開されたファイルがありません: ~A" name)))))
