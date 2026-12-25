;;; -*- Mode: Lisp; Package: user; Encoding: utf-8 -*-
;;; program-search-tests.l
;;;
;;; xyzzy が自分で使う外部プログラムを、カレントディレクトリから起動しないこと
;;; (lisp/process.l の find-program / resolve-command)。

(defmacro with-program-tests-directory ((dir &rest files) &body body)
  "FILES (System32 のプログラム 名前) を置いたフォルダを作り、そこをカレント
ディレクトリにして BODY を実行する。環境変数による防止は外しておく。"
  `(let ((,dir (append-trail-slash (make-temp-file-name "prg" nil nil t)))
	 (env (si:getenv "NoDefaultCurrentDirectoryInExePath"))
	 (buffer (create-new-buffer "*program-tests*")))
     (unwind-protect
	 (save-excursion
	   (exclude-current-directory-from-program-search nil)
	   (dolist (f ',files)
	     (copy-file (merge-pathnames (car f) (get-system-directory))
			(concat ,dir (second f))))
	   (set-buffer buffer)
	   (set-default-directory ,dir)
	   ,@body)
       (si:putenv "NoDefaultCurrentDirectoryInExePath" env)
       (delete-buffer buffer)
       (dolist (f (directory ,dir :absolute t :file-only t))
	 (delete-file f :if-access-denied :force))
       (delete-directory ,dir))))

(defun program-tests--run (command)
  "COMMAND の出力の 1 行目を返す。起動できなければ :error。"
  (let ((out (make-temp-file-name)))
    (unwind-protect
	(handler-case
	    (progn
	      (call-process command :output out :wait t :show :hide)
	      (with-open-file (s out) (values (read-line s nil))))
	  (error () :error))
      (delete-file out :if-does-not-exist :skip))))

(deftest find-program ()
  "カレントディレクトリは探さない。拡張子は省ける"
  (with-program-tests-directory (dir ("hostname.exe" "xyzzy-test-only.exe")
				     ("whoami.exe" "hostname.exe"))
    (let ((real (merge-pathnames "hostname.exe" (get-system-directory))))
      (list (string-equal (ed::find-program "hostname") real)
	    (string-equal (ed::find-program "hostname.exe") real)
	    (ed::find-program "xyzzy-test-only")
	    (ed::find-program "xyzzy-test-none"))))
  => (t t nil nil))

(deftest program-search-directories-are-absolute ()
  "PATH の . や空の要素は使わない"
  (with-fake-functions ((si:getenv (name) ".;;bin;C:/tools;\"D:\\a b\\\";\\\\sv\\share;C:rel"))
    (nthcdr 3 (ed::program-search-directories)))
  => ("C:/tools" "D:\\a b\\" "\\\\sv\\share"))

(deftest resolve-command ()
  "名前だけのときに、フルパスにする"
  (let ((ed::*shell* "cmd.exe")
	(file "C:/bin/foo.exe"))
    (declare (special ed::*shell*))
    (with-fake-functions ((ed::find-program (name) (and (string= name "foo") file)))
      (values
       (list (ed::resolve-command "foo")
	     (ed::resolve-command "foo -E \"a b\"")
	     (ed::resolve-command "foo|bar")
	     (ed::resolve-command "bar x")
	     (ed::resolve-command ".\\foo x")
	     (ed::resolve-command "C:/x/foo x")
	     (ed::resolve-command "\"foo\" x"))
       (progn
	 (setq file "C:/Program Files/foo.exe")
	 (list (ed::resolve-command "foo -x")
	       (ed::resolve-command "foo -x" t)
	       (let ((ed::*shell* "C:/cygwin/bin/bash.exe"))
		 (declare (special ed::*shell*))
		 (ed::resolve-command "foo -x" t)))))))
  => ("C:\\bin\\foo.exe" "C:\\bin\\foo.exe -E \"a b\"" "C:\\bin\\foo.exe|bar"
      "bar x" ".\\foo x" "C:/x/foo x" "\"foo\" x")
  => ("\"C:\\Program Files\\foo.exe\" -x" "@\"C:\\Program Files\\foo.exe\" -x"
      "\"C:\\Program Files\\foo.exe\" -x"))

(deftest resolve-command-only-in-current-directory ()
  "カレントディレクトリにしかなければ、実行せずにエラーにする"
  (with-program-tests-directory (dir ("hostname.exe" "xyzzy-test-only.exe"))
    (ed::resolve-command "xyzzy-test-only -x"))
  !! error)

(deftest shell-is-not-run-from-current-directory ()
  "カレントディレクトリに cmd.exe があっても、本物のシェルを使う"
  (with-program-tests-directory (dir ("hostname.exe" "cmd.exe"))
    (program-tests--run (ed::shell-command-line "echo from-real-shell" dir)))
  => "from-real-shell")

(deftest shell-command-with-space-in-path ()
  "空白を含むフォルダのプログラムと、引用符を含む引数を、シェル経由で使える"
  (with-program-tests-directory (dir ("findstr.exe" "a b.exe"))
    (with-open-file (s (concat dir "x y.txt") :direction :output)
      (format s "abc~%def~%"))
    (with-fake-functions ((ed::find-program (name)
			    (if (string= name "foo")
				(concat dir "a b.exe")
			      (merge-pathnames "cmd.exe" (get-system-directory)))))
      (program-tests--run
       (ed::shell-command-line
	(format nil "~A \"def\" \"~Ax y.txt\"" (ed::resolve-command "foo" t)
		(map-slash-to-backslash dir))
	dir))))
  => "def")

(deftest exclude-current-directory-from-program-search ()
  "設定すると、名前だけで起動したときにカレントディレクトリを探さない"
  (with-program-tests-directory (dir ("hostname.exe" "xyzzy-test-only.exe"))
    (let ((name (program-tests--run (merge-pathnames "hostname.exe" (get-system-directory)))))
      (list (equal (program-tests--run "xyzzy-test-only") name)
	    (progn
	      (exclude-current-directory-from-program-search)
	      (program-tests--run "xyzzy-test-only"))
	    ;; 場所を書けば起動できる
	    (equal (program-tests--run (concat "\"" (map-slash-to-backslash dir)
					       "xyzzy-test-only.exe\""))
		   name)
	    (progn
	      (exclude-current-directory-from-program-search nil)
	      (equal (program-tests--run "xyzzy-test-only") name)))))
  => (t :error t t))

(deftest hide-ifdef-options-are-confirmed ()
  "フォルダにある .hide-if の中身は、初めて使うときに確かめる"
  (progn
    (require "hideif")
    (with-program-tests-directory (dir)
      (let ((ed::*hide-ifdef-confirmed-options* nil)
	    (answer nil)
	    (asked 0))
	(flet ((write-options (string)
		 (with-open-file (s (concat dir ".hide-if") :direction :output
				    :if-exists :supersede :if-does-not-exist :create)
		   (princ string s)))
	       (read-options ()
		 (handler-case (ed::hide-ifdef-read-option)
		   (quit () :quit))))
	  (with-fake-functions ((ed::yes-or-no-p (&rest args) (incf asked) answer))
	    (write-options "-DX\n& evil")
	    (list (read-options)
		  (progn (setq answer t) (read-options))
		  (read-options)
		  asked
		  (progn (write-options "") (read-options))
		  asked))))))
  => (:quit "-DX & evil" "-DX & evil" 2 "" 2))
