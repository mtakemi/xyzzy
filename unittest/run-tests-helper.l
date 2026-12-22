(let ((dir (if *load-pathname*
               (directory-namestring *load-pathname*)
             "."))
      (tests)
      (batch-p nil))
  (load-file (merge-pathnames "simple-test.l" dir))

  ;; --batch mode (used by `run-tests.bat -batch'):
  ;; write the test results to the file named by the environment variable
  ;; XYZZY_TEST_REPORT and exit xyzzy with status
  ;;   0: all tests passed, 1: some tests failed, 2: error while running tests.

  (defun batch-write-report (contents)
    (let ((file (si:getenv "XYZZY_TEST_REPORT")))
      (when file
        (if (bufferp contents)
            (save-excursion
              (set-buffer contents)
              (write-region (point-min) (point-max) file))
          (with-open-file (s file :direction :output :if-exists :supersede)
            (princ contents s))))))

  (defun batch-exit (exit-code)
    ;; Avoid "modified buffers exist" / "processes running" prompts on exit.
    (dolist (buffer (buffer-list))
      (let ((proc (buffer-process buffer)))
        (when (and proc (eq (process-status proc) :run))
          (kill-process proc)))
      (set-buffer-modified-p nil buffer))
    (setq *query-kill-xyzzy-hook* nil)
    (kill-xyzzy exit-code))

  (defun batch-finish (buffer pass fail)
    (batch-write-report buffer)
    (batch-exit (if (zerop fail) 0 1)))

  (defun run-tests-from-command-line ()
    (let ((*error-on-overwriting-test* t))
      (if tests
          (dolist (test (reverse tests))
            (load-test-file test))
        (dolist (test (sort (directory dir :absolute t :recursive t :wild "*-tests.l")
                            #'string-lessp))
          (load-test-file test))))
    ;(test-changes)
    (run-all-tests))

  ;; Returns non-nil when ARG is consumed (see *process-command-line-hook*).
  (defun process-command-line (arg)
    (cond ((string= "--batch" arg)
           (setq batch-p t)
           (add-hook '*run-tests-finish-hook* 'batch-finish))
          ((string= "--run-all-tests" arg)
           (if batch-p
               (handler-case
                   (run-tests-from-command-line)
                 (error (c)
                   (batch-write-report (format nil "Error: ~A~%" (si:*condition-string c)))
                   (batch-exit 2))
                 (quit (c)
                   (batch-write-report (format nil "Error: quit~%"))
                   (batch-exit 2)))
             (run-tests-from-command-line)))
          (t
           (push (merge-pathnames arg *command-line-args-base-directory*)
                 tests)))
    t)

  (add-hook '*process-command-line-hook* 'process-command-line)
  (setq si:*command-line-args* (append si:*command-line-args* (list "--run-all-tests")))
  )
