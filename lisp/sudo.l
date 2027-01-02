;;; -*- Mode: Lisp; Package: EDITOR; Encoding: utf-8 -*-
;;;
;;; This file is part of xyzzy.
;;;
;;; sudo.l --- 管理者権限が必要なファイルを、Windows の sudo を使って編集する
;;;
;;; /sudo::C:/Windows/System32/drivers/etc/hosts という名前で開くと、保存するときに
;;; sudo で管理者権限になって書き込む。Windows 11 24H2 以降で、設定の「sudo を有効にする」が
;;; オンのときに使える。sudo のモードは、既定の「新しいウィンドウ」のままでよい。
;;;
;;; - バッファは、本物のファイルを開いているのと同じ (get-buffer-file-name は C:/...)。
;;;   /sudo:: は表示用の名前 (set-buffer-display-file-name) で、これが付いているバッファを
;;;   保存するときに、*write-visited-file-hook* で書き込みを差し替える。
;;; - 管理者権限が要るのは、保存するときと、普通には読めないファイルを開くときだけ。その
;;;   ときに、Windows の確認画面 (UAC) がファイルごとに 1 回出る。バッファを閉じるか
;;;   xyzzy を終了するまで、同じファイルにはもう出ない。
;;; - 管理者権限で動くのは xyzzycli.exe (src/sudohelp.cc)。起動したときに渡したファイル
;;;   だけを読み書きし、ほかのファイルやコマンドは扱わない。中身はパイプで渡すので、
;;;   一時ファイルをすり替えられることはない。
;;; - 上書きは、作り直さずに行う (アクセス権は変わらない)。バックアップは作らない。
;;; - ファイラーと Grep には対応していない。

(provide "sudo")

(in-package "editor")

(defvar *sudo-identification* "sudo: "
  "/sudo:: で開いたバッファで、モードラインの %b (バッファ名) の前に付ける文字列。")

(defstruct sudo-connection
  file			; 読み書きするファイル (C:/...)
  process
  buffer)		; 出力を受け取るバッファ

(defvar *sudo-connections* nil)

;; sudo-save-buffer-as が保存しているファイル。表示用の名前は、保存できてから付ける
(defvar *sudo-saving-file* nil)

;;; 名前

(defun sudo-local-name (name)
  "/sudo::PATH の PATH を、正式な名前にして返す。"
  (unless (remote-file-name-match name "[^:/]+:")
    (error "~A~%/sudo:: の名前ではありません" name))
  (let ((place (subseq name (1+ (match-end 2)) (1- (match-end 0))))
	(path (subseq name (match-end 0))))
    (unless (string= place "")
      (error "~A~%場所は指定できません。/sudo::C:/... のように書いてください" name))
    (when (string= path "")
      (error "~A~%ファイル名を指定してください" name))
    (when (remote-file-name-p path)
      (error "~A~%リモートのファイルには使えません" name))
    (setq path (namestring path))
    (if (file-exist-p path)
	(truename path)
      path)))

(defun sudo-name (local)
  (concat "/sudo::" local))

(defun sudo-file-name (name)
  "/sudo::PATH の PATH を、正式な名前にして返す。ディレクトリならエラーにする。"
  (let ((local (sudo-local-name name)))
    (when (or (string-match "/$" local)
	      (file-directory-p local))
      (error "~A~%ディレクトリは開けません" (sudo-name local)))
    (when (special-file-p local)
      (error "~A~%デバイスファイルです" (sudo-name local)))
    local))

(defun sudo-buffer-file (&optional (buffer (selected-buffer)))
  "BUFFER が /sudo:: で開いたバッファなら、そのファイル (C:/...) を返す。"
  (let ((file (get-buffer-file-name buffer))
	(name (get-buffer-display-file-name buffer)))
    (and file
	 (or (and name (string-match "^/sudo::" name))
	     (and *sudo-saving-file* (string-equal file *sudo-saving-file*)))
	 file)))

;;; 接続

(defun sudo-program ()
  "sudo.exe のフルパスを返す。なければ nil。"
  ;; 32bit 版の xyzzy からは System32 が SysWOW64 に見えるので Sysnative を探す
  (dolist (dir (list (merge-pathnames "Sysnative/" (get-windows-directory))
		     (get-system-directory)))
    (let ((file (merge-pathnames "sudo.exe" dir)))
      (when (file-exist-p file)
	(return file)))))

