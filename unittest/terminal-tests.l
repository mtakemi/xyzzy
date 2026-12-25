;;; -*- Mode: Lisp; Package: user; Encoding: utf-8 -*-
;;; terminal-tests.l
;;;
;;; lisp/terminal.l (M-x open-terminal) のテスト。端末は開かず、起動する
;;; コマンドラインを確かめる。

(require "terminal")

(defmacro with-terminal-tests-programs ((&key wt) &body body)
  `(with-fake-functions ((ed::wsl-program () "wsl.exe")
			 (ed::terminal-windows-terminal () ,wt))
     ,@body))

(deftest terminal-command-wsl ()
  (with-terminal-tests-programs ()
    (ed::terminal-wsl-command "//wsl$/Ubuntu/home/me/"))
  => ("wsl.exe" "-d" "Ubuntu" "--cd" "/home/me/"))

(deftest terminal-command-line ()
  "wt.exe には ; を \\; にして渡す。\" を含むなら wt.exe を使わない"
  (list (with-terminal-tests-programs (:wt "wt.exe")
	  (list (ed::terminal-command-line '("ssh" "a; b") nil)
		(ed::terminal-command-line nil "C:\\a;b c")
		(ed::terminal-command-line '("ssh" "a\"b") nil)))
	(with-terminal-tests-programs ()
	  (list (ed::terminal-command-line '("ssh" "a; b") nil)
		(ed::terminal-command-line nil "C:\\"))))
  => (("wt.exe new-tab ssh \"a\\; b\"" "wt.exe new-tab -d \"C:\\a\\;b c\"" "ssh \"a\\\"b\"")
      ("ssh \"a; b\"" nil)))

(deftest terminal-command-line-unicode ()
  "Shift_JIS にない文字は ? になって別の場所を指すので、エラーにする"
  (ed::terminal-command-line (list "ssh" (string (unicode-char #xd55c))) nil)
  !! simple-error)

(deftest terminal-local-directory ()
  (mapcar #'ed::terminal-local-directory '("C:/" "C:/Program Files/" "//server/share/x/"))
  => ("C:\\" "C:\\Program Files" "\\\\server\\share\\x"))

(deftest open-terminal ()
  "WSL のディレクトリでは WSL の、前置引数を付ければローカルの端末を開く"
  (let ((calls nil) (dir "//wsl.localhost/Ubuntu/etc/"))
    (with-terminal-tests-programs (:wt "wt.exe")
      (with-fake-functions ((default-directory (&optional buffer) dir)
			    (call-process (command &rest args) (push command calls)))
	(with-temp-buffer
	  (open-terminal)
	  (open-terminal t)
	  (setq dir "C:/x/")
	  (open-terminal))))
    (nreverse calls))
  => ("wt.exe new-tab wsl.exe -d Ubuntu --cd /etc/"
      "wt.exe new-tab -d \\\\wsl.localhost\\Ubuntu\\etc"
      "wt.exe new-tab -d C:\\x"))
