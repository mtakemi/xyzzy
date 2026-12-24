;;; -*- Mode: Lisp; Package: EDITOR; Encoding: utf-8 -*-
;;;
;;; This file is part of xyzzy.
;;;
;;; netinst/zip.l --- zip を書庫 DLL なしで読む
;;;
;;; 書庫の内容は、1 文字が 1 バイトの文字列 (read-file-bytes) で渡す。
;;; 無圧縮と deflate だけに対応する。暗号化、分割、ZIP64 には対応しない。
;;; ファイル名は書かれているまま返すので、保存先を決める側で確かめること
;;; (netinst/install.l の check-install-path)。

(eval-when (:compile-toplevel :load-toplevel :execute)
  (require "netinst/defs")
  (require "netinst/macro"))
(require "netinst/lib")

(provide "netinst/zip")

(in-package "netinst")

(defvar *zip-max-total-size* (* 200 1024 1024)
  "zip を展開した大きさの合計の上限 (バイト)。")

(defvar *zip-max-entries* 10000
  "zip に入っているファイルの数の上限。")

(defstruct zip-entry
  name						; 区切りは /。フォルダは / で終わる
  flags
  method
  time						; universal-time。分からなければ nil
  crc
  compressed-size
  size
  offset)

(defun zip-error (fmt &rest args)
  (ni-error "zip を読めません: ~A" (apply #'format nil fmt args)))

(defun zip-u16 (z i)
  (unless (<= 0 i (- (length z) 2))
    (zip-error "データが途中で終わっています"))
  (+ (char-code (char z i))
     (* 256 (char-code (char z (1+ i))))))

(defun zip-u32 (z i)
  (+ (zip-u16 z i)
     (* 65536 (zip-u16 z (+ i 2)))))

(defun zip-bytes (z start size)
  (unless (<= 0 start (+ start size) (length z))
    (zip-error "データが途中で終わっています"))
  (subseq z start (+ start size)))

(defun zip-file-p (bytes)
  "BYTES (先頭の 4 バイト以上) が zip なら t を返す。"
  (and (string-match "^PK\\(\x3\x4\\|\x5\x6\\)" bytes) t))

(defun zip-find-end (z)
  "End of central directory の位置を返す。"
  (let ((i (- (length z) 22))
	(limit (max 0 (- (length z) 22 65535))))
    (loop
      (when (< i limit)
	(zip-error "ファイルの一覧がありません"))
      (when (and (char= (char z i) #\P)
		 (= (zip-u32 z i) #x06054b50)
		 (= (+ i 22 (zip-u16 z (+ i 20))) (length z)))
	(return i))
      (decf i))))

(defun zip-time (time date)
  "DOS 形式の日時を universal-time にする。正しくなければ nil。"
  (let ((day (logand date 31))
	(month (logand (ash date -5) 15)))
    (when (and (<= 1 day 31) (<= 1 month 12))
      (ignore-errors
       (encode-universal-time (min 59 (* 2 (logand time 31)))
			      (logand (ash time -5) 63)
			      (ash time -11)
			      day month
			      (+ 1980 (ash date -9)))))))

(defun zip-entries (z)
  "zip の内容 Z にあるファイルとフォルダを、zip-entry のリストで返す。"
  (let* ((end (zip-find-end z))
	 (count (zip-u16 z (+ end 10)))
	 (p (zip-u32 z (+ end 16)))
	 (total 0)
	 entries)
    (when (or (= count #xffff) (= p #xffffffff))
      (zip-error "ZIP64 には対応していません"))
    (when (> count *zip-max-entries*)
      (zip-error "ファイルが多すぎます (~D 個まで)" *zip-max-entries*))
    (unless (and (zerop (zip-u16 z (+ end 4)))
		 (= count (zip-u16 z (+ end 8))))
      (zip-error "分割された書庫には対応していません"))
    (dotimes (i count)
      (unless (= (zip-u32 z p) #x02014b50)
	(zip-error "ファイルの一覧が壊れています"))
      (let* ((flags (zip-u16 z (+ p 8)))
	     (name-size (zip-u16 z (+ p 28)))
	     (name (convert-encoding-to-internal
		    (if (logbitp 11 flags) *encoding-utf8n* *encoding-sjis*)
		    (zip-bytes z (+ p 46) name-size)))
	     (entry (make-zip-entry
		     :name (map-backslash-to-slash name)
		     :flags flags
		     :method (zip-u16 z (+ p 10))
		     :time (zip-time (zip-u16 z (+ p 12)) (zip-u16 z (+ p 14)))
		     :crc (zip-u32 z (+ p 16))
		     :compressed-size (zip-u32 z (+ p 20))
		     :size (zip-u32 z (+ p 24))
		     :offset (zip-u32 z (+ p 42)))))
	(when (> (incf total (zip-entry-size entry)) *zip-max-total-size*)
	  (zip-error "展開すると大きすぎます (合計 ~D バイトまで)" *zip-max-total-size*))
	(push entry entries)
	(incf p (+ 46 name-size (zip-u16 z (+ p 30)) (zip-u16 z (+ p 32))))))
    (nreverse entries)))

(defun zip-directory-entry-p (entry)
  (string-match "/$" (zip-entry-name entry)))

;; CRC-32 の表。32bit の整数を避けて速くするため、上位と下位の 16bit に分ける
(defvar *zip-crc-table-high* nil)
(defvar *zip-crc-table-low* nil)

(defun zip-crc-init ()
  (let ((high (make-vector 256))
	(low (make-vector 256)))
    (dotimes (n 256)
      (let ((h 0)
	    (l n))
	(dotimes (k 8)
	  (let ((odd (logbitp 0 l)))
	    (setq l (logior (ash l -1) (ash (logand h 1) 15)))
	    (setq h (ash h -1))
	    (when odd
	      (setq h (logxor h #xedb8))
	      (setq l (logxor l #x8320)))))
	(setf (svref high n) h)
	(setf (svref low n) l)))
    (setq *zip-crc-table-high* high)
    (setq *zip-crc-table-low* low)))

(defun zip-crc32 (bytes)
  "BYTES の CRC-32 を返す。1 MB に 2 秒くらいかかる。"
  (unless *zip-crc-table-low*
    (zip-crc-init))
  (let ((h #xffff)
	(l #xffff)
	(high *zip-crc-table-high*)
	(low *zip-crc-table-low*)
	(size (length bytes))
	(i 0)
	k)
    (while (< i size)
      (setq k (logand (logxor l (char-code (char bytes i))) 255))
      (setq l (logxor (logior (ash l -8) (ash (logand h 255) 8)) (svref low k)))
      (setq h (logxor (ash h -8) (svref high k)))
      (setq i (1+ i)))
    (+ (* 65536 (logxor h #xffff)) (logxor l #xffff))))

(defconstant *zip-gzip-header*
  (map 'string #'code-char '(31 139 8 0 0 0 0 0 0 3)))

(defun zip-entry-bytes (z entry &optional check-crc)
  "ENTRY を展開した内容を返す。CHECK-CRC が non-nil なら CRC も確かめる。"
  (let ((name (zip-entry-name entry))
	(offset (zip-entry-offset entry)))
    (when (logbitp 0 (zip-entry-flags entry))
      (zip-error "暗号化されています: ~A" name))
    (unless (= (zip-u32 z offset) #x04034b50)
      (zip-error "壊れています: ~A" name))
    (let* ((data (zip-bytes z
			    (+ offset 30
			       (zip-u16 z (+ offset 26))
			       (zip-u16 z (+ offset 28)))
			    (zip-entry-compressed-size entry)))
	   (bytes (case (zip-entry-method entry)
		    (0 data)
		    (8 (handler-case
			   ;; gzip の形にすると、本体の zlib で展開できる
			   (ed::http-split-bytes
			    (si:inflate-stream (concat *zip-gzip-header* data)
					       nil (zip-entry-size entry)))
			 (error (c)
			   (zip-error "壊れています: ~A (~A)"
				      name (si:*condition-string c)))))
		    (t
		     (zip-error "対応していない圧縮方法です (~D): ~A"
				(zip-entry-method entry) name)))))
      (unless (and (= (length bytes) (zip-entry-size entry))
		   (or (null check-crc)
		       (= (zip-crc32 bytes) (zip-entry-crc entry))))
	(zip-error "壊れています: ~A" name))
      bytes)))
