;;; -*- Mode: Lisp; Package: EDITOR; Encoding: utf-8 -*-
;;;
;;; This file is part of xyzzy.
;;;
;;; remote.l --- ローカルにないファイルを扱う拡張の差し込み口
;;;
;;; /方式:場所:パス (/ssh:HOST:PATH など) という名前のファイルを、拡張が扱えるようにする。
;;; ここには接続の方法は何もない。拡張がなければ、このような名前も普通のファイルの名前と
;;; して扱う。
;;;
;;; 本体にも、管理者権限でファイルを読み書きする /sudo::パス (lisp/sudo.l) がある。このマシンの
;;; ファイルなので、場所は書かない (register-remote-file-handler の :local)。
;;;
;;; 拡張は、起動するときに register-remote-file-handler で、方式の名前と、処理をする
;;; 関数 (ハンドラー) を登録する。
;;;
;;;   (register-remote-file-handler '("foo") 'foo-file-handler)
;;;   (defun foo-file-handler (operation &rest args) ...)
;;;
;;; ハンドラーは、操作の名前 (キーワード) と、その引数で呼ばれる。大きな拡張は、呼ばれて
;;; から本体を読み込めばよい。次の NAME と DIR は、/方式:場所:パス の形の名前。ディレクトリの
;;; 名前は / で終わる。
;;;
;;; 名前から選んだハンドラーを呼ぶ操作 (remote-file-operation)。対応していなければ、
;;; エラーにする。
;;;
;;; - ファイル
;;;   :find-file NAME			開いて、そのバッファを返す
;;;   :write-file NAME NOMSG APPEND ENCODING EOL-CODE
;;;					バッファの内容を書き込む (write-file)
;;;   :save-buffer-as NAME		NAME に保存して、以後はそのファイルのバッファに
;;;					する (emacs-write-file)
;;;   :call-with-local-copy NAME FN	ローカルの一時ファイルに写し、その名前で FN を呼ぶ
;;;   :file-exist-p NAME
;;;   :connected-p NAME			すぐに読み書きできるなら t
;;;   :expand-file-name NAME		余分なものを除いた、正式な名前を返す
;;; - ミニバッファ
;;;   :complete STRING TYPE WORD	*do-completion と同じ 3 つの値を返す
;;;   :minibuffer-directory STRING	ディレクトリなら、ファイラーに渡す名前を返す
;;; - ファイラー
;;;   :filer-set-directory DIR BASE	BASE から DIR に移ったときの、正式な名前を返す
;;;   :filer-list-directory DIR		src/filer.cc の load_remote_contents を参照
;;;   :filer-connected-p DIR
;;;   :filer-directory-p NAME
;;;   :filer-merge-pathnames NAME DIR
;;;   :filer-copy FILES DIR PREFIX-LENGTH MOVE
;;;   :filer-copy-as FROM TO		FROM と TO の片方はローカルのこともある
;;;   :filer-rename FROM TO
;;;   :filer-delete FILES
;;;   :filer-make-directory DIR
;;;   :filer-modify-attributes FILES	変えたら t、やめたら nil を返す
;;;   :filer-find-files DIR MASKS
;;; - Grep と Gresreg
;;;   :grep-source PATTERN REGEXP CASE-FOLD MASKS DIR RECURSIVE
;;;					DIR はファイルのリストのこともある。
;;;					ファイルを 1 つずつ返す関数を返す。その関数は、名前と
;;;					中身 (バッファか、カレントバッファに挿入する関数) を多値で
;;;					返す。まだ届いていなければ名前の代わりに t、終わりなら nil
;;;   :grep-matching-files SOURCE SCANNER
;;; - シェルと端末
;;;   :shell DIR			シェルのバッファを選ぶ
;;;   :terminal-command DIR		端末で動かすコマンドを、引数のリストで返す
;;;
;;; すべてのハンドラーを順に呼び、最初の nil でない値を使う操作 (remote-call-handlers)。
;;; 関係なければ nil を返す。ローカルのファイルを使っているときにも呼ばれるので、拡張の
;;; 本体をまだ読み込んでいなければ、読み込まずに nil を返す (:wsl-shell を除く)。
;;;
;;;   :buffer-directory BUFFER		BUFFER の場所のディレクトリの名前
;;;   :shell-buffer-p BUFFER		拡張が :shell や :wsl-shell で作ったバッファなら t
;;;   :shell-answer-prompt		RET のとき。質問に答えて、行を送らないなら t
;;;   :shell-note-input			1 行送ったあと
;;;   :shell-interrupt			C-c C-c のとき。止めたら t
;;;   :wsl-shell DIR			DIR (//wsl.localhost/... など) で、WSL のシェルの
;;;					バッファを選んだら t
;;;
;;; 開いたファイルのバッファには、set-buffer-display-file-name で NAME を付けておく。
;;; バッファの一覧やセッションなどは、それを見てローカルのファイルと区別する。

(provide "remote")

(in-package "editor")

(export '(register-remote-file-handler remote-file-name-p remote-file-operation
	  remote-buffer-directory))

