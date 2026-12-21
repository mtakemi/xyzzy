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

(defmacro with-process-tests-process ((var command) &body body)
  `(let ((buffer (create-new-buffer " *process-tests*"))
	 (,var nil))
     (setq *process-tests-console* "" *process-tests-output* "")
     (unwind-protect
	 (progn
	   (setq ,var (make-process ,command :output buffer :pseudo-console t
				    :show :hide))
	   (set-process-console-filter
	    ,var #'(lambda (p s) (setq *process-tests-console* (concat *process-tests-console* s))))
	   (set-process-filter
	    ,var #'(lambda (p s) (setq *process-tests-output* (concat *process-tests-output* s))))
	   ,@body)
       (when (and ,var (eq (process-status ,var) :run))
	 (kill-process ,var)
	 (process-tests--wait #'(lambda () (eq (process-status ,var) :exit))))
       (delete-buffer buffer))))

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
  (with-process-tests-process (p "cmd /c set /p x=input: <CON & call echo got:%x%")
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
