;;; -*- Mode: Lisp; Package: EDITOR; Encoding: utf-8 -*-
;;;
;;; This file is part of xyzzy.
;;;
;;; NetInstaller for xyzzy (https://github.com/torihat/ni) をもとにしている。
;;; 著作権とライセンスは LEGAL.md を参照。
;;;
; netinst/lib.l
;
; by HATTORI Masashi

(eval-when (:compile-toplevel :load-toplevel :execute)
  (require "netinst/defs")
  (require "netinst/macro"))

(provide "netinst/lib")

(in-package "netinst")

;;; メッセージ

(defun ni-message (fmt &rest args)
  (apply #'message (concat *prog-name* ": " fmt) args))

(defun ni-msgbox (fmt &rest args)
  (message-box (apply #'format nil fmt args)
	       *prog-name*))

(defun ni-error (fmt &rest args)
  (apply #'error (concat *prog-name* "~%" fmt) args))

;;; ファイル

(defun read-file-bytes (file &optional max)
  "FILE の内容 (MAX があれば先頭の MAX バイト) を、1 文字が 1 バイトの文字列で返す。"
  (with-open-file (is file :direction :input :encoding :binary)
    (let ((chunk (make-vector 65536 :element-type 'character :fill-pointer 0))
	  (rest max))
      (with-output-to-string (os)
	(loop
	  (when (and rest (<= rest 0))
	    (return))
	  (setf (fill-pointer chunk) 0)
	  (unless (and (read-into chunk is nil nil (min 65536 (or rest 65536)))
		       (plusp (length chunk)))
	    (return))
	  (princ chunk os)
	  (when rest
	    (decf rest (length chunk))))))))

(defun write-file-bytes (file bytes &optional time)
  "FILE に BYTES を書く。書き終えてから置き換えるので、途中で失敗しても元の内容が残る。"
  (let ((tmp (concat file ".ni-tmp"))
	(done nil))
    (ensure-directory (directory-namestring file))
    (unwind-protect
	(progn
	  (with-open-file (os tmp
			      :direction :output
			      :if-exists :supersede
			      :if-does-not-exist :create
			      :encoding :binary)
	    (princ bytes os))
	  (when time
	    (set-file-write-time tmp time))
	  (rename-file tmp file :if-exists :overwrite)
	  (setq done t))
      (unless done
	(ignore-errors (delete-file tmp :if-does-not-exist :skip))))
    t))

(defun ensure-directory (dir)
  (unless (file-directory-p dir)
    (create-directory dir :if-exists :skip)))

(defun delete-tree (dir)
  "DIR を中身ごと削除する。*tmp-directory* の下だけに使う。"
  (when (file-directory-p dir)
    (dolist (f (sort (directory dir :absolute t :recursive t)
		     #'> :key #'length))
      (if (file-directory-p f)
	  (delete-directory f :if-does-not-exist :skip :if-access-denied :skip)
	(delete-file f :if-does-not-exist :skip :if-access-denied :force)))
    (delete-directory dir :if-does-not-exist :skip :if-access-denied :skip)))

;;; データ (packages.l sites.l installed.l)

(defun data-declared-encoding (bytes)
  "BYTES の 1 行目のモード行に Encoding: があれば、その文字コードを返す。"
  (let ((line (subseq bytes 0 (or (position #\LFD bytes) (length bytes)))))
    (when (string-matchp "-\\*-.*Encoding:[ \t]*\\([-_A-Za-z0-9]+\\).*-\\*-" line)
      (let ((enc (gethash (string-downcase (match-string 1))
			  *mime-charset-name-hash-table*)))
	(and (char-encoding-p enc) enc)))))

(defun data-decode (bytes)
  "BYTES を文字列にする。文字コードは、BOM、モード行の Encoding:、UTF-8 として
正しい日本語かどうかの順に調べ、どれでもなければ Shift_JIS とする。"
  (when (string-match "^\xef\xbb\xbf" bytes)
    (return-from data-decode
      (convert-encoding-to-internal *encoding-utf8n* (subseq bytes 3))))
  (let ((enc (data-declared-encoding bytes)))
    (unless enc
      (let ((detected (detect-char-encoding bytes)))
	(setq enc (if (and (char-encoding-p detected)
			   (eq (char-encoding-type detected) :utf8))
		      *encoding-utf8n*
		    *encoding-sjis*))))
    (convert-encoding-to-internal enc bytes)))

(defconstant *data-max-depth* 20
  "一覧のかっこの深さの上限。正しい一覧は 6 段くらい。")

(defun data-read-from-string (string)
  "STRING から式をすべて読む。ネットワークから届いたデータも読むので、本体の read は
使わず、リスト・文字列・整数・nil・コメントだけを読む。#. で式を実行させたり、深い
入れ子で xyzzy を異常終了させたり、循環したリストを作ったりできない。"
  (let ((pos 0)
	(size (length string)))
    (labels ((fail (fmt &rest args)
	       (error "データの形式が正しくありません (~D 文字目): ~A"
		      pos (apply #'format nil fmt args)))
	     (skip ()
	       ;; 空白とコメントを飛ばす。終わりなら nil
	       (loop
		 (unless (string-match "[^ \t\r\n\f]" string pos)
		   (setq pos size)
		   (return nil))
		 (setq pos (match-beginning 0))
		 (cond ((char= (char string pos) #\;)
			(setq pos (or (position #\LFD string :start pos) size)))
		       ((and (char= (char string pos) #\#)
			     (< (1+ pos) size)
			     (char= (char string (1+ pos)) #\|))
			(unless (string-match "|#" string (+ pos 2))
			  (fail "コメントが閉じていません"))
			(setq pos (match-end 0)))
		       (t
			(return t)))))
	     (read-string ()
	       (let ((start pos)
		     (escaped nil))
		 (incf pos)
		 (loop
		   (unless (string-match "\\\\\\|\"" string pos)
		     (fail "文字列が閉じていません"))
		   (setq pos (match-end 0))
		   (when (char= (char string (1- pos)) #\")
		     (return))
		   ;; \ の次の文字は、" でも終わりではない
		   (setq escaped t)
		   (incf pos)
		   (when (> pos size)
		     (fail "文字列が閉じていません")))
		 (if escaped
		     ;; 1 つの文字列だけなので、\n などの解釈は本体に任せてよい
		     (let ((*readtable* (copy-readtable nil)))
		       (read-from-string (subseq string start pos)))
		   (subseq string (1+ start) (1- pos)))))
	     (read-atom ()
	       (let* ((end (or (string-match "[ \t\r\n\f()\";]" string pos) size))
		      (token (subseq string pos end)))
		 (when (string-match "[#'`,|\\]" token)
		   (fail "使えない書き方です: ~A" (display-text token)))
		 (setq pos end)
		 (cond ((string= token ".") :dot)
		       ((string-equal token "nil") nil)
		       ((and (string-match "^[-+]?[0-9]+\\.?$" token)
			     (<= (length token) 18))
			(parse-integer (string-right-trim "." token)))
		       ;; 1.0 のようなバージョンは文字列として扱う
		       ((string-match "^[0-9.]+$" token) token)
		       (t :unknown))))
	     (read-list (depth)
	       (when (> depth *data-max-depth*)
		 (fail "かっこが深すぎます"))
	       (incf pos)
	       (let ((items nil))
		 (loop
		   (unless (skip)
		     (fail "かっこが閉じていません"))
		   (when (char= (char string pos) #\))
		     (incf pos)
		     (return (nreverse items)))
		   (let ((item (read-item depth)))
		     (if (eq item :dot)
			 (let (tail)
			   (unless (and items (skip))
			     (fail ". の使い方が正しくありません"))
			   (setq tail (read-item depth))
			   (unless (and (not (eq tail :dot))
					(skip)
					(char= (char string pos) #\)))
			     (fail ". の使い方が正しくありません"))
			   (incf pos)
			   (let ((result (nreverse items)))
			     (rplacd (last result) tail)
			     (return result)))
		       (push item items))))))
	     (read-item (depth)
	       (let ((c (char string pos)))
		 (cond ((char= c #\() (read-list (1+ depth)))
		       ((char= c #\)) (fail "かっこの数が合いません"))
		       ((char= c #\") (read-string))
		       (t (read-atom))))))
      (let ((data nil))
	(while (skip)
	  (push (read-item 0) data))
	(nreverse data)))))

(defun data-read-from-file (file)
  (data-read-from-string (data-decode (read-file-bytes file))))

(defun data-write-to-file (file data)
  "DATA の要素を 1 行ずつ書く。以前の NetInstaller でも読めるように Shift_JIS で
書き、Shift_JIS にない文字があるときだけ UTF-8 にする。"
  (let ((string (let ((*print-base* 10)
		      (*print-length* nil)
		      (*print-level* nil)
		      (*print-circle* nil)
		      (*print-pretty* nil)
		      (*package* (find-package "netinst")))
		  (format nil "~{~S~%~}" data))))
    (write-file-bytes
     file
     (if (si:shift-jis-string-p string)
	 (ed::http-string-to-bytes string *encoding-sjis*)
       (ed::http-string-to-bytes (concat ";;; -*- Encoding: utf-8 -*-\n" string)
				 *encoding-utf8n*)))))

;; 値が文字列の項目
(defconstant *app-string-keys*
  '("name" "version" "author" "file" "src" "description" "md5" "sha256"
    "changes" "notice" "load-after-install" "load-before-uninstall"
    "site" "site-src" "github" "ref" "archive-root"))

;; 改行を残す項目。ほかは 1 行にする
(defconstant *app-text-keys* '("description" "changes" "notice"))
(defconstant *site-string-keys*
  '("name" "author" "url" "description" "src"))

(defun normalize-string (value)
  (cond ((stringp value) value)
	((numberp value) (princ-to-string value))
	(t nil)))

(defun normalize-one-line (string)
  "一覧の表示や確認の文が崩れないように、改行などの制御文字を空白にする。"
  (substitute-if #\SPC #'(lambda (c) (or (< (char-code c) 32) (= (char-code c) 127))) string))

(defun display-text (string)
  "一覧に書かれた STRING を、確認の文に入れられるように、1 行で長すぎない形にする。"
  (let ((s (normalize-one-line string)))
    (if (> (length s) 200)
	(concat (subseq s 0 200) "...")
      s)))

(defun normalize-app (app)
  "一覧に書かれたパッケージ APP の、形式が正しくない項目を除く。名前がなければ nil。"
  (let (result)
    (dolist (x app)
      (when (and (consp x) (stringp (car x)))
	(let* ((key (car x))
	       (val (cdr x))
	       (new (cond ((equal key "time")
			   (if (integerp val) val 0))
			  ((member key '("depends" "category") :test #'equal)
			   (if (listp val)
			       (remove-if-not #'stringp val)
			     (and (stringp val) (list val))))
			  ((equal key "install-files")
			   (and (listp val)
				(remove-if-not #'(lambda (f)
						   (and (consp f)
							(stringp (car f))
							(stringp (cdr f))))
					       val)))
			  ((member key *app-string-keys* :test #'equal)
			   (normalize-string val))
			  (t val))))
	  (when (and (stringp new)
		     (not (member key *app-text-keys* :test #'equal)))
	    (setq new (normalize-one-line new)))
	  (push (cons key new) result))))
    (setq result (nreverse result))
    (when (and (app-name result)
	       (string/= (app-name result) ""))
      (unless (app-version result)
	(setq result (append (remove "version" result :key #'car :test #'equal)
			     (list (cons "version" "")))))
      (unless (app-time result)
	(setq result (append result (list (cons "time" 0)))))
      result)))

(defun normalize-site (data)
  "読み込んだサイトのデータ DATA の、形式が正しくない項目を除く。サイトのデータで
なければ nil。"
  (when (and (listp data)
	     (find-if #'(lambda (x) (and (consp x) (equal (car x) "packages"))) data))
    (let (result)
      (dolist (x data (nreverse result))
	(when (and (consp x) (stringp (car x)))
	  (let ((key (car x))
		(val (cdr x)))
	    (cond ((equal key "packages")
		   (setq val (and (listp val)
				  (delete nil (mapcar #'(lambda (app)
							  (ignore-errors (normalize-app app)))
						      val)))))
		  ((member key *site-string-keys* :test #'equal)
		   (setq val (normalize-string val))))
	    (when (and (stringp val) (not (equal key "description")))
	      (setq val (normalize-one-line val)))
	    (push (cons key val) result)))))))

;;; ハッシュ

(defun md5sum (file)
  (with-open-file (is file :direction :input :encoding :binary)
    (si:md5 is)))

(defun sha256sum (file)
  (with-open-file (is file :direction :input :encoding :binary)
    (si:sha-256 is)))

;;; URL

(defun url-http-p (url)
  (string-matchp "^https?://" url))

(defun url-https-p (url)
  (string-matchp "^https://" url))

(defun url-local-p (url)
  (or (string-match "^[a-zA-Z]:/" url)
      (string-match "^//" url)))

(defun url-to-filename (url)
  (cond ((url-http-p url)
	 (si:www-url-encode url))
	((url-local-p url)
	 url)
	(t
	 (ni-error "URL解析不能: ~A" url))))

(defun github-archive-url (repo &optional ref)
  "GitHub のリポジトリ REPO (owner/repo) の REF (タグ、ブランチ、コミット。省略すれば
既定のブランチ) の zip の URL を返す。指定が正しくなければ nil。"
  (let ((ref (if (or (null ref) (equal ref "")) "HEAD" ref)))
    (and (string-match "^[-_.A-Za-z0-9]+/[-_.A-Za-z0-9]+$" repo)
	 (string-match "^[-_.+/A-Za-z0-9]+$" ref)
	 (not (string-match "\\.\\." (concat repo "/" ref)))
	 (format nil "https://github.com/~A/archive/~A.zip" repo ref))))

;;; 表示

(defun string-length (str)
  (1- (si:chunk-size (si:make-string-chunk str))))

(defun reverse-line ()
  (clear-reverse-region)
  (reverse-region (progn (goto-eol) (point))
		  (progn (goto-bol) (point))))

(defun string-join (list &optional (expr " "))
  (let (str)
    (dolist (x list str)
      (setq str (if str (concat str expr x) x)))))

(defun open-in-browser (url)
  ;; 一覧に書かれた URL なので、プログラムなどを起動させない
  (unless (url-http-p url)
    (ni-error "ブラウザで開けない URL です: ~A" url))
  (shell-execute url t))
