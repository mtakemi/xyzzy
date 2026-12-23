;;; -*- Mode: Lisp; Package: EDITOR; Encoding: utf-8 -*-
;;;
;;; This file is part of xyzzy.
;;;
;;; terminal.l --- 編集しているファイルの場所で、端末のウィンドウを開く
;;;
;;; M-x open-terminal を実行すると、カレントバッファのファイルのディレクトリで
;;; Windows Terminal を開く。リモートのファイル (/ssh:・/plink:・/docker:) と WSL の
;;; ファイルでは、接続先のログインシェルを開く。M-x shell と違って本物の端末なので、
;;; vim や top のように画面全体を使うプログラムも使える。
;;;
;;; - 前置引数を付けると、必ずローカルの端末を開く。
;;; - Windows Terminal がなければ (*open-terminal-use-windows-terminal* が nil の
;;;   ときも)、普通のコンソールのウィンドウで開く。
;;; - xyzzy とは別に接続するので、パスワードなどは端末で入力する。xyzzy が覚えている
;;;   パスワードは使わない。xyzzy を終了しても、端末は残る。

(provide "terminal")

(in-package "editor")

(require "remote")

(export '(open-terminal *open-terminal-use-windows-terminal*))

(defvar *open-terminal-use-windows-terminal* t
  "nil なら、Windows Terminal があっても普通のコンソールのウィンドウを開く。")

;; ディレクトリに移ってログインシェルを起動する (移れなければホームディレクトリの
;; まま)。wt.exe は引用符を組み立て直すので、" を使わない
(defun terminal-shell-script (path &optional find-shell)
  "FIND-SHELL なら、SHELL が設定されていないとき /etc/passwd から探す。"
  (concat "cd 2>/dev/null; cd -- " (remote-shell-quote path) "; "
	  (if find-shell
	      (concat ": ${SHELL:=$(sed -n s/^$(id -un 2>/dev/null):.*://p /etc/passwd 2>/dev/null)}; "
		      "[ -x ${SHELL:-/none} ] || SHELL=sh; "
		      "case $SHELL in */nologin|*/false) SHELL=sh;; esac; export SHELL; ")
	    "")
	  "exec ${SHELL:-sh} -l"))

(defun terminal-remote-command (vec)
  "ssh や plink で、リモートに実行させるコマンドを返す。"
  (let ((script (terminal-shell-script (remote-remote-path vec)))
	(sudo-user (sixth vec)))
    (concat "exec "
	    (if sudo-user
		(format nil "sudo -H -u ~A -- " (remote-shell-quote sudo-user))
	      "")
	    "sh -c " (remote-shell-quote script))))

(defun terminal-command (vec)
  "VEC の接続先で端末を使うコマンドを、引数のリストで返す。"
  (multiple-value-bind (method user host port path) (values-list vec)
    (when (string-match "^-" host)
      (error "~A~%- で始まるホスト名は使えません" (remote-make-file-name vec)))
    (cond ((remote-wsl-p vec)
	   (list (wsl-program) "-d" host "--cd" path))
	  ((remote-docker-p vec)
	   (append (list (remote-docker-program) "exec" "-it" "-e" "TERM=xterm-256color")
		   (and user (list "-u" user))
		   (list host "sh" "-c"
			 (terminal-shell-script (remote-remote-path vec) t))))
	  ((remote-plink-p vec)
	   (append (list (remote-plink-program) "-ssh")
		   *remote-plink-arguments*
		   (list "-t")
		   (and user (list "-l" user))
		   (and port (list "-P" (format nil "~D" port)))
		   (list host (terminal-remote-command vec))))
	  (t
	   (append (list (remote-ssh-program))
		   *remote-ssh-arguments*
		   (list "-t")
		   (and user (list "-l" user))
		   (and port (list "-p" (format nil "~D" port)))
		   (list "--" host (terminal-remote-command vec)))))))

(defun terminal-windows-terminal ()
  (and *open-terminal-use-windows-terminal*
       (let ((file (find-program "wt")))
	 (and file (map-slash-to-backslash file)))))

(defun terminal-command-line (command dir)
  "COMMAND (引数のリスト。nil なら既定のシェル) を DIR で動かす端末を開く
コマンドラインを返す。Windows Terminal を使わず、COMMAND もなければ nil。"
  (dolist (arg command)
    (unless (si:shift-jis-string-p arg)
      (error "~A~%Shift_JIS にない文字を含むので、端末に渡せません" arg)))
  ;; " を含む引数は、wt.exe が正しく渡せないことがある
  (let ((wt (and (notany #'(lambda (arg) (find #\" arg)) command)
		 (terminal-windows-terminal))))
    (when (or wt command)
      (format nil "~{~A~^ ~}"
	      (mapcar #'quote-command-argument
		      (if wt
			  (append (list wt "new-tab")
				  (and dir (list "-d" (terminal-escape dir)))
				  (mapcar #'terminal-escape command))
			command))))))

(defun terminal-escape (arg)
  "wt.exe が引数の中の ; を次のコマンドとの区切りにしないようにする。"
  (substitute-string arg ";" "\\\\;"))

(defun terminal-local-directory (dir)
  "DIR を wt.exe の -d に渡す形にする。最後の \\ は、続く \" と一緒に解釈されるので
C:\\ のとき以外は除く。"
  (let ((dir (map-slash-to-backslash dir)))
    (if (string-match "^[A-Za-z]:\\\\$" dir)
	dir
      (string-right-trim "\\" dir))))

(defun open-terminal (&optional local)
  "カレントバッファのファイルのディレクトリで、端末のウィンドウを開く。リモートや WSL の
ファイルなら、接続先のシェルを開く。LOCAL (前置引数) が non-nil なら、必ずローカルの
端末を開く。"
  (interactive "p")
  (let* ((remote (remote-buffer-directory-vec (selected-buffer)))
	 (vec (and (not local)
		   (or remote (remote-wsl-vec (default-directory)))))
	 ;; 作業用コピーのフォルダでは開かない
	 (dir (if remote (user-homedir-pathname) (default-directory)))
	 (command-line (if vec
			   (terminal-command-line (terminal-command vec) nil)
			 (terminal-command-line nil (terminal-local-directory dir)))))
    (if command-line
	(call-process command-line :no-std-handles t :show :show
		      :exec-directory (if vec (user-homedir-pathname) dir))
      (let ((*launch-app-directory* dir))
	(declare (special *launch-app-directory*))
	(run-console)))
    t))
