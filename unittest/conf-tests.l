;;; -*- Mode: Lisp; Package: user; Encoding: utf-8 -*-
;;; conf-tests.l
;;;
;;; 設定ファイル (xyzzy.ini) の保存 (src/conf.cc)。値が変わった項目だけを書く。
;;; 設定がないときのフォント (src/font.cc) も確かめる。

(defmacro with-conf-tests-directory ((dir ini) &body body)
  "DIR を設定のフォルダにして、別の xyzzy を起動して終了する関数 (run) を使える
ようにして BODY を実行する。INI はその xyzzy.ini。"
  `(let* ((,dir (append-trail-slash (make-temp-file-name "cnf" nil nil t)))
	  (,ini (concat ,dir "xyzzy.ini")))
     (unwind-protect
	 (flet ((run ()
		  (call-process (format nil "\"~A\" -config \"~A\" -q -e \"(kill-xyzzy 0)\""
					(merge-pathnames "xyzzy.exe" (si:system-root))
					(remove-trail-slash ,dir))
				:show :minimize :wait t)))
	   ,@body)
       (dolist (f (directory ,dir :absolute t :recursive t :file-only t))
	 (delete-file f :if-access-denied :force))
       (delete-directory ,dir))))

(defun conf-tests--lines (file)
  (with-open-file (s file)
    (let ((lines nil) line)
      (while (setq line (read-line s nil))
	(push line lines))
      (nreverse lines))))

(deftest conf-unchanged-values-are-not-written ()
  "2 回目からの起動では、値が変わらないので xyzzy.ini を書き直さない"
  (with-conf-tests-directory (dir ini)
    (let ((old (encode-universal-time 0 0 0 1 1 2020)))
      (run)
      (run)
      (let ((lines (conf-tests--lines ini)))
	(set-file-write-time ini old)
	(run)
	(list (> (length lines) 40)
	      (= (file-write-time ini) old)
	      (equal (conf-tests--lines ini) lines)))))
  => (t t t))

(deftest conf-changed-values-are-written ()
  "ない項目は書き足し、読み込めない値は書き直す"
  (with-conf-tests-directory (dir ini)
    (run)
    (run)
    (let* ((lines (conf-tests--lines ini))
	   (spacing (find-if #'(lambda (x) (string-match "^lineSpacing=" x)) lines)))
      (with-open-file (s ini :direction :output :if-exists :supersede)
	(dolist (x lines)
	  (cond ((equal x spacing))
		((string-match "^sizePixel=" x)
		 (format s "sizePixel=broken~%"))
		(t (format s "~A~%" x)))))
      (run)
      (let ((new (conf-tests--lines ini)))
	(list (and spacing t)
	      (and (member spacing new :test #'string=) t)
	      (member "sizePixel=broken" new :test #'string=)
	      (= (length new) (length lines))))))
  => (t t nil t))

(defun conf-tests--fonts (ini)
  "INI の英数字と日本語のフォントの行を返す。"
  (remove-if-not #'(lambda (x) (string-match "^\\(Ascii\\|Japanese\\)=" x))
		 (conf-tests--lines ini)))

(deftest conf-default-font ()
  "設定がなければ、フォントは ＭＳ ゴシック (日本語の文字セット) にする"
  (with-conf-tests-directory (dir ini)
    (run)
    ;; 印刷のフォント (大きさが 100) は書かれないことがある
    (remove-if #'(lambda (x) (string-match "=100," x)) (conf-tests--fonts ini)))
  => ("Ascii=18,\"ＭＳ ゴシック\",128" "Japanese=18,\"ＭＳ ゴシック\",128"))

(deftest conf-font-is-kept ()
  "設定があれば、初期設定だった FixedSys もそのまま使う"
  (with-conf-tests-directory (dir ini)
    (let ((lines '("Ascii=16,\"FixedSys\",128" "Japanese=16,\"FixedSys\",128")))
      (with-open-file (s ini :direction :output)
	(format s "[Font]~%~{~A~%~}" lines))
      (run)
      (equal (remove-if #'(lambda (x) (string-match "=100," x)) (conf-tests--fonts ini))
	     lines)))
  => t)
