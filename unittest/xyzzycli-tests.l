;;; -*- Mode: Lisp; Package: user; Encoding: utf-8 -*-
;;; xyzzycli-tests.l
;;;
;;; xyzzycli.exe が xyzzy を起動するときのコマンドラインのテスト (src/xyzzycli.cc)。
;;;
;;; xyzzycli.exe は動いている xyzzy を探して式を送るので、普通に起動すると、使っている
;;; 人の xyzzy につながることがある。別のデスクトップで起動して、見えないようにする。
;;; 起動したものはジョブに入れておき、最後にまとめて終了させる。

(require "foreign")

(c:define-dll-entry c:void* xyzzycli-tests--create-desktop
  (c:void* c:void* c:void* c:int c:int c:void*) "user32" "CreateDesktopA")
(c:define-dll-entry c:int xyzzycli-tests--close-desktop (c:void*) "user32" "CloseDesktop")
(c:define-dll-entry c:int xyzzycli-tests--create-process
  (c:void* c:void* c:void* c:void* c:int c:int c:void* c:void* c:void* c:void*)
  "kernel32" "CreateProcessA")
(c:define-dll-entry c:void* xyzzycli-tests--create-job (c:void* c:void*)
  "kernel32" "CreateJobObjectA")
(c:define-dll-entry c:int xyzzycli-tests--assign-job (c:void* c:void*)
  "kernel32" "AssignProcessToJobObject")
(c:define-dll-entry c:int xyzzycli-tests--terminate-job (c:void* c:int)
  "kernel32" "TerminateJobObject")
(c:define-dll-entry c:int xyzzycli-tests--resume (c:void*) "kernel32" "ResumeThread")
(c:define-dll-entry c:int xyzzycli-tests--wait (c:void* c:int) "kernel32" "WaitForSingleObject")
(c:define-dll-entry c:int xyzzycli-tests--close-handle (c:void*) "kernel32" "CloseHandle")

