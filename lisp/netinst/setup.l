;;; -*- Mode: Lisp; Package: EDITOR; Encoding: utf-8 -*-
;;;
;;; This file is part of xyzzy.
;;;
;;; NetInstaller for xyzzy (https://github.com/torihat/ni) をもとにしている。
;;; 著作権とライセンスは LEGAL.md を参照。
;;;
; $Id: setup.l 734 2006-09-05 01:49:02Z torihat $
;
; netinst/setup.l
;
; by HATTORI Masashi

(eval-when (:compile-toplevel :load-toplevel :execute)
  (require "netinst/defs")
  (require "netinst/macro"))
(require "netinst/lib")
(require "netinst/log")
(require "netinst/http")
(require "netinst/archive")
(require "netinst/site")
(require "netinst/category")
(require "netinst/apps")
(require "netinst/install")
(require "netinst/local")

(provide "netinst/setup")

(in-package "netinst")

(defun make-data-directories ()
  (dolist (dir (list *base-directory* *data-directory* *src-directory*
		     *log-directory* *tmp-directory*))
    (handler-case
	(ensure-directory dir)
      (error (c)
	(ni-error "フォルダを作れません。~%パッケージは xyzzy のフォルダに入れるので、書き込める場所に xyzzy を置いてください。~%~%~A"
		  (si:*condition-string c))))))

(defun init ()
  (make-data-directories)
  (log-init)
  (setq *accepted-http-sites* nil)
  (install-recover)
  (load-install-data)
  (load-site-data)
  (run-hooks '*ni-init-hook*)
  )

(defun load-config ()
  (let ((lc (concat *config-file* "c")))
    (if (file-exist-p lc)
	(load lc)
      (when (file-exist-p *config-file*)
	(load *config-file*)))))

(defun frame-set ()
  (setq *pframe-old* (ed::pseudo-frame-name (selected-pseudo-frame)))
  (new-pseudo-frame *pframe-name*))

(defun frame-get ()
  (find-pseudo-frame *pframe-name*))

(defun hide ()
  (interactive)
  (let ((old (find-pseudo-frame *pframe-old*)))
    (when old
      (select-pseudo-frame old))))

(defun restore ()
  (interactive)
  (let ((frame (frame-get)))
    (if frame
	(progn
	  (select-pseudo-frame frame)
	  (when (and (not (string-match *buffer-prefix* (buffer-name (selected-buffer))))
		     (find-buffer *buffer-site*))
	    (site-window-only)))
      (user::netinstaller))))

(defun finish ()
  (interactive)
  (let ((frame (frame-get)))
    (site-window-only)
    (save-site-data)
    (log-close)
    (dolist (buf (buffer-list))
      (let ((bufname (buffer-name buf)))
	(when (string-match (concat "^" *buffer-prefix*) bufname)
	  (delete-buffer buf))))
    (when frame
      (delete-pseudo-frame frame)))
  (run-hooks '*ni-finish-hook*))

(defun user::ni-autoload ()
  "インストールしたパッケージの設定 (site-lisp/ni-autoload の下) を読み込む。読み込め
ないものがあっても、残りを読み込む。"
  (interactive)
  (unless (and (file-exist-p *autoload-directory*)
	       (file-directory-p *autoload-directory*))
    (return-from user::ni-autoload))
  (let (failed)
    (dolist (f (directory *autoload-directory*
			  :wild "*.l"
			  :absolute t
			  :file-only t
			  :recursive t))
      (let ((lc (concat f "c")))
	(handler-case
	    (if (file-exist-p lc)
		(load lc)
	      (load f))
	  (error (c)
	    (push (format nil "~A~%   ~A" f (si:*condition-string c)) failed)))))
    (when failed
      (ni-msgbox "次のファイルを読み込めませんでした。~%~%~{ ~A~%~}" (nreverse failed)))))

(defun user::ni-toggle ()
  (interactive)
  (if (equal *pframe-name*
	     (ed::pseudo-frame-name (selected-pseudo-frame)))
      (hide)
    (restore)))

(defun user::netinstaller ()
  (interactive)
  (load-config)
  (make-data-directories)
  (when (frame-get)
    (restore)
    (return-from user::netinstaller))
  (frame-set)
  (init)
  (site-window-only)
  (site-mode)
  (site-print)
  (run-hooks '*ni-start-hook*)
  )
