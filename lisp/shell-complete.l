;;; -*- Mode: Lisp; Package: EDITOR; Encoding: utf-8 -*-
;;;
;;; This file is part of xyzzy.
;;;
;;; shell-complete.l --- シェルのバッファ (lisp/shell.l) での補完 (TAB)
;;;
;;; Emacs の shell と同じように、xyzzy の側で、環境変数、コマンド名、ファイル名を補完する。
;;; シェル自身の補完は使わない。リモートと WSL のシェルでは、そのホストのファイルで補完する。
;;;
;;; 相対パスを補完するには、シェルのカレントディレクトリが必要になる。プロンプトに出ていれば
;;; それを使い、出ていなければ、送った cd / pushd / popd をたどる。たどるのは補完するときで、
;;; 移動先がなければ (シェルでも失敗しているので) 無視する。$VAR などで移ったものは分からない。
;;; 分かったディレクトリは、C-x C-f などの始まる場所にも使う (lisp/shell.l)。
;;;
;;; ファイルの名前は信用しない。シェルに送る行に入れるので、シェルの記号は必ずエスケープし、
;;; 制御文字を含むものは候補にしない。

(provide "shell-complete")

(in-package "editor")

(require "shell")

(export '(shell-complete *shell-remote-command-path*))

(defvar *shell-remote-command-path*
  '("/usr/local/bin/" "/usr/bin/" "/bin/" "/usr/local/sbin/" "/usr/sbin/" "/sbin/"
    "~/bin/" "~/.local/bin/")
  "リモートと WSL のシェルで、コマンド名の候補を探すディレクトリのリスト。")

(defvar *shell-cmd-builtins*
  '("assoc" "call" "cd" "chcp" "chdir" "cls" "color" "copy" "date" "del" "dir" "echo"
    "endlocal" "erase" "exit" "for" "ftype" "if" "md" "mkdir" "mklink" "move" "path"
    "pause" "popd" "prompt" "pushd" "rd" "rem" "ren" "rename" "rmdir" "set" "setlocal"
    "start" "time" "title" "type" "ver" "verify" "vol"))

(defvar *shell-sh-builtins*
  '("alias" "bg" "cd" "command" "echo" "eval" "exec" "exit" "export" "fg" "hash" "history"
    "jobs" "kill" "popd" "printf" "pushd" "pwd" "read" "set" "source" "test" "trap" "type"
    "ulimit" "umask" "unalias" "unset" "wait"))