(defconstant *xyzzycli-tests-pointer-size* #+win64 8 #-win64 4)

(defun xyzzycli-tests--pointer (chunk index)
  (let ((offset (* index *xyzzycli-tests-pointer-size*)))
    #+win64 (si:unpack-uint64 chunk offset)
    #-win64 (si:unpack-uint32 chunk offset)))

(defun xyzzycli-tests--run (command-line result directory)
  "COMMAND-LINE を、フォルダ DIRECTORY で、別のデスクトップで起動し、ファイル RESULT ができるのを待つ。
RESULT の内容を読んで返す。できなければ :no-result。"
  (let* ((name (format nil "xyzzycli-tests-~D" (get-internal-real-time)))
	 (desktop-name (si:make-string-chunk name))
	 (command (si:make-string-chunk command-line))
	 (cwd (si:make-string-chunk directory))
	 (size (* 13 *xyzzycli-tests-pointer-size*))	; STARTUPINFO (x86 では 68)
	 (startup (si:make-chunk nil 104))
	 (info (si:make-chunk nil 24))
	 (desktop (xyzzycli-tests--create-desktop desktop-name 0 0 0 #x10000000 0))
	 (job (xyzzycli-tests--create-job 0 0)))
    (when (or (zerop desktop) (zerop job))
      (error "デスクトップかジョブを作れません"))
    (si:clear-chunk startup)
    (si:pack-uint32 startup 0 #+win64 size #-win64 68)
    #+win64 (si:pack-uint64 startup 16 (si:chunk-data desktop-name))
    #-win64 (si:pack-uint32 startup 8 (si:chunk-data desktop-name))
    (unwind-protect
	(progn
	  ;; CREATE_SUSPENDED: ジョブに入れてから動かす
	  (when (zerop (xyzzycli-tests--create-process 0 command 0 0 0 4 0 cwd startup info))
	    (error "起動できません: ~A" command-line))
	  (let ((process (xyzzycli-tests--pointer info 0))
		(thread (xyzzycli-tests--pointer info 1)))
	    (xyzzycli-tests--assign-job job process)
	    (xyzzycli-tests--resume thread)
	    ;; 結果を書いたあと、xyzzycli.exe が終わるまで待つ
	    (dotimes (i 200)
	      (when (and (file-exist-p result)
			 (zerop (xyzzycli-tests--wait process 0)))
		(return))
	      (sleep-for 0.1))
	    (prog1
		(if (file-exist-p result)
		    (with-open-file (s result) (read s nil :no-result))
		  :no-result)
	      (xyzzycli-tests--terminate-job job 1)
	      (xyzzycli-tests--wait process 5000)
	      (xyzzycli-tests--close-handle thread)
	      (xyzzycli-tests--close-handle process))))
      (xyzzycli-tests--terminate-job job 1)
      (xyzzycli-tests--close-handle job)
      (xyzzycli-tests--close-desktop desktop))))

(defun xyzzycli-tests--cmd (command)
  (call-process (format nil "\"~A\" /c ~A"
			(map-slash-to-backslash
			 (merge-pathnames "System32/cmd.exe" (si:getenv "SystemRoot")))
			command)
		:show :hide :wait t))

(defun xyzzycli-tests--start (path options)
  "xyzzycli.ini の path を PATH、引数を OPTIONS にして xyzzy を起動し、起動した xyzzy の
設定のフォルダの名前を返す。OPTIONS が -config なら、引数が正しく渡ったことが分かる。起動しなければ :no-result。
PATH と OPTIONS の ~A は一時フォルダ。
一時フォルダの「a b」は、xyzzy のフォルダを指すジャンクション。a.exe は、引用符で囲まない
と先に見つかる別のプログラム。利用者の .xyzzy を読まないように、必ず -q を渡すこと。"
  (let* ((top (append-trail-slash (truename (make-temp-file-name "xcli" nil nil t))))
	 (dir (map-slash-to-backslash (remove-trail-slash top)))
	 (link (merge-pathnames "a b" top))
	 (result (merge-pathnames "result" top))
	 (files '("cli.exe" "cli.ini" "a.exe" "result")))
    (unwind-protect
	(progn
	  (create-directory (merge-pathnames "c d" top))
	  (create-directory (merge-pathnames "e" top))
	  (xyzzycli-tests--cmd (format nil "mklink /J \"~A\" \"~A\""
				       (map-slash-to-backslash link)
				       (map-slash-to-backslash
					(remove-trail-slash (si:system-root)))))
	  (copy-file (merge-pathnames "xyzzycli.exe" (si:system-root))
		     (merge-pathnames "cli.exe" top))
	  (copy-file (merge-pathnames "xyzzyenv.exe" (si:system-root))
		     (merge-pathnames "a.exe" top))
	  (with-open-file (s (merge-pathnames "cli.ini" top) :direction :output)
	    (format s "[xyzzy]~%path=~A~%multipleInstances=1~%" (format nil path dir)))
	  (let ((r (xyzzycli-tests--run
		    (format nil "\"~A\\cli.exe\" ~A -e \"~A\"" dir (format nil options dir)
			    (substitute-string
			     (format nil "(with-open-file (s ~S :direction :output) (format s \"~~S\" (user-config-path)))"
				     result)
			     "\"" "\\\\\""))
		    result dir)))
	    (if (stringp r)
		(if (eql (string-not-equal top r) (length top))
		    (subseq r (length top))
		  r)
	      r)))
      ;; 「a b」の先は本物のフォルダなので、中をたどらずにリンクだけを消す
      (xyzzycli-tests--cmd (format nil "rmdir \"~A\"" (map-slash-to-backslash link)))
      (dolist (f files)
	(delete-file (merge-pathnames f top) :if-does-not-exist :skip :if-access-denied :force))
      (unless (file-exist-p link)
	(dolist (f (directory top :absolute t :recursive t :file-only t))
	  (delete-file f))
	(dolist (d (sort (directory top :absolute t :recursive t :directory-only t)
			 #'> :key #'length))
	  (delete-directory d))
	;; 終了させた xyzzy が、カレントディレクトリを放すまで待つ
	(dotimes (i 50)
	  (when (ignore-errors (delete-directory top))
	    (return))
	  (sleep-for 0.1))))))

(deftest xyzzycli-program-name-with-space ()
  "空白を含むフォルダの xyzzy を起動する (途中までの名前の a.exe を起動しない)"
  (xyzzycli-tests--start "~A\\a b\\xyzzy.exe" "-config \"~A\\e\" -q")
  => "e/")

(deftest xyzzycli-options-with-space ()
  "空白を含むオプションの値を、1 つの引数のまま渡す (末尾の \\ は引用符の前で 2 つになる)"
  (xyzzycli-tests--start "~A\\a b\\xyzzy.exe" "-config \"~A\\c d\\\\\" -q")
  => "c d/")

(deftest xyzzycli-options-after-program-name ()
  "xyzzycli.ini の path には、名前に続けてオプションも書ける (e は一時フォルダからの相対パス)"
  (xyzzycli-tests--start "~A\\a b\\xyzzy.exe -config e -q" "")
  => "e/")
