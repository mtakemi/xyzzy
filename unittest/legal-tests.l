;;; -*- Mode: Lisp; Package: user; Encoding: utf-8 -*-
;;; legal-tests.l
;;;
;;; ほかから持ってきたファイルの出所が LEGAL.md に書かれていることを確かめる。

(defvar *legal-tests-root*
  (merge-pathnames "../" (directory-namestring *load-pathname*)))

(defun legal-tests--names ()
  "LEGAL.md で ` に囲まれている名前のリストを返す。文字コードの判定に左右されないように、
バイトのまま読む (調べる名前は ASCII だけ)。"
  (let ((names nil))
    (with-open-file (s (merge-pathnames "LEGAL.md" *legal-tests-root*)
		       :encoding :binary)
      (let (line)
	(while (setq line (read-line s nil))
	  (let ((start 0))
	    (while (string-match "`\\([^`]+\\)`" line start)
	      (push (match-string 1) names)
	      (setq start (match-end 0)))))))
    names))

(deftest legal-unicode-tables-are-listed ()
  "src/unicode/ の対応表は、すべて LEGAL.md に載っている (載っていないものの一覧)"
  (let ((names (legal-tests--names)))
    (remove-if #'(lambda (file)
		   (member file names
			   :test #'(lambda (file name) (pathname-match-p file name))))
	       (directory (merge-pathnames "src/unicode/" *legal-tests-root*) :file-only t)))
  => nil)
