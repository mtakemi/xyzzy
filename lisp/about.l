;;; -*- Mode: Lisp; Package: EDITOR; Encoding: utf-8 -*-
;;;
;;; This file is part of xyzzy.
;;;

(provide "about")

(in-package "editor")

(export 'about-dialog)

(let ((dialog-template nil))
  (defun about-dialog ()
    (interactive)
    (unless dialog-template
      (setq dialog-template
	    `(dialog 0 0 211 157
		     (:caption "について")
		     (:font 9 "MS UI Gothic")
		     (:control
		      (:button IDOK "おけ" #x50010001 171 7 33 14)
		      (:static nil nil #x50020003 7 7 18 20)
		      (:link xyzzy ,(concat "\001xyzzy\002 version "
					    (software-version-display-string))
		       #x50020000 34 7 123 8)
		      (:static nil "Copyright (C) 1996-2005 Tetsuya Kamei"
		       #x50020000 34 19 132 8)
		      (:link org "Copyright (C) 2012-2014 \001xyzzy Project\002"
		       #x50020000 34 28 132 8)
		      (:static nil "Copyright (C) 2026 mtakemi (xyzzy 0.2.2.253 の派生版)"
		       #x50020000 34 37 170 8)
		      (:static nil "Icon designed by Yoshinori Watanabe."
		       #x50020000 34 50 126 8)
		      (:static nil "RSA Data Security, Inc." #x50020000 34 62 83 8)
		      (:static nil "MD5 Message-Digest Algorithm." #x50020000 34 71 111 8)
		      (:listbox list nil #x50a10111 33 82 138 68)))))
    (dialog-box dialog-template
		(list (cons 'list
			    (long-operation
			      (mapcan #'(lambda (x)
					  (let ((version (archiver-dll-version x)))
					    (and version
						 (list (list (get x 'archiver-dll-file-name)
							     version)))))
				      *archiver-dll-list*))))
		'((xyzzy :url "https://github.com/mtakemi/xyzzy")
		  (org :url "https://github.com/xyzzy-022")
		  (list :column (28 10))))
    t))
