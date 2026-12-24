;;; -*- Mode: Lisp; Package: EDITOR; Encoding: utf-8 -*-
;;;
;;; This file is part of xyzzy.
;;;
;;; NetInstaller for xyzzy (https://github.com/torihat/ni) をもとにしている。
;;; 著作権とライセンスは LEGAL.md を参照。
;;;
; netinst/http.l
;
; by HATTORI Masashi
;
; 送受信は本体の lisp/http.l が行う (https、リダイレクト、証明書の検証、プロキシも)。

(eval-when (:compile-toplevel :load-toplevel :execute)
  (require "netinst/defs")
  (require "netinst/macro"))
(require "http")
(require "netinst/lib")

(provide "netinst/http")

(in-package "netinst")

(defconstant *http-month-names*
  '("Jan" "Feb" "Mar" "Apr" "May" "Jun" "Jul" "Aug" "Sep" "Oct" "Nov" "Dec"))

(defun parse-header-date (date)
  "Last-Modified などの日時 (Sun, 30 Mar 2003 09:54:24 GMT) を universal-time に
する。読めなければ nil。"
  (when (and date
	     (string-match "\\([0-9]+\\)[ \t]+\\([A-Za-z]+\\)[ \t]+\\([0-9][0-9][0-9][0-9]\\)[ \t]+\\([0-9]+\\):\\([0-9]+\\):\\([0-9]+\\)[ \t]+GMT" date))
    (let ((nums (mapcar #'(lambda (n) (parse-integer (match-string n))) '(6 5 4 1 3)))
	  (month (position (match-string 2) *http-month-names* :test #'string-equal)))
      (when month
	(ignore-errors
	 (encode-universal-time (nth 0 nums) (nth 1 nums) (nth 2 nums) (nth 3 nums)
				(1+ month) (nth 4 nums) 0))))))

(defun format-header-date (time)
  "universal-time を If-Modified-Since などの日時にする。"
  (multiple-value-bind (sec min hour day month year dow)
      (decode-universal-time time 0)
    (format nil "~A, ~2,'0D ~A ~D ~2,'0D:~2,'0D:~2,'0D GMT"
	    (nth dow '("Mon" "Tue" "Wed" "Thu" "Fri" "Sat" "Sun"))
	    day (nth (1- month) *http-month-names*) year hour min sec)))

(defun http-gzip-file-p (name)
  (string-matchp "\\.\\(t?gz\\|taz\\)$" name))

(defun ni-proxy ()
  "使うプロキシを、*http-proxy* の形式で返す。"
  (if (and *http-proxy-host* *http-proxy-port*)
      (format nil "http://~@[~A@~]~A:~A"
	      (and *http-proxy-user* *http-proxy-pass*
		   (concat (http-url-encode *http-proxy-user*) ":"
			   (http-url-encode *http-proxy-pass*)))
	      *http-proxy-host* *http-proxy-port*)
    *http-proxy*))

(defun http-get-to-file (url file &optional force)
  "URL を取得して FILE に保存し、t を返す。FORCE が nil で FILE があれば、更新されて
いるときだけ取得し、更新されていなければ nil を返す。失敗すればエラーにし、FILE は
変えない。"
  (let ((*http-no-proxy* (append *http-direct-connect-list* *http-no-proxy*))
	(headers (list (cons "User-Agent" *ni-user-agent*)
		       (cons "Accept-Language" *http-accept-language*)
		       (cons "Accept-Encoding" "identity"))))
    (when (and (not force) (file-exist-p file))
      (push (cons "If-Modified-Since" (format-header-date (file-write-time file)))
	    headers))
    (ni-message "getting ~A ..." url)
    (let* ((response (http-get url
			       :headers headers
			       :response-encoding :binary
			       :proxy (ni-proxy)
			       ;; .tgz そのものを Content-Encoding: gzip で返すサーバーが
			       ;; ある。展開すると、書庫でなくなりハッシュも合わなくなる
			       :decode-content (not (or (http-gzip-file-p url)
							(http-gzip-file-p file)))))
	   (status (http-response-status response)))
      (cond ((= status 304)
	     (ni-message "not modified: ~A" url)
	     nil)
	    ((<= 200 status 299)
	     (write-file-bytes file
			       (http-response-body response)
			       (parse-header-date
				(http-response-header response "last-modified")))
	     (ni-message "saved: ~A" file)
	     t)
	    (t
	     (ni-error "取得できませんでした: ~A~%~D ~A"
		       url status (http-response-reason response)))))))
