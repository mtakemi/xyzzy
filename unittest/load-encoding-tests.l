;;; -*- Mode: Lisp; Package: user; Encoding: utf-8 -*-
;;; load-encoding-tests.l
;;;
;;; load / compile-file は、1 行目に "-*- ... Encoding: utf-8 -*-" があるか、
;;; UTF-8 の BOM で始まるソースを UTF-8 で読む。指定がなければ、全体が UTF-8 として
;;; 正しく、かなや漢字を含むときだけ UTF-8 で読む。それ以外は従来どおり
;;; Shift_JIS で読む (src/lread.cc の open_lisp_source)。

(require "compile")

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

(defvar *load-encoding-tests-compiled-source*
  "(defun load-encoding-tests--compiled-2 (x) (if x \"日本語～－表ソ\" (list x 1 2)))
(setq *load-encoding-tests-value* (load-encoding-tests--compiled-2 t))\n")

(defun load-encoding-tests--file-bytes (file)
  "FILE の内容を、1 文字が 1 バイトの文字列で返す。"
  (with-open-file (is file :direction :input :encoding :binary)
    (with-output-to-string (os)
      (let (c)
	(while (setq c (read-char is nil nil))
	  (write-char c os))))))

(defun load-encoding-tests--compile-and-load (compile-fn text encoding &optional label)
  "TEXT を ENCODING で書いたソースを COMPILE-FN でコンパイルし、.lc だけを load する。
.lc の 1 行目に Encoding があるかと、*load-encoding-tests-value* を返す。LABEL があれば、
load する前に .lc の先頭に加える。"
  (let* ((file (load-encoding-tests--write text encoding))
	 (lc (compile-file-pathname file)))
    (unwind-protect
	(progn
	  (funcall compile-fn file)
	  (let* ((bytes (load-encoding-tests--file-bytes lc))
		 (labeled (string-match "\\`[^\n]*coding:" bytes)))
	    (when label
	      (with-open-file (os lc :direction :output :if-exists :supersede :encoding :binary)
		(princ label os)
		(princ bytes os)))
	    (setq *load-encoding-tests-value* nil)
	    (load lc :verbose nil)
	    (list (and labeled t) *load-encoding-tests-value*)))
      (delete-file file)
      (when (file-exist-p lc)
	(delete-file lc)))))

(deftest mc-compile-file-does-not-write-encoding ()
  "mc-compile-file は、ソースの文字コードに関係なく Shift_JIS で .lc を書き出す。
ソースの文字コードを .lc に書くと、.lc の文字コードと紛らわしいので書かない"
  (let ((declared (concat ";;; -*- Mode: Lisp; Encoding: utf-8 -*-\n"
			  *load-encoding-tests-compiled-source*))
	(sjis (concat ";;; -*- Mode: Lisp; Encoding: shift_jis -*-\n"
		      *load-encoding-tests-compiled-source*)))
    (values
     (load-encoding-tests--compile-and-load #'mc-compile-file declared *encoding-utf8*)
     (load-encoding-tests--compile-and-load #'mc-compile-file declared *encoding-utf8n*)
     (load-encoding-tests--compile-and-load #'mc-compile-file sjis *encoding-sjis*)
     ;; 文字コードを引数で指定する
     (load-encoding-tests--compile-and-load
      #'(lambda (file) (mc-byte-compile-file file *encoding-utf8*))
      *load-encoding-tests-compiled-source* *encoding-utf8*)
     (load-encoding-tests--compile-and-load
      #'(lambda (file) (mc-byte-compile-file file *encoding-euc-jp*))
      *load-encoding-tests-compiled-source* *encoding-euc-jp*)))
  => (nil "日本語～－表ソ")
  => (nil "日本語～－表ソ")
  => (nil "日本語～－表ソ")
  => (nil "日本語～－表ソ")
  => (nil "日本語～－表ソ"))

(deftest load-compiled-file-ignores-encoding ()
  "以前の mc-compile-file が 1 行目に書いた Encoding は、元のソースのもの。.lc は
Shift_JIS なので、見ない"
  (mapcar #'(lambda (label)
	      (cadr (load-encoding-tests--compile-and-load
		     #'compile-file *load-encoding-tests-compiled-source* *encoding-utf8n* label)))
	  '(";;; -*- Mode: Lisp; Encoding: UTF-8; -*-\n"
	    ";;; -*- Mode: Lisp; Encoding: UTF-8; -*-\r\n"
	    ";;; -*- Mode: Lisp; Encoding: Shift_JIS; -*-\n"
	    ";;; -*- Mode: Lisp; Encoding: EUC-JP; -*-\n"))
  => ("日本語～－表ソ" "日本語～－表ソ" "日本語～－表ソ" "日本語～－表ソ"))

(deftest compile-file-1-accepts-encoding ()
  "0.2.2.235 と同じように、文字コードを付けて呼べる。.lc は変わらない"
  (flet ((compile-1 (&rest encoding)
	   (let* ((file (load-encoding-tests--write
			 "(setq *load-encoding-tests-value* \"漢字\")\n" *encoding-sjis*))
		  (lc (compile-file-pathname file)))
	     (unwind-protect
		 (with-open-file (is file)
		   (let ((result (with-output-to-string (*standard-output*)
				   (apply #'compiler::compile-file-1 file is encoding))))
		     (setq *load-encoding-tests-value* nil)
		     (load lc :verbose nil)
		     (list result *load-encoding-tests-value*
			   (with-open-file (s lc) (read-line s)))))
	       (delete-file file)
	       (when (file-exist-p lc)
		 (delete-file lc))))))
    (let ((plain (compile-1)))
      (values (butlast plain)
	      (equal plain (compile-1 "utf-8")))))
  => ("done.\n" "漢字")
  => t)

(deftest compile-file-missing-source ()
  "ソースがなければ、0.2.2.235 と同じ種類のエラーにする"
  (compile-file (merge-pathnames "no-such-file.l" (si:system-root)))
  !! file-error)