(defun sudo-helper-program ()
  (let ((file (merge-pathnames "xyzzycli.exe" (si:system-root))))
    (unless (file-exist-p file)
      (error "~A~%が見つからないので、/sudo:: を使えません" file))
    file))

(defun sudo-command-line (file)
  "FILE を管理者権限で読み書きするプログラムを起動する、コマンドラインを返す。"
  (unless (sudo-program)
    (error "この Windows には sudo がありません。/sudo:: は Windows 11 24H2 以降で使えます"))
  (format nil "~{~A~^ ~}"
	  (mapcar #'quote-command-argument
		  (list (map-slash-to-backslash (sudo-helper-program))
			"-sudo-connect"
			(map-slash-to-backslash file)))))

(defun sudo-connection-output (conn &optional (start 0))
  (save-excursion
    (set-buffer (sudo-connection-buffer conn))
    (buffer-substring start (point-max))))

(defun sudo-connection-alive-p (conn)
  (and (not (deleted-buffer-p (sudo-connection-buffer conn)))
       (eq (process-status (sudo-connection-process conn)) :run)))

(defun sudo-wait (conn pred &optional timeout)
  "PRED が non-nil を返すまで待って、その値を返す。TIMEOUT 秒たつか、相手が終了したら nil。
C-g で中断できる。"
  (let ((start (get-internal-real-time)))
    (loop
      (do-events)
      (let ((value (funcall pred)))
	(when value
	  (return value)))
      (unless (sudo-connection-alive-p conn)
	(do-events)
	(return (funcall pred)))
      (when (and timeout
		 (> (- (get-internal-real-time) start)
		    (* timeout internal-time-units-per-second)))
	(return nil))
      (sleep-for 0.02))))

(defun sudo-close (conn)
  "接続を閉じる。管理者権限のプログラムも終了する。"
  (setq *sudo-connections* (delete conn *sudo-connections*))
  (let ((process (sudo-connection-process conn))
	(buffer (sudo-connection-buffer conn)))
    (when (and process (eq (process-status process) :run))
      ;; 確認画面を出したままでも、起動してすぐにこれを読んで終わる
      (ignore-errors (process-send-string process (format nil "QUIT~%")))
      (sudo-wait conn #'(lambda () nil) 2)
      (when (eq (process-status process) :run)
	(ignore-errors (kill-process process))))
    (when (and buffer (not (deleted-buffer-p buffer)))
      (if (eq (process-status process) :run)
	  ;; 確認画面に答えると終わる。そのあとで消す
	  (set-process-sentinel process
				#'(lambda (process)
				    (unless (deleted-buffer-p buffer)
				      (delete-buffer buffer))))
	(delete-buffer buffer)))))

