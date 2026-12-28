;;; -*- Mode: Lisp; Package: user; Encoding: utf-8 -*-
;;;
;;; This file is part of xyzzy.
;;;
;;; 自動保存されたファイルからの復元 (lisp/files.l) のテスト

(defun recover-tests--write (file text)
  (with-open-file (s file :direction :output :if-exists :supersede
		     :if-does-not-exist :create :encoding :binary)
    (princ text s)))

(defun recover-tests--read (file)
  (with-open-file (s file :direction :input :encoding :binary)
    (let ((line nil) (r nil))
      (while (setq line (read-line s nil))
	(push line r))
      (nreverse r))))

(defmacro with-recover-files ((file auto) (text auto-text) answer &body body)
  "FILE と、それより新しい自動保存のファイル AUTO を作って BODY を実行する。TEXT が nil
なら FILE は作らない。確認には ANSWER を返し、回数を asked に数える。"
  `(let* ((dir (make-temp-file-name "rec" nil nil t))
	  (,file (merge-pathnames "a b.txt" dir))
	  (,auto (merge-pathnames "#a b.txt#" dir))
	  (asked 0))
     (unwind-protect
	 (with-fake-functions
	     ((yes-or-no-p (fmt &rest args)
	       (setq recover-tests--message (apply #'format nil fmt args))
	       (incf recover-tests--asked)
	       ,answer))
	   (setq recover-tests--asked 0)
	   (when ,text
	     (recover-tests--write ,file ,text)
	     (set-file-write-time ,file (- (get-universal-time) 3600)))
	   (when ,auto-text
	     (recover-tests--write ,auto ,auto-text))
	   (save-window-excursion ,@body))
       (let ((b (get-file-buffer ,file)))
	 (when b
	   (save-excursion
	     (set-buffer b)
	     (set-buffer-modified-p nil))
	   (delete-buffer b)))
       (dolist (f (directory dir :absolute t))
	 (delete-file f :if-access-denied :force))
       (delete-directory dir))))

(defvar recover-tests--asked 0)
(defvar recover-tests--message nil)

(defun recover-tests--text ()
  (buffer-substring (point-min) (point-max)))

(deftest auto-save-file-name-1 ()
  (with-recover-files (file auto) ("a\n" nil) nil
    (find-file file nil t)
    (equal (auto-save-file-name) auto))
  => t)

(deftest auto-save-file-name-unvisited ()
  (with-temp-buffer (auto-save-file-name))
  => nil)

;; 復元して保存すると、自動保存のファイルも消える
(deftest find-file-recover-yes ()
  (with-recover-files (file auto) ("old\n" "old\nnew\n") t
    (find-file file nil t)
    (list (recover-tests--text)
	  (and (buffer-modified-p (selected-buffer)) t)
	  recover-tests--asked
	  (recover-tests--read file)
	  (progn (save-buffer) (recover-tests--read file))
	  (file-exist-p auto)))
  => ("old\nnew\n" t 1 ("old") ("old" "new") nil))

;; 復元しなければ、何も変えない。自動保存のファイルも残す
(deftest find-file-recover-no ()
  (with-recover-files (file auto) ("old\n" "old\nnew\n") nil
    (find-file file nil t)
    (list (recover-tests--text)
	  (and (buffer-modified-p (selected-buffer)) t)
	  recover-tests--asked
	  (file-exist-p auto)))
  => ("old\n" nil 1 t))

(deftest find-file-recover-undo ()
  (with-recover-files (file auto) ("old\n" "new\n") t
    (find-file file nil t)
    (undo-boundary)
    (let ((a (recover-tests--text)))
      (while (and (buffer-can-undo-p (selected-buffer))
		  (not (equal (recover-tests--text) "old\n")))
	(undo))
      (list a (recover-tests--text))))
  => ("new\n" "old\n"))

;; 一度も保存していないファイル
(deftest find-file-recover-missing-file ()
  (with-recover-files (file auto) (nil "new\n") t
    (find-file file nil t)
    (list (recover-tests--text) recover-tests--asked (file-exist-p file)))
  => ("new\n" 1 nil))

;; 中身が同じなら聞かない
(deftest find-file-recover-same ()
  (with-recover-files (file auto) ("same\n" "same\n") t
    (find-file file nil t)
    recover-tests--asked)
  => 0)

;; ファイルのほうが新しければ聞かない
(deftest find-file-recover-older ()
  (with-recover-files (file auto) ("new\n" "old\n") t
    (set-file-write-time auto (- (get-universal-time) 7200))
    (find-file file nil t)
    (list recover-tests--asked (recover-tests--text)))
  => (0 "new\n"))

(deftest find-file-recover-disabled ()
  (let ((*find-file-check-auto-save-file* nil))
    (with-recover-files (file auto) ("old\n" "new\n") t
      (find-file file nil t)
      recover-tests--asked))
  => 0)

(deftest recover-this-file-1 ()
  (let ((*find-file-check-auto-save-file* nil))
    (with-recover-files (file auto) ("old\n" "new\n") t
      (find-file file nil t)
      (recover-this-file)
      (list (recover-tests--text) recover-tests--asked)))
  => ("new\n" 1))

(deftest recover-this-file-none ()
  (with-recover-files (file auto) ("old\n" nil) t
    (find-file file nil t)
    (recover-this-file))
  !! plain-error)

;; UTF-8 と CRLF のファイル。文字コードと改行コードは変わらない
(deftest find-file-recover-utf8-crlf ()
  (let ((text (map 'string #'code-char '(#xe3 #x81 #x82 13 10))))
    (with-recover-files (file auto) (text (concat text text)) t
      (find-file file nil t)
      (list (recover-tests--text)
	    (eql (buffer-eol-code) *eol-crlf*)
	    (progn (save-buffer) (file-length file)))))
  => ("あ\nあ\n" t 10))

;; 読み取り専用で開いても復元でき、読み取り専用のまま
(deftest find-file-recover-read-only ()
  (with-recover-files (file auto) ("old\n" "new\n") t
    (find-file-read-only file nil t)
    (list (recover-tests--text) buffer-read-only))
  => ("new\n" t))

;; 自動保存 (do-auto-save) が書いたファイルを復元できる
(deftest find-file-recover-real-auto-save ()
  (with-recover-files (file auto) ("a\n" nil) t
    (find-file file nil t)
    (insert "日本語😀")
    (do-auto-save t)
    (let ((made (file-exist-p auto)))
      (set-buffer-modified-p nil)
      (copy-file auto (concat auto "x"))
      (delete-buffer (selected-buffer))
      (or (file-exist-p auto) (copy-file (concat auto "x") auto))
      (find-file file nil t)
      (list made (recover-tests--text))))
  => (t "日本語😀a\n"))
