;;; -*- Mode: Lisp; Package: user; Encoding: utf-8 -*-
;;; process-tests.l
;;;
;;; make-process の :pseudo-console (src/process.cc)。標準入出力はパイプのまま、
;;; プロセスのコンソールを疑似コンソール (ConPTY) にする。コンソールへの出力は
;;; set-process-console-filter の関数に渡り、process-send-console-string で
;;; コンソールに入力できる。

(defvar *process-tests-console* "")
(defvar *process-tests-output* "")

(defun process-tests--wait (pred &optional (timeout 10))
  (let ((end (+ (get-internal-real-time) (* timeout internal-time-units-per-second))))
    (loop
      (do-events)
      (when (funcall pred)
	(return t))
      (when (> (get-internal-real-time) end)
	(return nil))
      (sleep-for 0.02))))

(defmacro with-process-tests-process ((var command &optional (pseudo-console t)) &body body)
  `(let ((buffer (create-new-buffer " *process-tests*"))
	 (,var nil))
     (setq *process-tests-console* "" *process-tests-output* "")
     (unwind-protect
	 (progn
	   (setq ,var (make-process ,command :output buffer
				    :pseudo-console ,pseudo-console :show :hide
				    :outcode *encoding-utf8n*))
	   (set-process-console-filter
	    ,var #'(lambda (p s) (setq *process-tests-console* (concat *process-tests-console* s))))
	   (set-process-filter
	    ,var #'(lambda (p s) (setq *process-tests-output* (concat *process-tests-output* s))))
	   ,@body)
       (when (and ,var (eq (process-status ,var) :run))
	 (kill-process ,var)
	 (process-tests--wait #'(lambda () (eq (process-status ,var) :exit))))
       (delete-buffer buffer))))

(defun process-tests--cmd-932 (command)
  "cmd.exe で COMMAND を実行するコマンドライン。cmd は、起動したときのコンソールの
コードページで出力するので、英語版の Windows (437) でも日本語が ? にならないように、
932 にしてから起動する。"
  (concat "cmd /c chcp 932 >nul & cmd /c \"" command "\""))

(deftest pseudo-console-output-is-separated ()
  "標準出力はプロセスのフィルタに、コンソールへの出力はコンソールのフィルタに渡る"
  (with-process-tests-process (p "cmd /c echo to-stdout& echo to-console>CON")
    (values (process-tests--wait #'(lambda () (eq (process-status p) :exit)))
	    (process-exit-code p)
	    *process-tests-output*
	    (and (string-match "to-console" *process-tests-console*) t)
	    (and (string-match "to-stdout" *process-tests-console*) t)))
  => t
  => 0
  => "to-stdout\n"
  => t
  => nil)

(deftest pseudo-console-send-console-string ()
  "process-send-console-string はコンソールからの入力になる (標準入力ではない)。
set /p のプロンプトは標準出力に出る"
  (with-process-tests-process (p (process-tests--cmd-932 "set /p x=input: <CON & call echo got:%x%"))
    (values (process-tests--wait #'(lambda () (string-match "input:" *process-tests-output*)))
	    (process-send-console-string p "日本語 abc\r")
	    (process-tests--wait #'(lambda () (eq (process-status p) :exit)))
	    (and (string-match "got:日本語 abc\n$" *process-tests-output*) t)))
  => t
  => t
  => t
  => t)

(deftest pseudo-console-filter-and-normal-process ()
  "疑似コンソールで起動していないプロセスでは何もしない"
  (let ((buffer (create-new-buffer " *process-tests*"))
	(p nil))
    (unwind-protect
	(progn
	  (setq p (make-process "cmd /c exit 3" :output buffer :show :hide))
	  (values (set-process-console-filter p #'identity)
		  (process-console-filter p)
		  (process-send-console-string p "x")
		  (process-tests--wait #'(lambda () (eq (process-status p) :exit)))
		  (process-exit-code p)))
      (delete-buffer buffer)))
  => nil
  => nil
  => nil
  => t
  => 3)

;;; 終了するときの確認

(deftest process-query-on-exit-flag ()
  "既定では確認する。終了したプロセスでは nil"
  (let* ((buffer (create-new-buffer " *process-tests*"))
	 (process (make-process "cmd.exe /k" :output buffer :show :hide)))
    (unwind-protect
	(list (process-query-on-exit-flag process)
	      (set-process-query-on-exit-flag process nil)
	      (process-query-on-exit-flag process)
	      (progn (set-process-query-on-exit-flag process t)
		(process-query-on-exit-flag process))
	      (progn
		(process-send-string process "exit\r\n")
		(process-tests--wait #'(lambda () (not (eq (process-status process) :run))))
		(process-query-on-exit-flag process)))
      (process-tests--wait #'(lambda () (not (eq (process-status process) :run))) 1)
      (delete-buffer buffer)))
  => (t nil nil t nil))

(deftest kill-xyzzy-query-subprocesses ()
  "確認には動いているものの名前を出す。フラグが nil のものは確認しない"
  (let* ((dir (append-trail-slash (make-temp-file-name "prq" nil nil t)))
	 (script (concat dir "a.l"))
	 (log (concat dir "dialog.txt")))
    (flet ((run (flag)
	     (delete-file log :if-does-not-exist :skip)
	     (with-open-file (s script :direction :output :if-exists :supersede
				:if-does-not-exist :create)
	       ;; 確認に「いいえ」と答えたことになれば、終了せずに次に進む
	       ;; cmd.exe の起動が終わる (プロンプトを出す) 前に終了すると、Windows が
	       ;; 0xc0000142 のエラーのダイアログを出すので、出力があるまで待つ
	       (format s "(let* ((b (create-new-buffer \"*quit-test*\"))
       (p (make-process \"cmd.exe /k\" :output b :show :hide)))
  (dotimes (i 200)
    (when (plusp (buffer-size b)) (return))
    (sleep-for 0.05)
    (do-events))
  ;; 出力で変更されたバッファの保存を確認されないようにする
  (with-set-buffer (save-excursion (set-buffer b) (make-local-variable (quote need-not-save)) (setq need-not-save t)))
  (set-process-query-on-exit-flag p ~S)
  (kill-xyzzy 3)
  (set-process-query-on-exit-flag p nil)
  (kill-xyzzy 4))~%" flag))
	     (list (call-process (format nil "\"~A\" -config \"~A\" -q -l \"~A\""
					 (merge-pathnames "xyzzy.exe" (si:system-root))
					 (remove-trail-slash dir) script)
				 :environ (list (cons "XYZZY_DIALOG_LOG" log))
				 :show :minimize :wait t)
		   (and (file-exist-p log)
			(with-open-file (s log)
			  (let ((text "") line)
			    (while (setq line (read-line s nil))
			      (setq text (concat text line)))
			    (and (string-match "\\*quit-test\\*  (cmd.exe /k)" text) t)))))))
      (unwind-protect
	  (list (run t) (run nil))
	(dolist (f (directory dir :absolute t :recursive t :file-only t))
	  (delete-file f :if-access-denied :force))
	(delete-directory dir))))
  => ((4 t) (3 nil)))

(deftest pseudo-console-input ()
  ":pseudo-console :input なら標準入力もコンソールになり、process-send-string で
送った文字列もコンソールからの入力になる。標準出力はパイプのまま"
  (with-process-tests-process (p (process-tests--cmd-932 "set /p x=input: & call echo got:%x%") :input)
    (values (process-tests--wait #'(lambda () (string-match "input:" *process-tests-output*)))
	    (process-send-string p "日本語 abc\r")
	    (process-tests--wait #'(lambda () (eq (process-status p) :exit)))
	    (and (string-match "got:日本語 abc\n$" *process-tests-output*) t)
	    (and (string-match "got:" *process-tests-console*) t)))
  => t
  => t
  => t
  => t
  => nil)
