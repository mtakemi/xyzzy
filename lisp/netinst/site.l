;;; -*- Mode: Lisp; Package: EDITOR; Encoding: utf-8 -*-
;;;
;;; This file is part of xyzzy.
;;;
;;; NetInstaller for xyzzy (https://github.com/torihat/ni) をもとにしている。
;;; 著作権とライセンスは LEGAL.md を参照。
;;;
; $Id: site.l 752 2007-11-20 12:40:08Z torihat $
;
; netinst/site.l
;
; by HATTORI Masashi

(eval-when (:compile-toplevel :load-toplevel :execute)
  (require "netinst/defs")
  (require "netinst/macro"))
(require "netinst/lib")
(require "netinst/local")
(require "netinst/apps")
(require "netinst/category")

(provide "netinst/site")

(in-package "netinst")

(unless *site-map*
  (setq *site-map* (make-sparse-keymap))
  (define-key *site-map* #\RET 'site-apps-open)
  (define-key *site-map* #\SPC 'site-apps-open)
  (define-key *site-map* #\Right 'site-apps-open)
  (define-key *site-map* #\c 'category-show)
  (define-key *site-map* #\r 'site-update-current)
  (define-key *site-map* #\R 'site-update-all)
  (define-key *site-map* #\a 'site-add)
  (define-key *site-map* #\d 'site-del)
  (define-key *site-map* #\C-k 'site-cut)
  (define-key *site-map* #\C-y 'site-paste)
  (define-key *site-map* #\o 'site-open-in-browser)
  (define-key *site-map* #\q 'finish)
)

(defun site-mode ()
  (setq need-not-save t)
  (setq buffer-read-only t)
  (setq kept-undo-information nil)
  (setq auto-save nil)
  (set-local-window-flags (selected-buffer)
			  *window-flag-line-number* nil)
  (set-local-window-flags (selected-buffer)
			  *window-flag-newline* nil)
  (set-local-window-flags (selected-buffer)
			  *window-flag-eof* nil)
  (set-local-window-flags (selected-buffer)
			  *window-flag-cursor-line* t)
  (set-local-window-flags (selected-buffer)
			  *window-flag-vscroll-bar* nil)
  (set-local-window-flags (selected-buffer)
			  *window-flag-ruler* nil)
  (set-local-window-flags (selected-buffer)
			  *window-flag-just-inverse* t)
  (set-buffer-fold-width nil)
  (make-local-variable 'mode-line-format)
  (make-local-variable 'title-bar-format)
  (site-mode-line)
  (use-keymap *site-map*)
  (run-hooks '*ni-site-mode-hook*)
  )

(defun window-split ()
  (split-window-vertically *site-window-width*)
  (setq *window-site* (selected-window))
  (other-window 1)
  (setq *window-apps* (selected-window)))

(defun site-window-split ()
  (site-window-only)
  (window-split))

(defun site-window-only ()
  (interactive)
  (set-buffer-site)
  (delete-other-windows))

(defun set-buffer-site ()
  (set-buffer (get-buffer-create *buffer-site*)))

(defun site-mode-line ()
  (setq mode-line-format (format nil "%b"))
  (setq title-bar-format (format nil "%b")))

(defun site-mode-line-update ()
  (save-excursion
    (set-buffer-site)
    (site-mode-line)))

(defun site-data-file (site)
  (merge-pathnames (concat (url-to-filename (site-src site))) *data-directory*))

(defun get-site-data (site &optional force)
  "SITE の一覧を取得する。サイトの一覧として読めることを確かめてから、前の一覧と
置き換える。ローカルのファイルなら何もしない。"
  (let ((src (site-src site))
	(file (site-data-file site)))
    (when (url-http-p src)
      (let ((new (concat file ".new")))
	(unwind-protect
	    (progn
	      (when (and (not force) (file-exist-p file))
		(copy-file file new :if-exists :overwrite))
	      (when (let ((*http-max-response-size* *site-data-max-size*))
		      (http-get-to-file src new force))
		(read-site-data-file new)
		(rename-file new file :if-exists :overwrite)))
	  (delete-file new :if-does-not-exist :skip))))))

(defvar *site-data-max-size* (* 4 1024 1024)
  "サイトの一覧の大きさの上限 (バイト)。")

(defun read-site-data-file (file)
  "サイトの一覧 FILE を読む。一覧でなければエラーにする。"
  (when (> (file-length file) *site-data-max-size*)
    (ni-error "パッケージの一覧が大きすぎます (~D バイトまで): ~A" *site-data-max-size* file))
  (or (normalize-site (handler-case
			  (data-read-from-file file)
			(error (c)
			  (ni-error "パッケージの一覧ではありません: ~A~%~A"
				    file (si:*condition-string c)))))
      (ni-error "パッケージの一覧ではありません: ~A" file)))

(defun load-site-data-file (site)
  (let ((file (site-data-file site)))
    (when (file-exist-p file)
      (read-site-data-file file))))

(defun load-site-data ()
  (let (sites-temp sites)
    (when (file-exist-p *install-site-file*)
      (setq sites-temp
	    (delete nil (mapcar #'normalize-site
				(data-read-from-file *install-site-file*)))))
    (setq *app-data* nil)
    (dolist (site sites-temp)
      (when (site-src site)
	;; 一覧を読めなければ、前に読んだものを使う (登録を消さない)
	(let ((data (handler-case
			(load-site-data-file site)
		      (error (c)
			(ni-msgbox "~A を読めませんでした。~%~%~A"
				   (or (site-name site) (site-src site))
				   (si:*condition-string c))
			nil))))
	  (setq data (set-site-data "src" (site-src site) (or data site)))
	  (unless (site-name data)
	    (setq data (set-site-data "name" (site-src site) data)))
	  (push data sites)
	  (dolist (app (site-apps data))
	    (push (app-data-add-site app data) *app-data*)))))
    (setq *app-data*
	  (sort *app-data* #'app-newer-p))
    (setq *site-data* (reverse sites))
    (install-data-add-site-src *site-data*)
    (category-parse)
    (save-site-data)))

(defun save-site-data ()
  (data-write-to-file *install-site-file* *site-data*))

(defun site-print ()
  (modify-read-only-buffer
   (erase-buffer (selected-buffer))
   (clear-all-text-attributes)
   (apply #'set-text-attribute
	  (point)
	  (progn
	    (insert (format nil "ALL Sites (~D)~%" (length *app-data*)))
	    (point))
	  'sites
	  *attribute-site-all*)
   (dolist (site *site-data*)
     (let ((name (site-name site)))
       (apply #'set-text-attribute
	      (point)
	      (progn
		(insert (format nil " ~A (~D)~%" name (length (site-apps site))))
		(point))
	      'site
	      *attribute-site*)))
   (goto-char (point-min)))
  (run-hooks '*ni-site-print-hook*))

(defvar *site-line-diff* 2)

(defun site-line-to-number (line-number)
  (- line-number *site-line-diff*))

(defun site-number-to-line (pos)
  (+ pos *site-line-diff*))

(defun site-current ()
  (let ((num (current-line-number)))
    (cond ((= 1 num)
	   nil)
	  ((< 1 num)
	   (nth (site-line-to-number num) *site-data*))
	  (t
	   nil))))

(defun site-delete (pos)
  (let ((len (length *site-data*))
	temp)
    (when (<= len pos)
      (return-from site-delete))
    (dotimes (i len)
      (unless (= i pos)
	(push (nth i *site-data*) temp)))
    (setq *site-data* (nreverse temp))
    (save-site-data)))

(defun delete-site-file (site)
  (let ((file (site-data-file site)))
    ;; ローカルのファイルは、利用者が作ったものなので消さない
    (when (and (url-http-p (site-src site))
	       (file-exist-p file)
	       (yes-or-no-p "取得したファイルを削除しますか？"))
      (delete-file file))))

(defun site-insert (site &optional pos)
  (let ((len (length *site-data*))
	temp)
    (setq pos (if pos
		  (min pos len)
		len))
    (dotimes (i len)
      (when (= i pos)
	(push site temp))
      (push (nth i *site-data*) temp))
    (when (= pos len)
      (push site temp))
    (setq *site-data* (nreverse temp))
    (save-site-data)))

(defun site-create (src)
  (let ((site (create-site-data)))
    (push (cons "src" src) site)
    site))

(defvar *site-temp-buffer-suffix* "TEMPORARY")

(defun set-site-data (key val site)
  (cons (cons key val)
	(remove key site :key #'car :test #'equal)))

(defun site-exist-p (src)
  (find-if #'(lambda (x)
	       (equal src (site-src x)))
	   *site-data*))

(defun site-add (src)
  (interactive "sURL: ")
  (let* ((src (string-trim " \t" src))
	 (src (if (url-http-p src) src (map-backslash-to-slash src)))
	 (temp (site-create src))
	 (num (current-line-number))
	 (pos (site-line-to-number num)))
    (when (site-exist-p src)
      (ni-error "すでに存在します: ~A" src))
    (when (and (url-http-p src)
	       (not (url-https-p src))
	       (not (yes-or-no-p "https ではないので、一覧やパッケージが途中で書き換えられても分かりません。~%パッケージは、パソコンで何でもできるプログラムです。~%~%~A~%~%このサイトを登録しますか？"
				 src)))
      (return-from site-add nil))
    (get-site-data temp t)
    (let ((site (load-site-data-file temp)))
      (unless site
	(ni-error "データを取得できません。"))
      (site-insert (set-site-data "src" src site) (max pos 0))
      (load-site-data)
      (site-print))
    (goto-line num)))

(defun site-del ()
  (interactive)
  (let ((num (current-line-number))
	(pos (site-line-to-number (current-line-number)))
	(site (site-current)))
    (when site
      (unless (yes-or-no-p "サイトの登録を削除しますか？: ~A" (site-name site))
	(return-from site-del))
      (site-delete pos)
      (delete-site-file site)
      (load-site-data)
      (site-print)
      (goto-line num))))

(defun clipboard-push (site)
  (push site *site-clipboard*))

(defun clipboard-pop ()
  (pop *site-clipboard*))

(defun site-cut ()
  (interactive)
  (let* ((num (current-line-number))
	 (pos (site-line-to-number num))
	 (site (site-current)))
    (when site
      (site-delete pos)
      (clipboard-push site)
      (load-site-data)
      (site-print)
      (goto-line num))))

(defun site-paste ()
  (interactive)
  (let* ((num (current-line-number))
	 (pos (site-line-to-number num))
	 (site (clipboard-pop)))
    (when site
      (site-insert site pos)
      (load-site-data)
      (site-print)
      (goto-line num))))

(defun site-update-current ()
  (interactive)
  (let ((num (current-line-number))
	(site (site-current)))
    (unless site
      (return-from site-update-current))
    (reverse-line)
    (refresh-screen)
    (site-update-data site)
    (clear-reverse-region)
    (load-site-data)
    (site-print)
    (goto-line num)
    (site-apps-open)))

(defun site-update-all ()
  (interactive)
  (let (errors)
    (dotimes (i (length *site-data*))
      (let ((line (site-number-to-line i))
	    (site (nth i *site-data*)))
	(goto-line line)
	(reverse-line)
	(refresh-screen)
	(handler-case
	    (site-update-data site)
	  (error (c)
	    (push (format nil "Error: ~S:~%~A"
			  (site-name site)
			  (si:*condition-string c))
		  errors)))
	(do-events)))
    (clear-reverse-region)
    (load-site-data)
    (site-print)
    (goto-line 1)
    (if errors
	(ni-error "~{~A~%~}" (reverse errors))
      (site-apps-open))
    ))

(defun site-update-data (site)
  (get-site-data site t)
  (let ((new (load-site-data-file site)))
    (when (and new
	       (site-name new)
	       (not (equal (site-name site) (site-name new))))
      (modify-installed-site-name site new))
    t))

(defun site-apps-open ()
  (interactive)
  (let* ((site (site-current))
	 (apps (if site
		   (apps-of-site site)
		 *app-data*)))
    (site-window-split)
    (apps-open apps)
    (goto-line 1))
  (run-hooks '*ni-site-apps-open-hook*))

(defun apps-of-site (site)
  (sort (mapcar #'(lambda (x)
		    (app-data-add-site x site))
		(site-apps site))
	#'app-newer-p))

(defun app-data-add-site (app site)
  "一覧の APP に、省略された項目を SITE などから補ったものを返す。"
  ;; どのサイトのものかは、一覧に書かれていても使わない (ほかのサイトを名乗れる)
  (setq app (list* (cons "site" (site-name site))
		   (cons "site-src" (site-src site))
		   (remove-if #'(lambda (x) (member (car x) '("site" "site-src") :test #'equal))
			      app)))
  (unless (app-author app)
    (push (cons "author" (site-author site)) app))
  (when (app-github app)
    (unless (app-src app)
      (push (cons "src" (github-archive-url (app-github app) (app-ref app))) app))
    (unless (app-file app)
      (push (cons "file"
		  (concat (substitute-string (format nil "~A-~A"
						     (app-name app)
						     (or (app-ref app) (app-version app)))
					     "[^-_.+0-9A-Za-z]" "_")
			  ".zip"))
	    app)))
  app)

(defun site-open-in-browser ()
  (interactive)
  (let* ((site (site-current))
	 (url (site-url site)))
    (when url
      (open-in-browser url))))
