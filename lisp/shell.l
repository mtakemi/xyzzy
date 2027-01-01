;;; -*- Mode: Lisp; Package: EDITOR; Encoding: utf-8 -*-
;;;
;;; This file is part of xyzzy.
;;;

(provide "shell")

(in-package "editor")

(export '(*shell-mode-hook* *shell-prompt-regexp* *shell-mode-map*
	  *shell-ret* *shell-echo* shell shell-send-input shell-send-interrupt
	  shell-alternate-send-input shell-previous-input shell-next-input
	  shell-beginning-of-line))

(defvar *shell-mode-hook* nil)
(defvar *shell-prompt-regexp* "^[^#$%>?\n]*[#$%>?] *")
(defvar-local *shell-ret* "\n")
(defvar-local *shell-echo* nil)

;; シェルのバッファの名前ごとの、送ったコマンドのリスト (新しい順)。リモートのシェルは
;; つなぎ直すとバッファを作り直すので、バッファローカルにはしない
(defvar *shell-input-history* (make-hash-table :test #'equal))

;; いま表示している履歴の番号。0 が一番新しく、-1 は履歴をたどっていない
(defvar-local *shell-input-history-index* -1)

;; 送ったコマンドの先頭 (プロンプトの直後) のマーカーのリスト。プロンプトを見た目で判断すると、
;; > や % を含む出力と区別できないので、送ったときの位置を覚えておく
(defvar-local *shell-input-starts* nil)

;; シェルのカレントディレクトリ (lisp/shell-complete.l)。補完するときに、送った行の中の
;; *shell-directory-commands* (新しい順) をたどって決める
(defvar-local *shell-directory* nil)
(defvar-local *shell-previous-directory* nil)
(defvar-local *shell-directory-stack* nil)
(defvar-local *shell-directory-commands* nil)
;; シェルでないバッファで使う、元の *minibuffer-default-directory-function*
(defvar *shell-original-default-directory-function* nil)

;; 前に default-directory に設定したもの
(defvar-local *shell-tracked-directory* nil)

;; 起動用のイメージ (xyzzy.wxp) が古くて、defs.l の autoload がなくても使えるようにする
(unless (fboundp 'shell-complete)
  (autoload 'shell-complete "shell-complete" t))

(defvar *shell-mode-map* nil)
(unless *shell-mode-map*
  (setq *shell-mode-map* (make-sparse-keymap))
  (define-key *shell-mode-map* #\RET 'shell-send-input)
  (define-key *shell-mode-map* #\C-j 'shell-alternate-send-input)
  ;; Gates.l などで C-a をほかのことに使っていれば、そのままにする
  (when (eq (lookup-keymap *global-keymap* #\C-a) 'beginning-of-line)
    (define-key *shell-mode-map* #\C-a 'shell-beginning-of-line))
  (define-key *shell-mode-map* #\TAB 'shell-complete)
  (define-key *shell-mode-map* #\M-p 'shell-previous-input)
  (define-key *shell-mode-map* #\M-n 'shell-next-input)
  (define-key *shell-mode-map* '(#\C-c #\C-c) 'shell-send-interrupt))

(defun shell-remote-p ()
  "リモートや WSL のシェル (lisp/remote.l の拡張が作ったもの) のバッファなら t を返す。"
  (and (remote-call-handlers :shell-buffer-p (selected-buffer)) t))

(defun shell-mode ()
  (setq mode-name "Shell")
  (setq buffer-mode 'shell-mode)
  (use-keymap *shell-mode-map*)
  (setq need-not-save t)
  (setq auto-save nil)
  (setq kept-undo-information nil)
  (set-buffer-fold-width 80)
  (setq *shell-directory* (if (shell-remote-p) nil (default-directory)))
  (setq *shell-previous-directory* nil)
  (setq *shell-directory-stack* nil)
  (setq *shell-directory-commands* nil)
  (setq *shell-tracked-directory* *shell-directory*)
  (when (shell-remote-p)
    (shell-set-minibuffer-default-directory-function))
  (cond ((shell-remote-p)
	 (setq *shell-ret* "\n" *shell-echo* nil))
	((string-matchp *eshell* "command.com$")
	 (setq *shell-ret* "\r" *shell-echo* t))
	((string-matchp *eshell* "cmd.exe$")
	 (setq *shell-ret* "\n" *shell-echo* t))
	(t
	 (setq *shell-ret* "\n" *shell-echo* nil)))
  (run-hooks '*shell-mode-hook*))

(defun shell-track-directory ()
  "ローカルのシェルで cd していたら、バッファの default-directory もそこにする。
*pre-command-hook* に入れる。"
  (when (and (eq buffer-mode 'shell-mode)
	     (not (shell-remote-p)))
    (ignore-errors
     (require "shell-complete")
     (protect-match-data
       (shell-update-default-directory)))))

(add-hook '*pre-command-hook* 'shell-track-directory)

(defun shell-minibuffer-default-directory (buffer type)
  "リモートと WSL のシェルなら、ミニバッファに入れる既定のディレクトリとして、シェルの
カレントディレクトリを返す。ほかのバッファなら、元の関数の値を返す。
*minibuffer-default-directory-function* に入れる。"
  ;; リモートの名前を使えないコマンドかどうかは、元の関数 (拡張のもの) が決める
  (let ((dir (and *shell-original-default-directory-function*
		  (funcall *shell-original-default-directory-function* buffer type))))
    (if (and dir
	     (remote-call-handlers :shell-buffer-p buffer))
	(progn
	  (require "shell-complete")
	  (or (shell-buffer-directory buffer) dir))
      dir)))

(defun shell-set-minibuffer-default-directory-function ()
  "C-x C-f などを、リモートのシェルのカレントディレクトリから始めるようにする。"
  ;; defvar された変数はバッファローカルにできないので、元の関数を包む
  (unless (eq *minibuffer-default-directory-function* 'shell-minibuffer-default-directory)
    (setq *shell-original-default-directory-function* *minibuffer-default-directory-function*)
    (setq *minibuffer-default-directory-function* 'shell-minibuffer-default-directory)))

(defun shell-wsl-directory ()
  "カレントバッファのディレクトリが WSL のディレクトリ (//wsl.localhost/DISTRO/PATH など)
なら、それを返す。ローカルのシェルのバッファでは、そのままそのシェルを使うので nil。"
  (let ((dir (default-directory)))
    (and (not (eq buffer-mode 'shell-mode))
	 (wsl-file-name-p dir)
	 dir)))

(defun shell (&optional local)
  "シェルのバッファを開く。リモートのファイル (/ssh:HOST:PATH など) のバッファでは、
そのホストのシェルを開く。WSL のファイル (//wsl.localhost/DISTRO/PATH など) のバッファでは、
そのディストリビューションのシェルを開く。LOCAL (前置引数) が non-nil なら、必ずローカルの
シェルを開く。"
  (interactive "p")
  (let* ((remote (remote-buffer-directory))
	 (dir (and (not local) (or remote (shell-wsl-directory)))))
    (when dir
      (if (wsl-file-name-p dir)
	  ;; 扱う拡張がなければ、ローカルのシェルを開く
	  (when (remote-call-handlers :wsl-shell dir)
	    (return-from shell t))
	(return-from shell (remote-file-operation :shell dir))))
    (set-buffer (get-buffer-create "*Shell*"))
    (let ((proc (buffer-process (selected-buffer))))
      (and proc (eq (process-status proc) ':run)
	   (return-from shell t)))
    ;; 作業用コピーのフォルダでは始めない
    (when remote
      (set-default-directory (user-homedir-pathname))))
  (goto-char (point-max))
  (shell-mode)
  (make-process (resolve-command *eshell*) :output (selected-buffer)))

;;;
;;; This code is loosely based on version 0.1 by Yutaka Oiwa <oiwa@is.s.u-tokyo.ac.jp>.
;;;

(defun shell-send-input ()
  (interactive)
  (when (and (shell-remote-p) (remote-call-handlers :shell-answer-prompt))
    (return-from shell-send-input t))
  (let ((process (buffer-process (selected-buffer)))
	start end prompt)
    (when (and process
	       (eq (process-status process) :run))
      (cond ((>= (point) (marker-point (process-marker process)))
	     (setq start (marker-point (process-marker process)))
	     (shell-note-input-start start)
	     (setq end (progn (goto-eol) (point))))
	    ((save-excursion
	      (goto-bol)
	      (looking-at *shell-prompt-regexp*))
	     (setq start (match-end 0))
	     (setq end (progn (goto-eol) (point)))
	     (setq prompt (match-string 0)))
	    (t
	     (return-from shell-send-input nil)))
      (let ((cmd (buffer-substring start end)))
	(cond ((eobp)
	       (if *shell-echo*
		   (delete-region start end)
		 (insert "\n")))
	      (t
	       (goto-char (point-max))
	       (or (bolp)
		   (insert "\n"))
	       (when prompt
		 (insert prompt)
		 (shell-note-input-start (point)))
	       (unless *shell-echo*
		 (insert cmd "\n"))))
	(set-marker (process-marker process))
	(process-send-string process (concatenate 'string cmd *shell-ret*))
	(shell-add-input-history cmd)
	(when (string-matchp "\\b\\(cd\\|chdir\\|pushd\\|popd\\)\\b\\|[a-z]:" cmd)
	  (push cmd *shell-directory-commands*))
	(when (fboundp 'shell-close-completions)
	  (shell-close-completions))
	(setq *shell-input-history-index* -1)
	(when (shell-remote-p)
	  (remote-call-handlers :shell-note-input))))))

(defun shell-alternate-send-input ()
  (interactive)
  (let ((*shell-ret* (if (equal *shell-ret* "\n") "\r" "\n")))
    (declare (special *shell-ret*))
    (shell-send-input)))

(defun shell-note-input-start (point)
  "POINT を、送ったコマンドの先頭として覚える。プロンプトがなければ (行頭なら) 覚えない。"
  (unless (save-excursion (goto-char point) (bolp))
    (let ((marker (make-marker)))
      (set-marker marker point)
      (push marker *shell-input-starts*))))

(defun shell-beginning-of-line ()
  "コマンドの先頭 (プロンプトの直後) に移動する。入力中の行でも、前に送った行でもよい。
プロンプトの中や、ほかの行では、行頭に移動する (Emacs の shell と同じ)。"
  (interactive)
  (let* ((process (buffer-process (selected-buffer)))
	 (bol (save-excursion (goto-bol) (point)))
	 (target bol))
    (flet ((try (start)
	     (when (and start (<= target start (point)))
	       (setq target start))))
      (when (and process
		 (eq (process-status process) :run))
	(try (marker-point (process-marker process))))
      (dolist (marker *shell-input-starts*)
	(try (marker-point marker))))
    (goto-char target)))

;;; コマンドの履歴 (M-p と M-n)
;;;
;;; Magit のコミットメッセージの履歴 (git-commit-prev-message) に合わせてある。入力の途中で
;;; たどり始めたり、履歴から出したものを書き換えてから移ったりしたときは、入力を履歴に
;;; 加えてから移るので、消えない。端まで行くと反対の端に回る。Magit と違って、一番新しい
;;; ものと一番古いものの間に、空の行がある。

(defun shell-blank-input-p (input)
  (string= (string-trim " \t\n" input) ""))

(defun shell-input-history ()
  (gethash (buffer-name (selected-buffer)) *shell-input-history*))

(defun shell-add-input-history (input)
  "INPUT を、いまのシェルの履歴の先頭に加える。同じものがあれば先頭に移す。
空白だけなら加えない。"
  (unless (shell-blank-input-p input)
    (let* ((history (cons input (remove input (shell-input-history) :test #'string=)))
	   (exceed (- (length history) *minibuffer-maximum-history-count*)))
      (setf (gethash (buffer-name (selected-buffer)) *shell-input-history*)
	    (if (> exceed 0)
		(butlast history exceed)
	      history)))))

(defun shell-previous-input (&optional (arg 1))
  "入力中の行を、ARG 個前に送ったコマンドに置き換える。"
  (interactive "*p")
  (let ((process (buffer-process (selected-buffer))))
    (unless (and process
		 (eq (process-status process) :run))
      (error "シェルが動いていません"))
    (let* ((start (marker-point (process-marker process)))
	   (input (buffer-substring start (point-max))))
      (cond ((shell-blank-input-p input)
	     (setq *shell-input-history-index* -1))
	    ((not (member input (shell-input-history) :test #'string=))
	     (shell-add-input-history input)
	     (incf *shell-input-history-index*)))
      (let* ((history (shell-input-history))
	     (count (length history)))
	(when (zerop count)
	  (ding)
	  (message "シェルの履歴はありません")
	  (return-from shell-previous-input nil))
	;; 空の行 (-1) も含めて回る
	(let ((index (1- (mod (+ *shell-input-history-index* 1 arg) (1+ count)))))
	  (setq *shell-input-history-index* index)
	  (delete-region start (point-max))
	  (goto-char (point-max))
	  (when (>= index 0)
	    (insert (nth index history)))
	  (message "シェルの履歴 ~D/~D" (1+ index) count)
	  t)))))

(defun shell-next-input (&optional (arg 1))
  "入力中の行を、ARG 個あとに送ったコマンドに置き換える。"
  (interactive "*p")
  (shell-previous-input (- arg)))

(defun shell-send-interrupt ()
  (interactive)
  (if (shell-remote-p)
      (remote-call-handlers :shell-interrupt)
    (kill-subprocess)))
