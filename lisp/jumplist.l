;;; -*- Mode: Lisp; Package: EDITOR; Encoding: utf-8 -*-
;;;
;;; This file is part of xyzzy.
;;;
;;; ジャンプリスト (タスクバーのアイコンを右クリックしたときの一覧) に、最近使った
;;; ファイルを表示する。
;;;
;;; 項目を選ぶと xyzzycli.exe が起動し、実行中の xyzzy があればそこで、なければ
;;; xyzzy を起動して、ファイルを開く。

(provide "jumplist")

(in-package "editor")

(export '(*jump-list-file-count* update-jump-list))

(defvar *jump-list-file-count* 10
  "ジャンプリストに表示するファイルの数。nil か 0 なら表示しない。
Windows の設定などで、実際に表示される数はこれより少ないことがある。")

(defvar *jump-list-delay* 2
  "ファイルを開いてからジャンプリストを更新するまでの秒数。続けて開いたときは 1 回にまとめる。")

(define-history-variable *jump-list-removed-files* nil
  "利用者がジャンプリストから削除したファイル。もう一度開くまで表示しない。")

(defvar *jump-list-pending* nil)
(defvar *jump-list-started* nil)

(defun jump-list-file-p (file)
  "ジャンプリストに表示できるファイルの名前なら t を返す。ネットワークのファイルで
待たされないように、ファイルがあるかは調べない。"
  (and (stringp file)
       (not (remote-file-name-p file))
       (not (wild-pathname-p file))
       (not (string-match "[/\\]$" file))
       (string-match "^\\([a-zA-Z]:\\|[/\\][/\\]\\)" file)
       (not (find #\" file))
       (not (member file *jump-list-removed-files* :test #'jump-list-same-file-p))
       t))

(defun jump-list-same-file-p (a b)
  "ファイルを調べずに、名前だけで同じパスかを比べる。"
  (string-equal (map-backslash-to-slash a) (map-backslash-to-slash b)))

(defun jump-list-items (files count)
  "FILES の先頭から COUNT 個までの、(表示する名前 . パス) のリストを返す。同じ名前の
ファイルが 2 つ以上あれば、フォルダも表示する。"
  (let ((list nil))
    (dolist (file files)
      (when (>= (length list) count)
	(return))
      (when (and (jump-list-file-p file)
		 (not (member file list :test #'jump-list-same-file-p)))
	(push (map-backslash-to-slash file) list)))
    (setq list (nreverse list))
    (mapcar #'(lambda (file)
		(let ((name (file-namestring file)))
		  (cons (if (> (count name list
				      :test #'string-equal :key #'file-namestring)
			       1)
			    (format nil "~A (~A)" name
				    (map-slash-to-backslash
				     (remove-trail-slash (directory-namestring file))))
			  name)
			file)))
	    list)))

(defun update-jump-list ()
  "ジャンプリストを、最近使ったファイルの履歴に合わせて更新する。"
  (interactive)
  (setq *jump-list-pending* nil)
  (let ((count (if (integerp *jump-list-file-count*) *jump-list-file-count* 0)))
    (multiple-value-bind (shown removed)
	(si:*set-jump-list (merge-pathnames "xyzzycli.exe" (si:system-root))
			   "最近使ったファイル"
			   (jump-list-items *minibuffer-file-name-history* count))
      (dolist (file removed)
	(pushnew file *jump-list-removed-files* :test #'jump-list-same-file-p))
      shown)))

(defun jump-list-disabled-p ()
  "環境変数 XYZZY_NO_JUMP_LIST が設定されていれば t を返す。ジャンプリストは、フォルダの違う
xyzzy でも共通なので、テストなどで一時的に起動した xyzzy が、いつもの一覧を消さないようにする。"
  (let ((value (si:getenv "XYZZY_NO_JUMP_LIST")))
    (and value (string/= value "") t)))

(defun jump-list-timer ()
  "履歴が変わっていれば、ジャンプリストを更新する。ファイルを開いたあとと、終了するときに呼ぶ。"
  (when (and *jump-list-pending*
	     (not (jump-list-disabled-p)))
    (ignore-errors (update-jump-list))))

(defun jump-list-history-changed ()
  "ファイル名の履歴が変わったときに呼ぶ。履歴を読み込んでいないとき (-q で起動したときや
テスト) は、いつものジャンプリストを消さないように、何もしない。"
  (when *history-file-loaded*
    (let ((file (car *minibuffer-file-name-history*)))
      ;; 最初に呼ばれるのは起動したときなので、ファイルを開いたわけではない
      (when (and (stringp file) *jump-list-started*)
	(setq *jump-list-removed-files*
	      (delete file *jump-list-removed-files* :test #'jump-list-same-file-p))))
    (setq *jump-list-started* t)
    (unless *jump-list-pending*
      (setq *jump-list-pending* t)
      (start-timer *jump-list-delay* 'jump-list-timer t))))

(add-hook '*save-history-hook* 'jump-list-timer)