;; リモートの環境変数は分からないので、普通はあるものだけ
(defvar *shell-remote-variables*
  '("HOME" "LANG" "LOGNAME" "OLDPWD" "PATH" "PWD" "SHELL" "TERM" "USER"))

;; ローカルの環境変数の名前
(defvar *shell-local-variables* nil)

;; WSL のディストリビューションの名前 → ホームディレクトリ
(defvar *shell-wsl-homes* (make-hash-table :test #'equalp))

;; リモートのコマンド名の (接続先 時刻 名前のリスト)。何度も聞きに行かない
(defvar-local *shell-remote-commands* nil)

;; 候補の一覧のために、ウィンドウを分けていれば t
(defvar-local *shell-completion-window* nil)

(defun shell-syntax ()
  "いまのシェルの書き方を返す。:cmd、:powershell か :sh。"
  (cond ((shell-remote-p) :sh)
	((string-matchp "\\(cmd\\.exe\\|cmd\\|command\\.com\\)\"?$" *eshell*) :cmd)
	((string-matchp "\\(powershell\\|pwsh\\)\\(\\.exe\\)?\"?$" *eshell*) :powershell)
	(t :sh)))

;;; 入力した行を単語に分ける

(defstruct shell-word
  (text "")		; 引用符などを除いた文字列
  (start 0)		; 始まる位置 (NAME=値 なら、値の位置)
  (name 0)		; 最後の / のあとの位置
  (text-name 0)		; text の中での、最後の / のあとの位置
  (end 0)
  quote			; 閉じていない引用符
  quoted		; 引用符があれば t
  variable		; 変数の参照を含めば t
  command		; コマンド名の位置なら t
  (depth 0))		; ( ) の深さ

(defun shell-split-words (string syntax)
  "STRING を SYNTAX の書き方で単語に分け、shell-word のリストを返す。最後の要素は、
STRING の終わりにある単語 (空のこともある)。"
  (let ((sh (eq syntax :sh))
	(length (length string))
	(i 0)
	(words nil)
	(word nil)
	(command t)		; 次の単語はコマンド名
	(redirect nil)		; 次の単語はリダイレクトの先
	(assign nil)		; いまの単語は NAME=値
	(depth 0)
	c)
    (labels ((begin ()
	       (unless word
		 (setq word (make-shell-word :start i :name i :depth depth
					     :command (and command (not redirect))))))
	     (add (c)
	       (setf (shell-word-text word)
		     (concat (shell-word-text word) (string c))))
	     (finish ()
	       (when word
		 (setf (shell-word-end word) i)
		 (push word words)
		 (cond (redirect (setq redirect nil))
		       ((and sh (or assign
				    (string= (shell-word-text word) "sudo"))))
		       (t (setq command nil)))
		 (setq word nil assign nil)))
	     (slash ()
	       (setf (shell-word-name word) (1+ i)
		     (shell-word-text-name word) (length (shell-word-text word))))
	     (quote-mark ()
	       ;; 名前の前にある引用符は、名前に含めない
	       (when (= (length (shell-word-text word)) (shell-word-text-name word))
		 (setf (shell-word-name word) (1+ i)))))
      (while (< i length)
	(setq c (char string i))
	(let ((quote (and word (shell-word-quote word))))
	  (cond ((and quote (char= c quote))
		 (quote-mark)
		 (setf (shell-word-quote word) nil))
		;; エスケープ
		((and (< (1+ i) length)
		      (case syntax
			(:sh (and (char= c #\\)
				  (not (eql quote #\'))
				  ;; " の中では、ほかの文字の前の \ はそのまま残る
				  (or (not quote)
				      (find (char string (1+ i)) "\"\\$`"))))
			(:cmd (and (char= c #\^) (not quote)))
			(t (and (char= c #\`) (not (eql quote #\'))))))
		 (begin)
		 (incf i)
		 (add (char string i)))
		((and (not quote)
		      (or (char= c #\")
			  (and (char= c #\') (not (eq syntax :cmd)))))
		 (begin)
		 (quote-mark)
		 (setf (shell-word-quote word) c
		       (shell-word-quoted word) t))
		((and (not quote) (find c " \t"))
		 (finish))
		((and (not quote) (find c (if sh ";&|()`\n" ";&|()\n")))
		 (finish)
		 (cond ((char= c #\() (incf depth))
		       ((char= c #\)) (setq depth (max 0 (1- depth)))))
		 (setq command t redirect nil))
		((and (not quote) (find c "<>"))
		 ;; 2> の 2 は単語ではない
		 (when (and word (string-match "^[0-9]$" (shell-word-text word)))
		   (setq word nil))
		 (finish)
		 (setq redirect t))
		(t
		 (begin)
		 (add c)
		 (cond ((or (char= c #\/)
			    (and (char= c #\\) (not sh)))
			(slash))
		       ((and (char= c (if (eq syntax :cmd) #\% #\$))
			     (not (eql quote #\')))
			(setf (shell-word-variable word) t))
		       ((and (char= c #\=)
			     (not assign)
			     (not (shell-word-quoted word))
			     (string-match "^-*[A-Za-z_][-A-Za-z0-9_]*=$"
					   (shell-word-text word)))
			;; NAME=値 と --option=値 は、値を補完する
			(setq assign (and sh (string-match "^[^-]" (shell-word-text word)) t))
			(setf (shell-word-text word) ""
			      (shell-word-text-name word) 0
			      (shell-word-start word) (1+ i)
			      (shell-word-name word) (1+ i)
			      (shell-word-command word) nil))))))
	(incf i))
      (begin)
      (finish)
      (nreverse words))))

;;; カレントディレクトリ

(defun shell-split-directory (directory)
  "DIRECTORY を、場所 (/ssh:HOST: や //wsl.localhost/DISTRO、ローカルなら空) とパスに分けて、
多値で返す。3 番目の値は :remote、:wsl か :local。"
  (cond ((and (remote-file-name-p directory)
	      (string-match "^/[a-z][a-z0-9_-]+:[^:/|]+\\(|[^:/]+:[^:/]*\\)?:" directory))
	 (values (subseq directory 0 (match-end 0))
		 (subseq directory (match-end 0))
		 :remote))
	((wsl-file-name-p directory)
	 (string-match "^//[^/]+/[^/]+" directory)
	 (let ((end (match-end 0)))
	   (values (subseq directory 0 end)
		   (if (= end (length directory)) "/" (subseq directory end))
		   :wsl)))
	(t
	 (values "" directory :local))))

(defun shell-call-process-lines (command)
  "COMMAND を実行して、出力の行のリストを返す。"
  (let ((file (make-temp-file-name)))
    (unwind-protect
	(progn
	  (call-process command :output file :show :hide :wait t)
	  (with-open-file (s file :encoding :binary)
	    (let ((lines nil) line)
	      (while (setq line (read-line s nil nil))
		(push (string-right-trim "\r" line) lines))
	      (nreverse lines))))
      (ignore-errors (delete-file file)))))

(defun shell-wsl-home (place)
  "WSL のディストリビューション PLACE (//wsl.localhost/DISTRO) のホームディレクトリを返す。"
  (let ((distro (wsl-split-file-name (concat place "/"))))
    (when (and distro (string-match "^[A-Za-z0-9][-A-Za-z0-9._]*$" distro))
      (or (gethash distro *shell-wsl-homes*)
	  (let ((home (car (shell-call-process-lines
			    (format nil "\"~A\" -d ~A --exec printenv HOME"
				    (wsl-program) distro)))))
	    (when (and home (string-match "^/[^\\\\:*?\"<>|]*$" home))
	      (setf (gethash distro *shell-wsl-homes*) home)))))))

;; Windows で使えない文字は、WSL のファイルの名前では U+F000 を足した文字になっている。
;; 内部では 2 つの Char (#xd6f0 と、#xd700 に元の文字を足したもの) で表される
(defun shell-decode-wsl-name (name)
  "//wsl.localhost/ のファイルの名前 NAME を、Linux での名前にして返す。"
  (let ((high (code-char #xd6f0)))
    (if (not (find high name))
	name
      (let ((result nil)
	    (i 0)
	    (length (length name)))
	(while (< i length)
	  (let ((c (char name i))
		(low (if (< (1+ i) length) (char-code (char name (1+ i))) 0)))
	    (cond ((and (char= c high) (<= #xd701 low #xd77f))
		   (push (string (code-char (- low #xd700))) result)
		   (incf i 2))
		  (t
		   (push (string c) result)
		   (incf i)))))
	(format nil "~{~A~}" (nreverse result))))))

(defun shell-encode-wsl-path (path)
  "Linux のパス PATH を、//wsl.localhost/DISTRO のあとに付けられる形にして返す。"
  (if (not (find-if #'(lambda (c) (find c "\"*:<>?\\|")) path))
      path
    (let ((result nil))
      (dotimes (i (length path))
	(let ((c (char path i)))
	  (when (find c "\"*:<>?\\|")
	    (push (string (code-char #xd6f0)) result)
	    (setq c (code-char (+ #xd700 (char-code c)))))
	  (push (string c) result)))
      (format nil "~{~A~}" (nreverse result)))))

(defun shell-collapse-path (path)
  "PATH の . と .. を、シェルの cd と同じように文字列として取り除く。末尾は / にする。"
  (let* ((root (if (string-match "^\\(//[^/]+/[^/]+/\\|[A-Za-z]:/\\|/\\|~/\\)" path)
		   (match-string 1)
		 ""))
	 (absolute (not (member root '("" "~/") :test #'string=)))
	 (result nil))
    (dolist (x (split-string (subseq path (length root)) #\/))
      (cond ((string= x "."))
	    ((string/= x "..")
	     (push x result))
	    ((and result (string/= (car result) ".."))
	     (pop result))
	    ;; ホームディレクトリより上は、文字列では分からない
	    ((not absolute)
	     (push x result))))
    (format nil "~A~{~A/~}" root (nreverse result))))

(defun shell-resolve-directory (path base syntax)
  "シェルでのディレクトリの名前 PATH を、BASE にいるものとして、xyzzy での名前にして返す。
末尾は / になる。分からなければ nil。"
  (multiple-value-bind (place current kind)
      (shell-split-directory base)
    (unless (eq syntax :sh)
      (setq path (map-backslash-to-slash path)))
    (when (eq kind :wsl)
      (setq path (shell-encode-wsl-path path)))
    (when (and (string-match "^~\\(/.*\\)?$" path)
	       (not (eq kind :remote)))
      (let ((rest (or (match-string 1) ""))
	    (home (cond ((eq kind :wsl) (shell-wsl-home place))
			((eq syntax :cmd) nil)
			(t (map-backslash-to-slash
			    (or (si:getenv "HOME") (user-homedir-pathname)))))))
	(unless home
	  (return-from shell-resolve-directory nil))
	(setq path (concat (string-right-trim "/" home) rest))))
    (when (eq kind :local)
      (cond ((string-match "^//[^/]" path))
	    ;; Git Bash などの /c/foo
	    ((and (eq syntax :sh) (string-match "^/\\([A-Za-z]\\)\\(/.*\\)?$" path))
	     (setq path (concat (match-string 1) ":" (or (match-string 2) "/"))))
	    ((string-match "^/" path)
	     (unless (string-match "^[A-Za-z]:" current)
	       (return-from shell-resolve-directory nil))
	     (setq path (concat (subseq current 0 2) path)))
	    ((string-match "^[A-Za-z]:$" path)
	     (setq path (concat path "/")))
	    ;; C:foo は、ドライブごとのカレントディレクトリが分からない
	    ((string-match "^[A-Za-z]:[^/]" path)
	     (return-from shell-resolve-directory nil))))
    (unless (string-match (if (eq kind :local)
			      "^\\([A-Za-z]:/\\|//\\)"
			    "^\\(/\\|~$\\|~/\\)")
			  path)
      (setq path (concat (if (string= current "")
			     ""
			   (append-trail-slash current))
			 path)))
    (when (string= path "~")
      (setq path "~/"))
    (concat place (shell-collapse-path path))))

(defun shell-prompt-directory (start syntax)
  "START までのプロンプトに出ている、カレントディレクトリを返す。なければ nil。"
  (let ((prompt (save-excursion
		  (goto-char start)
		  (goto-bol)
		  (buffer-substring (point) start))))
    (if (eq syntax :sh)
	;; user@host:~/dir$ など。途中を省いたもの (~/.../dir) は使えない
	(and (string-match "\\(^\\|[ \t)]\\)[^ \t:)]+:\\([~/][^\n]*\\)[$#%] $" prompt)
	     (let ((path (match-string 2)))
	       (and (string-match "^\\(/\\|~$\\|~/\\)" path)
		    (not (string-match "\\.\\.\\." path))
		    path)))
      (and (string-match "\\([A-Za-z]:\\\\[^<>|*?\"\n]*\\)> *$" prompt)
	   (match-string 1)))))

(defun shell-directory-exist-p (directory)
  (if (remote-file-name-p directory)
      (remote-file-operation :filer-directory-p directory)
    (file-directory-p directory)))

(defun shell-directory-commands (string syntax)
  "送った行 STRING の中の、ディレクトリを移るコマンドを、(:cd / :pushd / :popd 移動先) の
リストにして返す。"
  (let ((result nil)
	(words (shell-split-words string syntax)))
    (while words
      (let* ((word (pop words))
	     (command (shell-word-text word))
	     (args nil)
	     (op nil))
	;; > の先などは引数ではないが、cd と一緒に使うことはまずない
	(while (and words (not (shell-word-command (car words))))
	  (push (pop words) args))
	(setq args (remove-if #'(lambda (x)
				  (and (string= (shell-word-text x) "")
				       (not (shell-word-quoted x))))
			      (nreverse args)))
	(when (and (eq syntax :cmd)
		   (string-matchp "^\\(cd\\|chdir\\)\\([.\\\\/].*\\)$" command))
	  ;; cd.. や cd\foo
	  (let ((rest (match-string 2)))
	    (setq command "cd")
	    (push (make-shell-word :text rest) args)))
	(setq op (cdr (assoc command '(("cd" . :cd) ("chdir" . :cd)
				       ("pushd" . :pushd) ("popd" . :popd))
			     :test (if (eq syntax :sh) #'string= #'string-equal))))
	(cond ((or (not (shell-word-command word))
		   ;; ( ) の中は、別のシェルで動く
		   (and (eq syntax :sh) (plusp (shell-word-depth word)))))
	      (op
	       (setq args (remove-if #'(lambda (x)
					 (string-matchp (if (eq syntax :cmd)
							    "^/d$"
							  "^-[-LPe]+$")
							(shell-word-text x)))
				     args))
	       (cond ((null args)
		      (push (list op (and (eq op :cd) (eq syntax :sh) "~")) result))
		     ;; $VAR などは分からない
		     ((some #'shell-word-variable args))
		     ((eq syntax :cmd)
		      ;; cmd.exe の cd は、空白を引用符で囲まなくてもよい
		      (push (list op (format nil "~{~A~^ ~}"
					     (mapcar #'shell-word-text args)))
			    result))
		     ((null (cdr args))
		      (push (list op (shell-word-text (car args))) result))))
	      ((and (not (eq syntax :sh))
		    (string-match "^[A-Za-z]:$" command))
	       (push (list :cd command) result)))))
    (nreverse result)))

(defun shell-follow-directory-command (op argument syntax)
  "cd などを 1 つたどる。移動先がなければ何もしない。"
  (let ((old *shell-directory*))
    (flet ((move (directory)
	     (when (and directory
			(or (equal directory old)
			    (shell-directory-exist-p directory)))
	       (setq *shell-previous-directory* old)
	       (setq *shell-directory* directory)
	       t)))
      (cond ((eq op :popd)
	     (when *shell-directory-stack*
	       (move (pop *shell-directory-stack*))))
	    ((and (eq op :pushd) (null argument))
	     (when (and *shell-directory-stack* (eq syntax :sh)
			(move (car *shell-directory-stack*)))
	       (setf (car *shell-directory-stack*) old)))
	    ((null argument))
	    ((and (string= argument "-") (not (eq syntax :cmd)))
	     (move *shell-previous-directory*))
	    ((and (move (shell-resolve-directory argument old syntax))
		  (eq op :pushd))
	     (push old *shell-directory-stack*))))))

(defun shell-current-directory (start syntax)
  "シェルのカレントディレクトリを返す。START は入力中の行の先頭。"
  (unless *shell-directory*
    (setq *shell-directory*
	  (append-trail-slash (or (remote-call-handlers :buffer-directory
							(selected-buffer))
				  (default-directory)))))
  (let* ((prompt (shell-prompt-directory start syntax))
	 (directory (and prompt
			 (shell-resolve-directory prompt *shell-directory* syntax))))
    (cond (directory
	   (unless (equal directory *shell-directory*)
	     (setq *shell-previous-directory* *shell-directory*)
	     (setq *shell-directory* directory))
	   (setq *shell-directory-commands* nil))
	  (t
	   (while *shell-directory-commands*
	     (let ((string (car (last *shell-directory-commands*))))
	       (dolist (x (shell-directory-commands string syntax))
		 (shell-follow-directory-command (first x) (second x) syntax))
	       (setq *shell-directory-commands* (butlast *shell-directory-commands*)))))))
  *shell-directory*)

(defun shell-input-start ()
  "シェルが動いていれば、入力中の行の先頭の位置を返す。"
  (let ((process (buffer-process (selected-buffer))))
    (and process
	 (eq (process-status process) :run)
	 (marker-point (process-marker process)))))

(defun shell-update-default-directory ()
  "ローカルのシェルのバッファの default-directory を、カレントディレクトリに合わせる。
set-default-directory で変えたものは、次に cd するまでそのままにする。"
  (let ((start (shell-input-start))
	(syntax (shell-syntax)))
    (when (and start
	       ;; cmd.exe なら、プロンプトが出るまで待つ
	       (or (eq syntax :sh)
		   (save-excursion
		     (goto-char start)
		     (not (bolp)))))
      (let ((directory (shell-current-directory start syntax)))
	(unless (equalp directory *shell-tracked-directory*)
	  (setq *shell-tracked-directory* directory)
	  (when (file-directory-p directory)
	    (set-default-directory directory)))))))

(defun shell-buffer-directory (buffer)
  "シェルのバッファ BUFFER のカレントディレクトリを返す。リモートに聞きに行くことがある。
分からなければ nil。"
  (save-excursion
    (set-buffer buffer)
    (let ((start (shell-input-start)))
      (handler-case
	  (if start
	      (shell-current-directory start (shell-syntax))
	    *shell-directory*)
	(error ()
	  *shell-directory*)))))

(defun shell-known-directory (buffer)
  "シェルのバッファ BUFFER の、リモートに聞かなくても分かるカレントディレクトリを返す。
シェルでないか、分からなければ nil。"
  (save-excursion
    (set-buffer buffer)
    (when (eq buffer-mode 'shell-mode)
      (let* ((syntax (shell-syntax))
	     (start (shell-input-start))
	     (prompt (and start (shell-prompt-directory start syntax)))
	     (base (or *shell-directory*
		       (remote-call-handlers :buffer-directory buffer))))
	(or (and prompt base (shell-resolve-directory prompt base syntax))
	    *shell-directory*)))))

;;; 候補

(defun shell-safe-name-p (name syntax)
  "NAME を、シェルに送る行に入れてよければ t を返す。"
  (and (string/= name "")
       (not (find-if #'(lambda (c)
			 (or (< (char-code c) 32) (= (char-code c) 127)))
		     name))
       ;; cmd.exe と PowerShell では、引用符の中でも変数やコマンドが展開される
       (case syntax
	 (:cmd (not (find #\% name)))
	 (:powershell (not (find-if #'(lambda (c) (find c "$`'")) name)))
	 (t t))))

(defun shell-list-directory (directory &optional dots)
  "DIRECTORY にあるファイルの名前のリストを返す。ディレクトリは / で終わる。DOTS が nil なら、
. で始まる名前を除く。2 番目の値は、エラーなら t。"
  (if (remote-file-name-p directory)
      (multiple-value-bind (result list)
	  (remote-file-operation :complete (if dots (concat directory ".") directory)
				 :file-name nil)
	(values list (eq result :error)))
    (let ((list (directory directory)))
      (when (wsl-file-name-p directory)
	(setq list (mapcar #'shell-decode-wsl-name list)))
      (if dots
	  list
	(remove-if #'(lambda (name) (char= (char name 0) #\.)) list)))))

(defun shell-local-commands (directory full)
  "PATH と DIRECTORY (nil でもよい) にある、ローカルのコマンドの名前のリストを返す。FULL が
nil なら、拡張子を除く。"
  (let ((suffixes (split-string (or (si:getenv "PATHEXT") ".COM;.EXE;.BAT;.CMD") #\;))
	(names nil))
    (dolist (dir (append (and directory (list directory))
			 (remove-if-not
			  ;; 相対パスと、時間のかかるネットワークのフォルダは探さない
			  #'(lambda (dir) (string-match "^[A-Za-z]:[\\/]" dir))
			  (mapcar #'(lambda (dir) (string-trim " \"" dir))
				  (split-string (or (si:getenv "PATH") "") #\;)))))
      (dolist (file (ignore-errors (directory dir :file-only t)))
	(let* ((dot (position #\. file :from-end t))
	       (suffix (and dot (plusp dot) (subseq file dot))))
	  (when (and suffix (member suffix suffixes :test #'string-equal))
	    (push (if full file (subseq file 0 dot)) names)))))
    names))

(defun shell-remote-commands (base)
  "リモートか WSL のホストのコマンドの名前のリストを返す。"
  (multiple-value-bind (place path kind)
      (shell-split-directory base)
    (let ((now (get-universal-time)))
      (if (and (equal (first *shell-remote-commands*) place)
	       (< (- now (second *shell-remote-commands*)) 60))
	  (third *shell-remote-commands*)
	(let ((names nil))
	  (dolist (dir *shell-remote-command-path*)
	    (let ((directory (shell-resolve-directory dir base :sh)))
	      (when directory
		(multiple-value-bind (list failed)
		    (shell-list-directory directory)
		  ;; 接続できなければ、パスワードなどを何度も聞かないように、すぐにやめる
		  (when (and failed
			     (not (remote-file-operation :connected-p directory)))
		    (return-from shell-remote-commands nil))
		  (dolist (name list)
		    (unless (char= (char name (1- (length name))) #\/)
		      (push name names)))))))
	  (setq *shell-remote-commands* (list place now names))
	  names)))))

(defun shell-command-names (base component syntax)
  (if (shell-remote-p)
      (append *shell-sh-builtins* (shell-remote-commands base))
    (append (case syntax
	      (:cmd *shell-cmd-builtins*)
	      (:powershell '("cd" "popd" "pushd"))
	      (t *shell-sh-builtins*))
	    (shell-local-commands (and (eq syntax :cmd) base)
				  (find #\. component)))))

(defun shell-variable-names ()
  (if (shell-remote-p)
      *shell-remote-variables*
    (or *shell-local-variables*
	(setq *shell-local-variables*
	      (mapcan #'(lambda (line)
			  (and (string-match "^\\([A-Za-z_][A-Za-z0-9_]*\\)=" line)
			       (list (match-string 1))))
		      (shell-call-process-lines
		       (format nil "\"~A\" /d /c set" (resolve-command "cmd.exe"))))))))

(defun shell-substitute-variables (string syntax)
  "STRING の中の変数を値に置き換える。分からないものがあれば nil を返す。"
  (let ((regexp (if (eq syntax :cmd)
		    "%\\([A-Za-z_][A-Za-z0-9_()]*\\)%"
		  "\\${?\\(env:\\)?\\([A-Za-z_][A-Za-z0-9_]*\\)}?"))
	(group (if (eq syntax :cmd) 1 2))
	(result "")
	(start 0))
    (while (string-match regexp string start)
      (let* ((beg (match-beginning 0))
	     (end (match-end 0))
	     (name (match-string group))
	     (value (cond ((not (shell-remote-p)) (si:getenv name))
			  ((and (string= name "HOME") (= beg 0)) "~"))))
	(unless value
	  (return-from shell-substitute-variables nil))
	(setq result (concat result (subseq string start beg)
			     (if (eq syntax :sh) (map-backslash-to-slash value) value))
	      start end)))
    (setq result (concat result (subseq string start)))
    (and (not (find (if (eq syntax :cmd) #\% #\$) result))
	 result)))

;;; 挿入

(defun shell-quote-name (name syntax quote)
  "NAME を、引用符 QUOTE (なければ nil) の中に書く形にして返す。"
  (if (not (eq syntax :sh))
      name
    (let ((result nil))
      (dotimes (i (length name))
	(let ((c (char name i)))
	  (cond ((eql quote #\')
		 (if (char= c #\')
		     (push "'\\''" result)
		   (push (string c) result)))
		(quote
		 ;; ! は、" の中では \ を付けても \ が残る。いったん閉じて書く
		 (cond ((char= c #\!) (push "\"\\!\"" result))
		       ((find c "\"\\$`") (push (format nil "\\~A" c) result))
		       (t (push (string c) result))))
		((or (> (char-code c) 127)
		     (alphanumericp c)
		     (find c "_@%+:,./-"))
		 (push (string c) result))
		(t
		 (push (format nil "\\~A" c) result)))))
      (format nil "~{~A~}" (nreverse result)))))

(defun shell-insert-name (word base name syntax final)
  "入力中の WORD の、最後の / のあとを NAME に置き換える。BASE は行の先頭の位置。FINAL が
non-nil なら、候補は 1 つに決まっている。"
  (let* ((quote (shell-word-quote word))
	 (directory-p (and (string/= name "")
			   (char= (char name (1- (length name))) #\/)))
	 (plain (if directory-p (subseq name 0 (1- (length name))) name))
	 (start (+ base (shell-word-start word)))
	 (from (+ base (shell-word-name word))))
    (unless (eq syntax :sh)
      ;; cmd.exe は、/ をオプションの始まりとみなすことがある
      (unless (= (shell-word-text-name word) 0)
	(unless (char= (char (shell-word-text word) 0) #\/)
	  (let ((typed (buffer-substring start from)))
	    (when (find #\/ typed)
	      (delete-region start from)
	      (goto-char start)
	      (insert (map-slash-to-backslash typed))
	      (goto-char (+ base (shell-word-end word)))))))
      (when (and (not quote)
		 (find-if #'(lambda (c) (find c " &()[]{}^=;!'+,`~@#")) plain))
	(setq quote (if (eq syntax :cmd) #\" #\'))
	;; すでに閉じた引用符があれば、名前だけを囲む
	(let ((at (if (shell-word-quoted word) from start)))
	  (goto-char at)
	  (insert quote)
	  (incf from))))
    (let ((end (+ from (- (shell-word-end word) (shell-word-name word)))))
      (delete-region from end)
      (goto-char from)
      (insert (shell-quote-name plain syntax quote))
      (cond (directory-p
	     (let ((slash (if (eq syntax :sh) #\/ #\\)))
	       (if (eql (following-char) slash)
		   (forward-char 1)
		 (insert slash))))
	    (final
	     (when quote
	       (if (eql (following-char) quote)
		   (forward-char 1)
		 (insert quote)))
	     (if (eql (following-char) #\SPC)
		 (forward-char 1)
	       (insert " ")))))))

(defun shell-common-prefix (names fold)
  "NAMES に共通する先頭の部分を返す。"
  (let ((prefix (car names)))
    (dolist (name (cdr names))
      (let ((n (if fold
		   (string-not-equal prefix name)
		 (string/= prefix name))))
	(when n
	  (setq prefix (subseq prefix 0 n)))))
    ;; 2 つの Char になる文字の途中で切らない
    (let ((n (length prefix)))
      (if (and (plusp n)
	       (<= #xd800 (char-code (char prefix (1- n))) #xdbff))
	  (subseq prefix 0 (1- n))
	prefix))))

(defun shell-close-completions ()
  "候補の一覧のために分けたウィンドウを閉じる。"
  (when *shell-completion-window*
    (setq *shell-completion-window* nil)
    (let ((window (selected-window))
	  (list (completion-list-window)))
      (when (and list (not (eq list window)) (> (count-windows) 1))
	(set-window list)
	(unwind-protect
	    (delete-window)
	  (set-window window))))))

(defun shell-select-function (start insert)
  "一覧で選んだ名前を、INSERT で入れる関数を返す。START は入力中の行の先頭。一覧を出した
あとで入力が変わっていたら、違う場所に入れないようにエラーにする。"
  (let ((input (buffer-substring start (point-max)))
	(point (point)))
    #'(lambda (name)
	(unless (and (eql (shell-input-start) start)
		     (string= input (buffer-substring start (point-max))))
	  (error "入力が変わっています。もう一度 TAB を押してください"))
	(goto-char point)
	(shell-close-completions)
	(funcall insert name t))))

(defun shell-show-completions (names string select)
  "候補 NAMES の一覧を表示する。SELECT は、選んだ名前を引数にして呼ぶ関数。"
  (setq names (sort (copy-list names) #'string<))
  (cond (*executing-macro*)
	((and *popup-completion-list-default*
	      (not (eq *popup-completion-list-default* ':never)))
	 (let ((buffer (selected-buffer))
	       (point (point)))
	   (popup-list names
		       #'(lambda (name)
			   (when (and (eq buffer (selected-buffer))
				      (= point (point)))
			     (funcall select name)
			     (refresh-screen)))
		       point)))
	;; 続けて押したら、一覧をスクロールする
	((and (eq *last-command* 'shell-complete)
	      (scroll-completion-list names nil)))
	(t
	 (let ((count (count-windows))
	       (*completion-insert-function* select))
	   (declare (special *completion-insert-function*))
	   (print-completion-list names nil string ':never)
	   (when (> (count-windows) count)
	     (setq *shell-completion-window* t))))))

(defun shell-complete-from (names component fold word start syntax &optional insert)
  "NAMES のうち COMPONENT で始まるもので補完する。候補がなければ nil を返す。"
  (let ((seen (make-hash-table :test (if fold #'equalp #'equal)))
	(length (length component))
	(matches nil))
    (dolist (name names)
      (when (and (>= (length name) length)
		 (if fold
		     (string-equal component name :end2 length)
		   (string= component name :end2 length))
		 (not (gethash name seen))
		 (shell-safe-name-p name syntax))
	(setf (gethash name seen) t)
	(push name matches)))
    (unless insert
      (setq insert #'(lambda (name final)
		       (shell-insert-name word start name syntax final))))
    (when matches
      (let ((common (shell-common-prefix matches fold)))
	(cond ((null (cdr matches))
	       (shell-close-completions)
	       (funcall insert (car matches) t)
	       (completion-message :solo-match))
	      ((> (length common) length)
	       (shell-close-completions)
	       (funcall insert common nil))
	      (t
	       (shell-show-completions matches component
				       (shell-select-function start insert))
	       (completion-message (if (member component matches :test #'string=)
				       :not-unique
				     :ambigous)))))
      t)))

(defun shell-complete-variable (input word start syntax)
  "入力の終わりが変数の名前なら、補完して t を返す。"
  (when (and (shell-word-variable word)
	     (not (eql (shell-word-quote word) #\'))
	     (not (eq syntax :powershell))
	     (string-match (if (eq syntax :cmd)
			       "^\\([^%]*%[^%]*%\\)*[^%]*%\\([A-Za-z_][A-Za-z0-9_]*\\)$"
			     "\\(^\\|[^\\]\\)\\${?\\([A-Za-z_][A-Za-z0-9_]*\\)$")
			   input))
    (let* ((component (match-string 2))
	   (from (+ start (match-beginning 2)))
	   (brace (and (eq syntax :sh)
		       (char= (char input (1- (match-beginning 2))) #\{))))
      (or (shell-complete-from
	   (shell-variable-names) component (not (shell-remote-p)) word start :sh
	   #'(lambda (name final)
	       (delete-region from (point))
	       (insert name)
	       (when final
		 (cond ((eq syntax :cmd) (insert "%"))
		       (brace (insert "}")))
		 (let ((value (if (shell-remote-p)
				  (and (member name '("HOME" "PWD" "OLDPWD")
					       :test #'string=)
				       t)
				(si:getenv name))))
		   (when (or (eq value t)
			     (and value (string-match "^[A-Za-z]:[\\/]" value)
				  (file-directory-p value)))
		     (insert (if (eq syntax :cmd) "\\" "/")))))))
	  (completion-message :no-match))
      t)))

(defun shell-complete-file-name (words word start syntax directory)
  "ファイル名を補完する。"
  (let* ((text (shell-word-text word))
	 (split (shell-word-text-name word))
	 (path (subseq text 0 split))
	 (component (subseq text split))
	 (command (find-if #'shell-word-command words :from-end t))
	 (base nil))
    (when (and (string= path "") (string= component "~") (eq syntax :sh)
	       (not (shell-word-quoted word)))
      (insert "/")
      (return-from shell-complete-file-name t))
    (when (shell-word-variable word)
      (setq path (shell-substitute-variables path syntax)))
    (setq base (cond ((null path) nil)
		     ((string= path "") directory)
		     (t (shell-resolve-directory path directory syntax))))
    (unless base
      (return-from shell-complete-file-name (completion-message :no-match)))
    (let ((names (append (shell-list-directory
			  base (and (string/= component "")
				    (char= (char component 0) #\.)))
			 (and (string= component "..") '("../")))))
      (when (and command (not (eq command word))
		 (member (shell-word-text command)
			 '("cd" "chdir" "pushd" "rmdir" "rd") :test #'string-equal))
	(setq names (remove-if-not #'(lambda (name)
				       (char= (char name (1- (length name))) #\/))
				   names)))
      (or (shell-complete-from names component
			       (eq (third (multiple-value-list
					   (shell-split-directory base)))
				   :local)
			       word start syntax)
	  (progn
	    (shell-close-completions)
	    (completion-message :no-match))))))

(defun shell-complete ()
  "シェルのバッファで、ポイントの前の環境変数、コマンド名、ファイル名を補完する。候補が
2 つ以上あれば、一覧を表示する。"
  (interactive "*")
  (let ((start (shell-input-start)))
    (unless start
      (error "シェルが動いていません"))
    (when (< (point) start)
      (ding)
      (message "入力中の行でだけ補完できます")
      (return-from shell-complete nil))
    (protect-match-data
      (long-operation
	(let* ((syntax (shell-syntax))
	       (input (buffer-substring start (point)))
	       (words (shell-split-words input syntax))
	       (word (car (last words))))
	  (or (shell-complete-variable input word start syntax)
	      (let ((directory (shell-current-directory start syntax)))
		(or (and (shell-word-command word)
			 (= (shell-word-text-name word) 0)
			 (string/= (shell-word-text word) "")
			 (not (shell-word-variable word))
			 (not (find (char (shell-word-text word) 0) "~."))
			 (shell-complete-from
			  (shell-command-names directory (shell-word-text word) syntax)
			  (shell-word-text word) (not (shell-remote-p))
			  word start syntax))
		    (shell-complete-file-name words word start syntax directory)))))))
    (setq *this-command* 'shell-complete)
    t))