(defun sudo-close-unused ()
  "開いているバッファのない接続を閉じる。"
  (let ((files (delete nil (mapcar #'sudo-buffer-file (buffer-list)))))
    (dolist (conn (copy-list *sudo-connections*))
      (unless (and (sudo-connection-alive-p conn)
		   (member (sudo-connection-file conn) files :test #'string-equal))
	(sudo-close conn)))))

(defun sudo-error-message (code)
  (case code
    ((2 3) "ファイルまたはディレクトリが見つかりません")
    (5 "管理者権限でも、アクセスが拒否されました")
    (8 "メモリが足りません")
    (32 "ほかのプログラムが使っています")
    (80 "すでに存在します")
    (112 "ディスクの空きが足りません")
    (123 "この名前のファイルは扱えません")
    (223 "ファイルが大きすぎます")
    (t (format nil "エラーが発生しました (コード ~D)" code))))

(defun sudo-connect-error (file output)
  "接続できなかったときの OUTPUT (sudo.exe のメッセージ) から、エラーにする。"
  (setq output (substitute-string output "\x1b\\][^\x1b\x07]*\\(\x1b\\\\\\|\x07\\)" ""))
  (setq output (string-trim '(#\SPC #\TAB #\LFD #\RET) output))
  (error "~A~%管理者権限になれませんでした~@[~%~%~A~]" (sudo-name file)
	 (cond ((string= output "") nil)
	       ((string-match "^NG \\([0-9]+\\)$" output)
		(sudo-error-message (parse-integer (match-string 1))))
	       (t output))))

(defun sudo-elevated-p (ready)
  (string= ready "1"))

(defun sudo-connect (file)
  "FILE を読み書きする接続を返す。なければ、ここで Windows の確認画面が出る。"
  (sudo-close-unused)
  (or (find file *sudo-connections* :key #'sudo-connection-file :test #'string-equal)
      (let ((command (sudo-command-line file))
	    (buffer (create-new-buffer " *sudo*"))
	    (conn nil)
	    (done nil))
	(save-excursion
	  (set-buffer buffer)
	  (make-local-variable 'need-not-save)
	  (setq need-not-save t)
	  (setq kept-undo-information nil))
	(unwind-protect
	    (progn
	      (setq conn (make-sudo-connection
			  :file file :buffer buffer
			  ;; xyzzyenv.exe のウィンドウも出さない
			  :process (let ((*xyzzyenv-show-flag* :hide))
				     (declare (special *xyzzyenv-show-flag*))
				     (make-process command
						   :output buffer :show :hide
						   :exec-directory (get-system-directory)
						   :incode *encoding-utf8n*
						   :outcode *encoding-utf8n*
						   :eol-code *eol-lf*))))
	      (set-process-query-on-exit-flag (sudo-connection-process conn) nil)
	      (message "Windows の確認画面で「はい」を選んでください (C-g で中断)")
	      (let ((ready (sudo-wait conn #'(lambda ()
					       (and (string-match "^READY \\([01]\\)\n"
								  (sudo-connection-output conn))
						    (match-string 1))))))
		(cond ((null ready)
		       (sudo-connect-error file (sudo-connection-output conn)))
		      ((not (sudo-elevated-p ready))
		       (sudo-connect-error file ""))))
	      (push conn *sudo-connections*)
	      (setq done t)
	      conn)
	  (unless done
	    (if conn
		(sudo-close conn)
	      (delete-buffer buffer)))))))

(defun sudo-request (conn command &optional data)
  "COMMAND と DATA を送って、答えを待つ。成功したら 0 と中身 (base64)、失敗したら
エラーコードを返す。途中でやめたときは、続きが合わなくなるので接続を閉じる。"
  (let ((buffer (sudo-connection-buffer conn))
	(process (sudo-connection-process conn))
	(read-p (string= command "READ"))
	(done nil))
    (unwind-protect
	(progn
	  (save-excursion
	    (set-buffer buffer)
	    (erase-buffer buffer))
	  (process-send-string process (format nil "~A~%~@[~A~%.~%~]" command data))
	  (let ((output (sudo-wait conn
				   #'(lambda ()
				       (save-excursion
					 (set-buffer buffer)
					 (goto-char (point-min))
					 (and (looking-at (if read-p
							      "NG [0-9]+\n\\|OK [0-9]+\n"
							    "\\(NG\\|OK\\) [0-9]+\n"))
					      (or (not read-p)
						  (looking-at "NG")
						  (progn
						    (goto-char (max (- (point-max) 3) 0))
						    (looking-at "\n\\.\n")))
					      (buffer-substring (point-min) (point-max))))))))
	    (unless output
	      (error "~A~%管理者権限のプログラムが終了しました" (sudo-name (sudo-connection-file conn))))
	    (setq done t)
	    (string-match "^\\(NG\\|OK\\) \\([0-9]+\\)\n" output)
	    (if (string= (match-string 1) "OK")
		(values 0 (and read-p
			       (subseq output (match-end 0) (- (length output) 2))))
	      (parse-integer (match-string 2)))))
      (unless done
	(sudo-close conn)))))

;;; 読み書き

(defun sudo-signal-error (file code)
  (error "~A~%~A" (sudo-name file) (sudo-error-message code)))

(defun sudo-download (file temp)
  "FILE を管理者権限で読んで TEMP に書く。なければ nil を返す。"
  (multiple-value-bind (code data)
      (sudo-request (sudo-connect file) "READ")
    (case code
      (0 (with-open-file (s temp :direction :output :if-exists :supersede
			    :encoding :binary)
	   (si:base64-decode data s))
	 t)
      ((2 3) nil)
      (t (sudo-signal-error file code)))))

(defun sudo-upload (file temp)
  "TEMP の中身を、管理者権限で FILE に書く。"
  (let* ((data (with-open-file (s temp :encoding :binary)
		 (with-output-to-string (o)
		   (si:base64-encode s o))))
	 (size (file-length temp))
	 (conn (sudo-connect file))
	 (exist (file-exist-p file))
	 (code nil))
    (flet ((send (command)
	     (message "~A に書き込んでいます..." (sudo-name file))
	     (setq code (sudo-request conn (format nil "~A ~D" command size) data))))
      (send (if exist "WRITE" "CREATE"))
      (cond ((and (not exist) (eql code 80))
	     ;; 普通の権限では見えないファイル
	     (unless (yes-or-no-p "~A~%はすでに存在します。上書きしますか?" (sudo-name file))
	       (quit))
	     (send "WRITE"))
	    ((and exist (eql code 2))
	     ;; 調べたあとに消された
	     (send "CREATE")))
      (unless (eql code 0)
	(sudo-signal-error file code))
      t)))

(defun sudo-write-buffer (file &optional encoding eol-code)
  "カレントバッファの内容全体を、管理者権限で FILE に書く。行数を返す。"
  (let ((temp (make-temp-file-name)))
    (unwind-protect
	(let ((lines (save-restriction
		       (widen)
		       (write-region (point-min) (point-max) temp nil encoding eol-code))))
	  (sudo-upload file temp)
	  lines)
      (delete-file temp :if-does-not-exist :skip))))

(defun sudo-write-visited-file (encoding eol-code)
  "*write-visited-file-hook* に入れる関数。/sudo:: のバッファなら、管理者権限で書き込む。"
  (let ((file (sudo-buffer-file)))
    (and file
	 (sudo-write-buffer file encoding eol-code))))

(add-hook '*write-visited-file-hook* 'sudo-write-visited-file)

(defun sudo-delete-buffer (buffer)
  "*delete-buffer-hook* に入れる関数。使い終わった接続を閉じる。"
  (let* ((file (sudo-buffer-file buffer))
	 (conn (and file (find file *sudo-connections*
			       :key #'sudo-connection-file :test #'string-equal))))
    (when conn
      (sudo-close conn)))
  t)

(add-hook '*delete-buffer-hook* 'sudo-delete-buffer)

;;; 開く

(defun sudo-file-state (file)
  "FILE を普通の権限で読めるなら :readable、権限がなければ :denied、なければ nil を返す。"
  (handler-case
      (progn
	(close (open file :direction :input :if-does-not-exist :error :encoding :binary))
	:readable)
    (access-denied () :denied)
    ((or file-not-found path-not-found) () nil)
    ;; ほかのエラーは、開くときに分かる
    (file-error () :readable)))

(defun sudo-setup-buffer (buffer)
  (set-buffer-display-file-name (sudo-name (get-buffer-file-name buffer))
				buffer *sudo-identification*))

(defun sudo-call-with-copy (file fn)
  "FILE を管理者権限で読んで、同じ名前の一時ファイルに写し、その名前で FN を呼ぶ。FILE が
なければ、呼ばずに nil を返す。"
  (let* ((dir (append-trail-slash (make-temp-file-name nil nil nil t)))
	 (temp (concat dir (file-namestring file))))
    (unwind-protect
	(and (sudo-download file temp)
	     (funcall fn temp))
      (delete-file temp :if-does-not-exist :skip :if-access-denied :force)
      (delete-directory dir))))

(defun sudo-find-unreadable-file (file)
  "普通の権限では読めない FILE を開いて、そのバッファを返す。FILE がなければ nil。"
  (sudo-call-with-copy
   file
   #'(lambda (temp)
       (let ((buffer (let ((*find-file-check-auto-save-file* nil))
		       (find-file-internal temp)))
	     (done nil))
	 (unwind-protect
	     (save-excursion
	       (set-buffer buffer)
	       (when (file-locked-p)
		 (unlock-file))
	       (set-buffer-file-name file)
	       (rename-buffer (file-namestring file))
	       (setq revert-buffer-function #'sudo-revert-unreadable-buffer)
	       (setq done t))
	   (unless done
	     (delete-buffer buffer)))
	 buffer))))

(defun sudo-revert-unreadable-buffer ()
  "普通の権限では読めないファイルを、読み直す。"
  (let ((file (sudo-buffer-file))
	(point (point)))
    (if (or (null file)
	    (not (eq (sudo-file-state file) :denied)))
	(revert-buffer-normal)
      (progn
	(unless (sudo-call-with-copy file #'(lambda (temp) (read-file temp) t))
	  (sudo-signal-error file 2))
	(update-visited-file-modtime)
	(set-buffer-modified-p nil)
	(goto-char point)))))

(defun sudo-find-file (name)
  "/sudo::PATH を開いて、そのバッファを返す。普通に開いているバッファがあれば、変更も
そのままで、管理者権限で保存するバッファにする。"
  (let* ((file (sudo-file-name name))
	 (buffer (or (and (null (get-file-buffer file))
			  (eq (sudo-file-state file) :denied)
			  (sudo-find-unreadable-file file))
		     (find-file-internal file))))
    (sudo-setup-buffer buffer)
    buffer))

;;; 名前を付けて保存など

(defun sudo-confirm-overwrite (file)
  (or (not (file-exist-p file))
      (yes-or-no-p "~A~%はすでに存在します。上書きしますか?" (sudo-name file))))

(defun sudo-write-file (name &optional nomsg append encoding eol-code)
  "write-file の /sudo:: 版。"
  (when append
    (error "~A~%/sudo:: のファイルへの追加には対応していません" name))
  (let ((file (sudo-file-name name)))
    (when (or nomsg (sudo-confirm-overwrite file))
      (sudo-write-buffer file encoding eol-code)
      (sudo-close-unused)
      (unless nomsg
	(message "~A に書き込みました" (sudo-name file)))
      t)))

(defun sudo-save-buffer-as (name)
  "emacs-write-file の /sudo:: 版。保存できなければ、バッファは元のファイルのままにする。"
  (let* ((file (sudo-file-name name))
	 (buffer (selected-buffer))
	 (other (get-file-buffer file))
	 (old-file (get-buffer-file-name))
	 (old-name (buffer-name buffer))
	 (old-modified (buffer-modified-p buffer))
	 (encoding (new-buffer-default-encoding))
	 (done nil))
    (when (and other (not (eq other buffer)))
      (error "~A~%は別のバッファで開いています" (sudo-name file)))
    (unless (or other (sudo-confirm-overwrite file))
      (return-from sudo-save-buffer-as nil))
    (unwind-protect
	(let ((*sudo-saving-file* file))
	  (unless other
	    (set-buffer-file-name file)
	    (rename-buffer (file-namestring file))
	    (update-visited-file-modtime))
	  (when encoding
	    (set-buffer-default-encoding encoding))
	  (set-buffer-modified-p t)
	  (setq done (save-buffer)))
      (cond (done
	     (when need-not-save
	       (kill-local-variable 'need-not-save))
	     (sudo-setup-buffer buffer))
	    (t
	     (unless other
	       (set-buffer-file-name old-file)
	       (rename-buffer old-name))
	     (set-buffer-modified-p old-modified))))
    (sudo-close-unused)
    done))

(defun sudo-call-with-local-copy (name fn)
  "insert-file と read-file が使う。"
  (let* ((file (sudo-file-name name))
	 (result nil))
    (if (eq (sudo-file-state file) :denied)
	(progn
	  (unless (sudo-call-with-copy file #'(lambda (temp)
						(setq result (funcall fn temp))
						t))
	    (sudo-signal-error file 2))
	  (sudo-close-unused)
	  result)
      (funcall fn file))))

;;; 補完

(defun sudo-complete (string type word)
  "/sudo:: のあとを、ローカルのファイル名として補完する。確認画面は出さない (普通の権限で
見えない名前は、候補にならない)。"
  (cond ((remote-file-name-match string "$")
	 ;; /sudo:
	 (let ((name (concat string ":")))
	   (values name (list name) "")))
	((not (remote-file-name-match string ":"))
	 :no-match)
	(t
	 (let ((prefix (subseq string 0 (match-end 0)))
	       (path (subseq string (match-end 0))))
	   (if (string= path "")
	       (let ((dir (default-directory)))
		 (values (concat prefix dir) (list dir) prefix))
	     (multiple-value-bind (result list list-prefix)
		 (*do-completion path type word)
	       (values (cond ((eq result path) string)
			     ((stringp result) (concat prefix result))
			     (t result))
		       list
		       (and list-prefix (concat prefix list-prefix)))))))))

(defun sudo-file-handler (operation &rest args)
  "lisp/remote.l から呼ばれて、OPERATION を実行する。"
  (let ((name (car args)))
    (case operation
      (:find-file (sudo-find-file name))
      (:write-file (apply #'sudo-write-file args))
      (:save-buffer-as (sudo-save-buffer-as name))
      (:call-with-local-copy (sudo-call-with-local-copy name (second args)))
      (:file-exist-p (and (sudo-file-state (sudo-local-name name)) t))
      (:connected-p t)
      (:expand-file-name (sudo-name (sudo-local-name name)))
      (:complete (apply #'sudo-complete args))
      (:minibuffer-directory nil)
      (t (error "/sudo:: では、この操作はまだ使えません~%C:/... の名前を使ってください")))))
