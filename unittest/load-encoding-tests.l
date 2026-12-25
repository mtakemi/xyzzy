;;; -*- Mode: Lisp; Package: user; Encoding: utf-8 -*-
;;; load-encoding-tests.l
;;;
;;; load / compile-file は、1 行目に "-*- ... Encoding: utf-8 -*-" があるか、
;;; UTF-8 の BOM で始まるソースを UTF-8 で読む。指定がなければ、全体が UTF-8 として
;;; 正しく、かなや漢字を含むときだけ UTF-8 で読む。それ以外は従来どおり
;;; Shift_JIS で読む (src/lread.cc の open_lisp_source)。

(defvar *load-encoding-tests-value* nil)
(defvar *load-encoding-tests-path* nil)

(defun load-encoding-tests--write (text encoding &optional (eol *eol-lf*))
  "TEXT を ENCODING と改行コード EOL で一時ファイルに書き、そのファイル名を返す。"
  (let ((file (make-temp-file-name "xyz" "l")))
    (with-temp-buffer
      (insert text)
      (write-region (point-min) (point-max) file nil encoding eol))
    file))

(defun load-encoding-tests--load (text encoding &optional (eol *eol-lf*))
  "TEXT を ENCODING と EOL で書いたファイルを load し、*load-encoding-tests-value* を返す。"
  (let ((file (load-encoding-tests--write text encoding eol)))
    (unwind-protect
        (progn
          (setq *load-encoding-tests-value* nil)
          (load file :verbose nil)
          *load-encoding-tests-value*)
      (delete-file file))))

(deftest load-utf8-source-with-encoding-in-mode-line ()
  (load-encoding-tests--load
   ";;; -*- Mode: Lisp; Encoding: utf-8 -*-
(setq *load-encoding-tests-value* \"日本語～－表ソ\")
" *encoding-utf8n*)
  => "日本語～－表ソ")

(deftest load-utf8-source-encoding-name-variants ()
  (mapcar #'(lambda (header)
              (load-encoding-tests--load
               (concat header "\n(setq *load-encoding-tests-value* \"漢字\")\n")
               *encoding-utf8n*))
          '(";;; -*- encoding: UTF-8 -*-"
            ";;; -*- coding: utf-8 -*-"
            ";; -*- mode:lisp; package:user; encoding:utf8 -*-"
            ";;; -*- Encoding: utf-8n; Mode: Lisp -*-"))
  => ("漢字" "漢字" "漢字" "漢字"))

(deftest load-utf8-source-with-bom ()
  (load-encoding-tests--load
   "(setq *load-encoding-tests-value* \"ＢＯＭ付き\")\n" *encoding-utf8*)
  => "ＢＯＭ付き")

