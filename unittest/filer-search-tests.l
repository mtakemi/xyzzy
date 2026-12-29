;;; -*- Mode: Lisp; Package: user; Encoding: utf-8 -*-
;;;
;;; This file is part of xyzzy.
;;;
;;; ファイラーの検索 (filer-search) のテスト

(defun filer-search-tests--search (pattern)
  "一時フォルダ (tramp-grep.l だけがある) で PATTERN を検索する。見つからなければそのエラーの
文字列、見つかれば :found を返す。"
  (let ((dir (append-trail-slash (make-temp-file-name nil nil nil t)))
	(count 0)
	(ed::*filer-search-directory-history* nil)
	(ed::*filer-search-pattern-history* nil))
    (declare (special ed::*filer-search-directory-history*
		      ed::*filer-search-pattern-history*))
    (unwind-protect
	(with-fake-functions
	    ((ed::filer-get-directory (&optional s) dir)
	     (ed::dialog-box (template &rest args)
	      ;; 1 回目は検索の入力、2 回目は検索結果
	      (if (= (incf count) 1)
		  (values 'ed::IDOK (list (cons 'ed::name pattern) (cons 'ed::dir dir)))
		(values nil nil))))
	  (with-open-file (s (concat dir "tramp-grep.l") :direction :output))
	  (handler-case
	      (progn
		(ed::filer-search)
		:found)
	    (error (c)
	      (si:*condition-string c))))
      (delete-file (concat dir "tramp-grep.l"))
      (delete-directory dir))))

(deftest filer-search-found ()
  (filer-search-tests--search "*grep*")
  => :found)

;; 0.2.2.235 から、見つからないと「不正なデータ型です」になっていた
(deftest filer-search-not-found ()
  (filer-search-tests--search "*#*")
  => "*#*:\n見つかりません")

(deftest filer-search-not-found-patterns ()
  (filer-search-tests--search "*.c;*~a*")
  => "*.c;*~a*:\n見つかりません")
