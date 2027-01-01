;;; -*- Mode: Lisp; Package: EDITOR; Encoding: utf-8 -*-
;;;
;;; This file is part of xyzzy.
;;;
;;; secret.l --- パスワードなどの入力と、期限つきの記憶
;;;
;;; - read-secret-string は、入力した文字を見せず、キーボードマクロにも最近のキーにも
;;;   残さずに、文字列を読む。覚えはしない。
;;; - secret-get などは、*secret-cache-expiry* 秒だけ、メモリに覚える。ファイルには保存
;;;   しない。何をいつ覚えるか (認証に成功してから覚える、1 回限りのものは覚えない、相手が
;;;   文面を偽れる質問の答えは覚えない、など) は、使う側が決める。
;;; - 区分 (GROUP) は、キーが重ならないようにするためのもので、保護ではない。xyzzy の中で
;;;   動く Lisp からは、どれも読める。

(provide "secret")

(in-package "editor")

(export '(read-secret-string secret-get secret-put secret-forget secret-keys
	  clear-secrets *secret-cache* *secret-cache-expiry* *clear-secrets-hook*))

(defvar *secret-cache* t
  "nil なら、入力したパスワードなどを覚えない。")

(defvar *secret-cache-expiry* 7200
  "入力したパスワードなどを覚えておく秒数 (既定は 2 時間)。nil なら、xyzzy を終了する
まで覚えておく。")

(defvar *clear-secrets-hook* nil
  "clear-secrets で、すべて忘れたあとに呼ぶフック。")

;;; 入力

(defun read-secret-string-dialog (prompt show caption)
  "ファイラーが開いているときは、キーボードから読めないのでダイアログで入力する。"
  (multiple-value-bind (result data)
      (dialog-box `(dialog 0 0 235 57
		    (:caption ,caption)
		    (:font 9 "MS UI Gothic")
		    (:control
		     (:static nil ,prompt #x50020000 7 7 165 24)
		     ;; ES_PASSWORD は #x20
		     (:edit text nil ,(if show #x50810080 #x508100a0) 7 34 165 14)
		     (:button IDOK "OK" #x50010001 178 7 50 14)
		     (:button IDCANCEL "キャンセル" #x50010000 178 24 50 14)))
		  nil nil)
    (unless result
      (quit))
    (or (cdr (assoc 'text data)) "")))

(defun read-secret-string-clipboard ()
  "クリップボードの文字列を、末尾の改行を除いて返す。加えるものがなければ nil。1 行の文字
列として入力できないものなら、nil と、その理由を返す (理由に中身は含めない)。"
  (let ((text (string-right-trim '(#\RET #\LFD) (or (get-clipboard-data) ""))))
    (cond ((zerop (length text))
	   nil)
	  ((or (find #\LFD text) (find #\RET text))
	   (values nil "途中に改行があるので貼り付けません"))
	  ((notevery #'graphic-char-p text)
	   (values nil "使えない文字があるので貼り付けません"))
	  (t
	   text))))

(defun read-secret-string (prompt &key show (caption "xyzzy"))
  "PROMPT を表示して文字列を読む。入力した文字は * で表示し、キーボードマクロにも最近の
キーにも残さない。SHOW が non-nil なら、普通に表示して、残す (ユーザー名など)。
C-y、C-v、S-Insert で、クリップボードの文字列を末尾に貼り付ける。末尾の改行は除く。途中に
改行や使えない文字があれば、何も加えずに理由を表示する。
CAPTION は、ファイラーが開いていてダイアログで聞くときの題名。C-g でやめると quit する。"
  ;; 補完の途中 (ミニバッファの中) からも呼べるように、read-string ではなく read-char で読む
  (when (ignore-errors (filer-modal-p) t)
    (return-from read-secret-string
      (read-secret-string-dialog prompt show caption)))
  (let ((chars nil)
	(notice nil)
	(old-mode (and (not show) (si:set-kbd-secret-mode t))))
    (unwind-protect
	(loop
	  ;; 貼り付けられない理由は、message で出すと次の表示で消えるので、同じ行に付けて、
	  ;; 次のキーまで残す
	  (minibuffer-prompt "~A ~A~A" prompt
			     (if show
				 (coerce (reverse chars) 'string)
			       (make-sequence 'string (length chars) :initial-element #\*))
			     (if notice (concat "  [" notice "]") ""))
	  (setq notice nil)
	  (let ((c (read-char *keyboard*)))
	    (case c
	      ((#\RET #\LFD)
	       (return (coerce (reverse chars) 'string)))
	      (#\C-g
	       (quit))
	      ((#\C-h #\DEL)
	       (pop chars))
	      (#\C-u
	       (setq chars nil))
	      ((#\C-y #\C-v #\S-Insert)
	       (multiple-value-bind (text reason)
		   (read-secret-string-clipboard)
		 (setq chars (append (reverse (coerce text 'list)) chars)
		       notice reason)))
	      (t
	       (when (graphic-char-p c)
		 (push c chars))))))
      (unless show
	(si:set-kbd-secret-mode old-mode))
      (clear-minibuffer-message))))

;;; 記憶

;; (GROUP KEY) → (VALUE . 覚えた時刻)
(defvar *secret-table* (make-hash-table :test #'equal))

(defun secret-purge ()
  "期限の切れたものを消す。"
  (when *secret-cache-expiry*
    (let ((now (get-universal-time))
	  (old nil))
      (maphash #'(lambda (key entry)
		   (when (>= (- now (cdr entry)) *secret-cache-expiry*)
		     (push key old)))
	       *secret-table*)
      (dolist (key old)
	(remhash key *secret-table*)))))

(defun secret-get (group key)
  "GROUP の KEY で覚えている文字列を返す。なければ nil。"
  (secret-purge)
  (and *secret-cache*
       (car (gethash (list group key) *secret-table*))))

(defun secret-put (group key value)
  "GROUP の KEY で VALUE を覚えて、t を返す。*secret-cache* が nil なら、覚えずに nil を返す。"
  (secret-purge)
  (when *secret-cache*
    (setf (gethash (list group key) *secret-table*)
	  (cons value (get-universal-time)))
    t))

(defun secret-forget (group key)
  "GROUP の KEY で覚えているものを忘れる。覚えていたら t を返す。"
  (secret-purge)
  (remhash (list group key) *secret-table*))

(defun secret-keys (group)
  "GROUP で覚えているもののキーを、リストで返す。"
  (secret-purge)
  (let ((keys nil))
    (when *secret-cache*
      (maphash #'(lambda (key entry)
		   (when (eql (first key) group)
		     (push (second key) keys)))
	       *secret-table*))
    keys))

(defun clear-secrets ()
  "覚えているパスワードなどを、すべて忘れる。"
  (interactive)
  (clrhash *secret-table*)
  (run-hooks '*clear-secrets-hook*)
  (when (interactive-p)
    (message "覚えているパスワードをすべて忘れました"))
  t)