(deftest load-utf8-source-reads-same-characters-as-sjis ()
  "CP932 にある文字は、Shift_JIS のソースと同じ文字として読む
(Latin-1・ギリシャ文字・キリル文字と JIS X 0208 の両方にある文字)"
  (let ((body "(setq *load-encoding-tests-value* \"´¨°±×÷§¶αΩЖж、。ｱﾞ\")
"))
    (equal (load-encoding-tests--load (concat ";;; -*- Encoding: utf-8 -*-
" body)
                                      *encoding-utf8n*)
           (load-encoding-tests--load body *encoding-sjis*)))
  => t)

(deftest load-sjis-source-as-before ()
  "Encoding の指定がないソースは、従来どおり Shift_JIS で読む"
  (load-encoding-tests--load
   ";;; -*- Mode: Lisp -*-
(setq *load-encoding-tests-value* \"日本語～－表ソ\")
" *encoding-sjis*)
  => "日本語～－表ソ")

(deftest load-sjis-source-ignores-encoding-not-on-first-line ()
  "Encoding の指定は 1 行目だけを見る"
  (load-encoding-tests--load
   ";;; -*- Mode: Lisp -*-
;;; -*- Encoding: utf-8 -*-
(setq *load-encoding-tests-value* \"漢字\")
" *encoding-sjis*)
  => "漢字")

(deftest load-utf8-source-crlf ()
  "CRLF は、Shift_JIS のソースと同じく LF として読む"
  (load-encoding-tests--load
   ";;; -*- Encoding: utf-8 -*-
(setq *load-encoding-tests-value* \"一行目
二行目\")
" *encoding-utf8n* *eol-crlf*)
  => "一行目
二行目")

(deftest load-utf8-source-binds-load-pathname ()
  (let ((file (load-encoding-tests--write
               ";;; -*- Encoding: utf-8 -*-
(setq *load-encoding-tests-path* *load-pathname*)
" *encoding-utf8n*)))
    (unwind-protect
        (progn
          (setq *load-encoding-tests-path* nil)
          (load file :verbose nil)
          (and (stringp *load-encoding-tests-path*)
               (string-equal (file-namestring *load-encoding-tests-path*)
                             (file-namestring file))))
      (delete-file file)))
  => t)

(deftest compile-utf8-source ()
  "UTF-8 のソースをバイトコンパイルした .lc は、Encoding の指定なしで読める"
  (let* ((file (load-encoding-tests--write
                ";;; -*- Mode: Lisp; Encoding: utf-8 -*-
(defun load-encoding-tests--compiled () \"日本語～－表ソ\")
(setq *load-encoding-tests-value* (load-encoding-tests--compiled))
" *encoding-utf8n*))
         (lc (compile-file-pathname file)))
    (unwind-protect
        (progn
          (compile-file file)
          (setq *load-encoding-tests-value* nil)
          (load lc :verbose nil)
          *load-encoding-tests-value*)
      (delete-file file)
      (when (file-exist-p lc)
        (delete-file lc))))
  => "日本語～－表ソ")

(deftest open-lisp-source-missing-file ()
  (si:*open-lisp-source "load-encoding-tests--no-such-file.l")
  !! file-not-found)

(defun load-encoding-tests--load-bytes (bytes &optional (suffix "l"))
  "(setq *load-encoding-tests-value* \"BYTES\") を load して、文字コードのリストを返す。"
  (let ((file (make-temp-file-name "xyz" suffix)))
    (unwind-protect
	(progn
	  (with-open-file (o file :direction :output :encoding :binary)
	    (princ "(setq *load-encoding-tests-value* \"" o)
	    (dolist (x bytes) (write-char (code-char x) o))
	    (princ "\")\r\n" o))
	  (setq *load-encoding-tests-value* nil)
	  (load file :verbose nil)
	  *load-encoding-tests-value*)
      (delete-file file))))

(deftest load-utf8-source-without-declaration ()
  "指定がなくても、全体が UTF-8 なら UTF-8 で読む"
  (values
   (load-encoding-tests--load "(setq *load-encoding-tests-value* \"日本語～－表ソ\")\n" *encoding-utf8n*)
   (load-encoding-tests--load ";;; -*- Mode: Lisp -*-
(setq *load-encoding-tests-value* \"漢字\")\n" *encoding-utf8n* *eol-crlf*))
  => "日本語～－表ソ"
  => "漢字")

(deftest load-source-declared-as-sjis ()
  "Shift_JIS と指定してあれば、UTF-8 として正しくても Shift_JIS で読む"
  (string= (load-encoding-tests--load ";;; -*- Encoding: shift_jis -*-
(setq *load-encoding-tests-value* \"ああ\")\n" *encoding-utf8n*)
	   "ああ")
  => nil)

(deftest load-ambiguous-source-as-sjis ()
  "UTF-8 と確かでないものは、Shift_JIS で読む"
  (values
   ;; 半角カナ 2 文字 (UTF-8 の 2 バイトの文字としても正しい)
   (load-encoding-tests--load-bytes '(#xc3 #xbd #xc4 #xb0))
   ;; UTF-8 のかなのあとに、UTF-8 として正しくないバイトがある
   (string= (load-encoding-tests--load-bytes '(#xe3 #x81 #x82 #x82 #xa0)) "あ")
   ;; .lc は、いつも Shift_JIS
   (string= (load-encoding-tests--load-bytes '(#xe3 #x81 #x82 #xe3 #x81 #x82) "lc") "ああ")
   (string= (load-encoding-tests--load-bytes '(#xe3 #x81 #x82 #xe3 #x81 #x82)) "ああ"))
  => "ﾃｽﾄｰ"
  => nil
  => nil
  => t)

(deftest compile-utf8-source-without-declaration ()
  (let* ((file (load-encoding-tests--write
		"(setq *load-encoding-tests-value* \"日本語\")\n" *encoding-utf8n*))
	 (lc (compile-file-pathname file)))
    (unwind-protect
	(progn
	  (compile-file file)
	  (setq *load-encoding-tests-value* nil)
	  (load lc :verbose nil)
	  *load-encoding-tests-value*)
      (delete-file file)
      (when (file-exist-p lc)
	(delete-file lc))))
  => "日本語")