(defvar *remote-file-handlers* nil
  "((方式の名前 . ハンドラー) ...)")

;; 正規表現の \(...\) の中に入れる、方式の名前。何も登録されていなければ nil
(defvar *remote-file-methods-regexp* nil)

;; 方式の名前を / と : で囲んだもののリスト。src/filer.cc が、リモートのディレクトリか
;; どうかを調べるのに使う
(defvar *remote-file-prefixes* nil)

;; 場所を書かない (/sudo::パス) 方式の名前のリスト
(defvar *remote-file-local-methods* nil)

(defun register-remote-file-handler (methods handler &key local)
  "/方式:場所:パス という名前のファイルを扱う関数を登録する。METHODS は方式の名前の
リスト、HANDLER は関数 (シンボル)。すでに登録してある方式は置き換える。
LOCAL が non-nil なら、このマシンのファイルを扱う方式で、名前は場所のない /方式::パス にする。"
  (dolist (method methods)
    ;; 1 文字だと、ドライブの名前と区別できない
    (unless (and (stringp method)
		 (string-match "^[a-z][a-z0-9_-]+$" method))
      (error "方式の名前が正しくありません: ~S" method)))
  (setq *remote-file-handlers*
	(append (remove-if #'(lambda (x) (member (car x) methods :test #'string=))
			   *remote-file-handlers*)
		(mapcar #'(lambda (method) (cons method handler)) methods)))
  (setq *remote-file-methods-regexp*
	(format nil "~{~A~^\\|~}" (mapcar #'car *remote-file-handlers*)))
  (setq *remote-file-prefixes*
	(mapcar #'(lambda (x) (concat "/" (car x) ":")) *remote-file-handlers*))
  (setq *remote-file-local-methods*
	(union (set-difference *remote-file-local-methods* methods :test #'string=)
	       (and local methods)
	       :test #'string=))
  t)

(defun remote-file-name-match-1 (string methods rest exact)
  (string-match (concat (if exact "\\(^\\)" "\\(^\\|^[A-Za-z]:\\|/\\)")
			"/\\(" methods "\\):" rest)
		string))

(defun remote-file-name-match (string rest &optional exact)
  "STRING の中の /方式: のあとが、正規表現 REST に一致するか調べる。EXACT でなければ、
ミニバッファで既定のディレクトリのあとに続けて入力したもの (C:/foo//ssh:... など) にも
一致する。方式の名前は (match-string 2)。REST の先頭が場所 ([^:/]+:) なら、場所を書かない
方式の名前 (/sudo::PATH) にも一致する。"
  (and (stringp string)
       *remote-file-methods-regexp*
       (or (remote-file-name-match-1 string *remote-file-methods-regexp* rest exact)
	   (and *remote-file-local-methods*
		(eql (string-match "\\[^:/\\]\\+:" rest) 0)
		(let ((methods (remove-if-not #'(lambda (method)
						  (assoc method *remote-file-handlers*
							 :test #'string=))
					      *remote-file-local-methods*)))
		  (and methods
		       (remote-file-name-match-1 string (format nil "~{~A~^\\|~}" methods)
						 (subseq rest (1- (match-end 0))) exact)))))))

(defun remote-file-name-p (string)
  "STRING が、拡張が扱うファイルの名前 (/ssh:HOST:PATH など) なら t を返す。"
  (and (remote-file-name-match string "[^:/]+:") t))

(defun remote-file-local-name-p (string)
  "STRING が、このマシンのファイルを扱う方式の名前 (/sudo::PATH) なら t を返す。"
  (and (remote-file-name-match string "[^:/]+:")
       (member (match-string 2) *remote-file-local-methods* :test #'string=)
       t))

(defun remote-file-unknown-name-p (string)
  "STRING が /方式:場所:パス の形なのに、扱う拡張が登録されていなければ t を返す。"
  (and (stringp string)
       (not (remote-file-name-p string))
       (string-match "^/[a-z][a-z0-9_-]+:[^:/]+:" string)
       t))

(defun remote-completion-name-p (string)
  "STRING が、拡張が扱う名前の途中 (/ssh:HO なども) なら t を返す。"
  (and (remote-file-name-match string "[^:/]*\\(:\\|$\\)") t))

(defun remote-directory-name-p (string)
  "STRING が、拡張が扱うディレクトリの名前 (パスが空か / で終わる) なら t を返す。"
  (and (remote-file-name-match string "[^:/]+:\\(.*/\\)?$") t))

(defun remote-file-name-path-start (string)
  "リモートの名前 STRING の、パス (/ssh:HOST: のあと) の開始位置を返す。リモートの名前で
なければ nil。"
  (when (remote-file-name-match string "[^:/]+:")
    (let ((method (match-beginning 2))
	  (pos (match-end 0)))
      ;; /ssh:HOST|sudo:USER@HOST: なら、2 つ目の : まで
      (if (and (find #\| (subseq string method pos))
	       (string-match "^[^:/]*:" (subseq string pos)))
	  (+ pos (match-end 0))
	pos))))

(defun remote-file-name-substitute (string)
  "ミニバッファで、リモートの名前のあとに続けて別の名前を入力したものなら、あとの名前を
返す。そうでなければ nil。ローカルの名前や、Emacs の TRAMP と同じ。

  /ssh:HOST:/foo//bar		/ssh:HOST:/bar (同じホストのルートから)
  /ssh:HOST:/foo/~/bar		/ssh:HOST:~/bar
  /ssh:HOST:/foo///bar		/bar (ローカル。/foo//~/bar なら ~/bar)
  /ssh:HOST:/foo///C:/bar	C:/bar
  /ssh:HOST:/foo///ssh:HOST2:/bar	/ssh:HOST2:/bar"
  (let ((pos (remote-file-name-path-start string))
	rest)
    (cond ((null pos)
	   nil)
	  ((remote-file-local-name-p string)
	   ;; /sudo:: のあとは、ローカルの名前として namestring が同じことをする
	   (and (string-match (concat "//\\(/\\(" *remote-file-methods-regexp* "\\):\\)")
			      string pos)
		(setq rest (subseq string (match-beginning 1)))
		(or (remote-file-name-substitute rest) rest)))
	  ((string-match "//\\(~/\\)\\|///*\\(/~/\\|/[A-Za-z]:\\|/\\)" string pos)
	   (setq rest (subseq string (or (match-beginning 1) (match-beginning 2))))
	   ;; /~/ と /C: の前の / は、区切り
	   (when (string-match "^/\\(~/\\|[A-Za-z]:\\)" rest)
	     (setq rest (subseq rest 1)))
	   (or (remote-file-name-substitute rest) rest))
	  ((string-match "^.*/\\(/\\|~/\\)" (setq rest (subseq string pos)))
	   (concat (subseq string 0 pos) (subseq rest (match-beginning 1)))))))

(defun remote-file-host (name)
  "リモートの名前 NAME の、接続先の部分 (/ssh:HOST: など) を返す。"
  (if (remote-file-name-match name "[^:/]+:")
      (subseq name (match-end 1) (match-end 0))
    name))

(defun remote-file-handler (name)
  (let ((method (and (remote-file-name-match name "[^:/]*\\(:\\|$\\)")
		     (match-string 2))))
    (or (cdr (assoc method *remote-file-handlers* :test #'equal))
	(error "~A~%この名前のファイルを扱う拡張がありません" name))))

(defun remote-file-operation (operation name &rest args)
  "拡張が扱う名前 NAME の操作 OPERATION を、NAME と ARGS を引数にして実行する。"
  (apply (remote-file-handler name) operation name args))

(defun remote-files-operation (operation names &rest args)
  "NAMES (ローカルの名前もあってよい) の操作 OPERATION を、ARGS を引数にして実行する。
違う拡張のファイルが混ざっていれば、エラーにする。"
  (let ((handlers (delete-duplicates
		   (mapcar #'remote-file-handler
			   (or (remove-if-not #'remote-completion-name-p names)
			       (list (car names)))))))
    (when (cdr handlers)
      (error "種類の違うリモートの間では操作できません~%~{~A~^~%~}" names))
    (apply (car handlers) operation args)))

(defun remote-call-handlers (operation &rest args)
  "すべての拡張を順に呼び、最初の nil でない値を返す。"
  (dolist (handler (remove-duplicates (mapcar #'cdr *remote-file-handlers*)) nil)
    (let ((value (apply handler operation args)))
      (when value
	(return value)))))

(defun remote-buffer-directory (&optional (buffer (selected-buffer)))
  "BUFFER がリモートのファイルやシェルのバッファなら、そのディレクトリの名前を返す。
シェルなら、分かっているカレントディレクトリを返す。"
  (let ((dir (remote-call-handlers :buffer-directory buffer)))
    (or (and dir
	     (fboundp 'shell-known-directory)
	     (shell-known-directory buffer))
	dir)))

(defun remote-find-file (filename)
  "*before-find-file-hook* に入れる関数。"
  (and (remote-file-name-p filename)
       (remote-file-operation :find-file filename)))

(add-hook '*before-find-file-hook* 'remote-find-file)

(defun find-persistent-file-buffer (name)
  "buffer-persistent-file-name が NAME (リモートの名前でもよい) のバッファを返す。"
  (if (remote-file-name-p name)
      (find name (buffer-list) :key #'buffer-persistent-file-name :test #'equal)
    (get-file-buffer name)))

;;; 管理者権限でファイルを読み書きする /sudo::PATH (lisp/sudo.l)

(autoload 'sudo-file-handler "sudo")

(defun remote-sudo-file-handler (operation &rest args)
  "/sudo:: の操作。すべてのハンドラーを順に呼ぶ操作には関係ないので、sudo.l を読み込まずに
nil を返す。"
  (case operation
    ((:buffer-directory :shell-buffer-p :shell-answer-prompt :shell-note-input
      :shell-interrupt :wsl-shell :filer-connected-p)
     nil)
    (t (apply 'sudo-file-handler operation args))))

(register-remote-file-handler '("sudo") 'remote-sudo-file-handler :local t)
