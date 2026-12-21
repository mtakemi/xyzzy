;;; -*- Mode: Lisp; Package: user; Encoding: utf-8 -*-
;;; load-encoding-tests.l
;;;
;;; load / compile-file は、1 行目に "-*- ... Encoding: utf-8 -*-" があるか、
;;; UTF-8 の BOM で始まるソースを UTF-8 で読む。それ以外は従来どおり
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
