;;; -*- Mode: Lisp; Package: user; Encoding: utf-8 -*-
;;; grepd-tests.l
;;;
;;; lisp/grepd.l (Grep) のテスト。リモートのディレクトリの Grep は remote-tests.l。

(require "grepd")

(defun grepd-tests--wait ()
  "非同期の Grep が終わるまで待つ。10 秒で終わらなければエラーにする。"
  (let ((limit (+ (get-internal-real-time) (* 10 internal-time-units-per-second))))
    (while (save-excursion
	     (set-buffer "*grep*")
	     ed::async-grep-timer-callback)
      (when (> (get-internal-real-time) limit)
	(save-excursion
	  (set-buffer "*grep*")
	  (ed::stop-async-grep))
	(error "Grep が終わりません"))
      (do-events)
      (sleep-for 0.01))))

(defun grepd-tests--grep (async &optional name-only)
  "一時フォルダの a.txt (foo) と b.txt (bar) から bar を探した結果を返す。フォルダの名前は除く。"
  (with-temp-dirs (dir)
    (let ((root (append-trail-slash (truename dir)))	; glob-expand は短い名前を展開できない
	  (ed::*grep-regexp-search* nil)
	  (ed::*grep-case-fold-search* nil)
	  (ed::*grep-word-search* nil)
	  (ed::*grep-subdir* nil)
	  (ed::*grep-name-only* name-only)
	  (ed::*grepd-hook* nil)
	  (ed::*before-grepd-hook* nil))
      (declare (special ed::*grep-regexp-search* ed::*grep-case-fold-search*
			ed::*grep-word-search* ed::*grep-subdir* ed::*grep-name-only*
			ed::*grepd-hook* ed::*before-grepd-hook*))
      (dolist (f '(("a.txt" "foo") ("b.txt" "bar")))
	(with-open-file (s (concat root (first f)) :direction :output)
	  (princ (second f) s)))
      (unwind-protect
	  (save-window-excursion
	    (save-excursion
	      (unwind-protect
		  (progn
		    (ed::scan-files "bar" '("*") root async)
		    (when async
		      (grepd-tests--wait))
		    (set-buffer "*grep*")
		    (substitute-string (buffer-substring (point-min) (point-max))
				       (regexp-quote root) ""))
		(when (find-buffer "*grep*")
		  (delete-buffer "*grep*")))))
	(dolist (f (directory root :absolute t))
	  (delete-file f))))))

(defmacro with-grepd-tests-wrapper ((files) &body body)
  "xdoc2txt のように、scan-files-1 を 0.2.2.235 と同じ 4 引数の関数で包んで BODY を実行する。
FILES には、調べたファイルの名前 (フォルダを除く) が入る。"
  `(let ((original #'ed::scan-files-1)
	 (,files nil))
     (with-fake-functions
	 ((ed::scan-files-1 (file pattern buffer scanner)
	    (push (file-namestring file) ,files)
	    (funcall original file pattern buffer scanner)))
       ,@body)))

(deftest grepd-scan-files ()
  "同期と非同期で、同じ結果になる"
  (values (grepd-tests--grep nil)
	  (grepd-tests--grep t)
	  (grepd-tests--grep nil t)
	  (grepd-tests--grep t t))
  => "b.txt:1:bar\n"
  => "b.txt:1:bar\n"
  => "b.txt\n"
  => "b.txt\n")

(deftest grepd-scan-files-1-wrapped-sync ()
  "拡張が scan-files-1 を 4 引数の関数で包んでいても動く"
  (with-grepd-tests-wrapper (files)
    (let ((result (grepd-tests--grep nil)))
      (values result (sort files #'string<))))
  => "b.txt:1:bar\n"
  => ("a.txt" "b.txt"))

(deftest grepd-scan-files-1-wrapped-async ()
  (with-grepd-tests-wrapper (files)
    (let ((result (grepd-tests--grep t)))
      (values result (sort files #'string<))))
  => "b.txt:1:bar\n"
  => ("a.txt" "b.txt"))

(defun grepd-tests--wrapped-scan (async)
  "scan-files-sync と scan-files-async を、0.2.2.235 と同じ 6 引数の関数で包んで Grep する。
結果と、包んだ関数が呼ばれた順を返す。"
  (let ((sync-definition #'ed::scan-files-sync)
	(async-definition #'ed::scan-files-async)
	(calls nil))
    (with-fake-functions
	((ed::scan-files-sync (pattern buffer temp scanner file dir)
	   (push :sync calls)
	   (funcall sync-definition pattern buffer temp scanner file dir))
	 (ed::scan-files-async (pattern buffer temp scanner file dir)
	   (push :async calls)
	   (funcall async-definition pattern buffer temp scanner file dir)))
      (let ((result (grepd-tests--grep async)))
	(list result calls)))))

(deftest grepd-scan-files-sync-async-wrapped ()
  "拡張が scan-files-sync / scan-files-async を 6 引数の関数で包んでいても動く"
  (values (grepd-tests--wrapped-scan nil)
	  (grepd-tests--wrapped-scan t))
  => ("b.txt:1:bar\n" (:sync))
  => ("b.txt:1:bar\n" (:async)))
