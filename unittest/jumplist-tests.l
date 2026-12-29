;;; -*- Mode: Lisp; Package: user; Encoding: utf-8 -*-
;;;
;;; This file is part of xyzzy.
;;;
;;; ジャンプリスト (lisp/jumplist.l) のテスト
;;;
;;; いつものジャンプリストを変えないように、実際に作るテストでは別の AppUserModelID を使う。

(defvar *jumplist-tests-app-id* "xyzzy.unittest.jumplist")

(defmacro with-jumplist-tests ((history &key removed (count 10)) &body body)
  "履歴を HISTORY にして BODY を実行する。タイマーとジャンプリストの作成は記録するだけにする。"
  `(let ((ed:*minibuffer-file-name-history* ,history)
	 (ed::*jump-list-removed-files* ,removed)
	 (ed:*jump-list-file-count* ,count)
	 (ed::*jump-list-pending* nil)
	 (ed::*jump-list-started* t)
	 (ed::*history-file-loaded* t))
     (declare (special ed:*minibuffer-file-name-history* ed::*jump-list-removed-files*
		       ed:*jump-list-file-count* ed::*jump-list-pending*
		       ed::*jump-list-started* ed::*history-file-loaded*))
     ,@body))

(deftest jump-list-items-order ()
  (with-jumplist-tests (nil)
    (ed::jump-list-items '("C:/a/x.txt" "C:\\b\\y.txt" "//server/share/z.txt") 10))
  => (("x.txt" . "C:/a/x.txt") ("y.txt" . "C:/b/y.txt") ("z.txt" . "//server/share/z.txt")))

(deftest jump-list-items-count ()
  (with-jumplist-tests (nil)
    (list (length (ed::jump-list-items '("C:/1" "C:/2" "C:/3") 2))
	  (ed::jump-list-items '("C:/1") 0)))
  => (2 nil))

;; 同じ名前のファイルは、フォルダも表示する
(deftest jump-list-items-same-name ()
  (with-jumplist-tests (nil)
    (mapcar #'car (ed::jump-list-items '("C:/a/x.txt" "C:/b/X.txt" "C:/b/y.txt") 10)))
  => ("x.txt (C:\\a)" "X.txt (C:\\b)" "y.txt"))

(deftest jump-list-items-duplicate ()
  (with-jumplist-tests (nil)
    (mapcar #'cdr (ed::jump-list-items '("C:/a/x.txt" "c:\\A\\X.TXT") 10)))
  => ("C:/a/x.txt"))

;; フォルダ、ワイルドカード、相対パス、文字列でないものは表示しない
(deftest jump-list-items-excluded ()
  (with-jumplist-tests (nil)
    (ed::jump-list-items '("C:/a/" "C:/*.txt" "x.txt" "" nil 1) 10))
  => nil)

(deftest jump-list-items-remote ()
  (with-jumplist-tests (nil)
    (with-fake-functions
	((ed::remote-file-name-p (name) (and (string-match "^/ssh:" name) t)))
      (mapcar #'cdr (ed::jump-list-items '("/ssh:host:/etc/hosts" "C:/a.txt") 10))))
  => ("C:/a.txt"))

(deftest jump-list-items-removed ()
  (with-jumplist-tests (nil :removed '("C:/a.txt"))
    (mapcar #'cdr (ed::jump-list-items '("c:/A.txt" "C:/b.txt") 10)))
  => ("C:/b.txt"))

(defvar *jumplist-tests-timers* 0)

;; 続けて開いても、更新は 1 回にまとめる
(deftest jump-list-history-changed-once ()
  (with-jumplist-tests ('("C:/a.txt"))
    (setq *jumplist-tests-timers* 0)
    (with-fake-functions
	((start-timer (interval fn &optional one-shot) (incf *jumplist-tests-timers*)))
      (ed::jump-list-history-changed)
      (ed::jump-list-history-changed)
      *jumplist-tests-timers*))
  => 1)

;; 履歴を読み込んでいなければ (-q)、いつもの一覧を変えない
(deftest jump-list-history-changed-not-loaded ()
  (with-jumplist-tests ('("C:/a.txt"))
    (setq ed::*history-file-loaded* nil)
    (setq *jumplist-tests-timers* 0)
    (with-fake-functions
	((start-timer (interval fn &optional one-shot) (incf *jumplist-tests-timers*)))
      (ed::jump-list-history-changed)
      (list *jumplist-tests-timers* ed::*jump-list-pending*)))
  => (0 nil))

;; 一覧から削除したファイルは、もう一度開くと表示する。起動しただけでは表示しない
(deftest jump-list-history-changed-reopen ()
  (with-jumplist-tests ('("C:/A.txt") :removed (list "C:/a.txt" "C:/b.txt"))
    (with-fake-functions
	((start-timer (interval fn &optional one-shot) t))
      (setq ed::*jump-list-started* nil)
      (ed::jump-list-history-changed)
      (let ((started (length ed::*jump-list-removed-files*)))
	(ed::jump-list-history-changed)
	(list started ed::*jump-list-removed-files*))))
  => (2 ("C:/b.txt")))

;; 実際に作って消す
(deftest set-jump-list-real ()
  (unwind-protect
      (progn
	(si:*set-jump-list (merge-pathnames "xyzzycli.exe" (si:system-root)) "テスト"
			   '(("あ.txt" . "C:/テスト/あ.txt") ("b.txt" . "C:/b.txt"))
			   *jumplist-tests-app-id*)
	t)
    (si:*set-jump-list "xyzzycli.exe" "テスト" nil *jumplist-tests-app-id*))
  => t)

(deftest set-jump-list-type-error ()
  (si:*set-jump-list "xyzzycli.exe" "テスト" '("C:/b.txt") *jumplist-tests-app-id*)
  !! type-error)

;; テストなどで起動した xyzzy は、いつもの一覧を変えない
(deftest jump-list-disabled-by-environment ()
  (let ((old (si:getenv "XYZZY_NO_JUMP_LIST"))
	(called 0))
    (unwind-protect
	(with-jumplist-tests ('("C:/a.txt"))
	  (with-fake-functions
	      ((ed:update-jump-list () (incf called)))
	    (mapcar #'(lambda (value)
			(si:putenv "XYZZY_NO_JUMP_LIST" value)
			(setq called 0)
			(setq ed::*jump-list-pending* t)
			(ed::jump-list-timer)
			called)
		    '("1" nil))))
      (si:putenv "XYZZY_NO_JUMP_LIST" old)))
  => (0 1))

;; このテストを動かしている xyzzy と、そこから起動した xyzzy も同じ
(deftest jump-list-disabled-in-tests ()
  (list (ed::jump-list-disabled-p)
	(eval-in-another-xyzzy '(ed::jump-list-disabled-p) :options "-q"))
  => (t t))
