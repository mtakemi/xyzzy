;;; -*- Mode: Lisp; Package: user; Encoding: utf-8 -*-
;;;
;;; This file is part of xyzzy.
;;;
;;; Shift_JIS にない文字を含むファイル名と、260 文字を超えるパスのテスト

(require "grepd")

(defun unicode-path-tests--name (&rest codes)
  "コードポイント (または文字列) を並べたファイル名を返す。"
  (apply #'concat
	 (mapcar #'(lambda (c)
		     (if (stringp c)
			 c
		       (convert-encoding-to-internal
			*encoding-utf16le*
			(if (> c #xffff)
			    (let* ((d (- c #x10000))
				   (h (+ #xd800 (ash d -10)))
				   (l (+ #xdc00 (logand d 1023))))
			      (map 'string #'code-char
				   (list (logand h 255) (ash h -8)
					 (logand l 255) (ash l -8))))
			  (map 'string #'code-char
			       (list (logand c 255) (ash c -8)))))))
		 codes)))

(defvar *unicode-path-tests-names*
  (list (unicode-path-tests--name #xd55c #xe9 ".txt")	; ハングルと é
	(unicode-path-tests--name #x1f600 ".txt")	; 絵文字
	(unicode-path-tests--name #xe01 #xe33 ".txt")	; タイ文字 (内部の文字がない)
	(unicode-path-tests--name #x3094 ".txt")	; ひらがなの「ゔ」
	(unicode-path-tests--name #xa5 "a.txt")		; 円記号 (\ と間違えない)
	(unicode-path-tests--name #x20ac " " #x2014 ".txt")
	(unicode-path-tests--name #xe000 ".txt")	; 私用領域
	(unicode-path-tests--name #x4e02 #x20b9f ".txt") ; 補助漢字と第 3 水準
	"表ソ能～－∥.txt"))

(defun unicode-path-tests--cleanup (dir)
  (when (file-exist-p dir)
    (dolist (f (directory dir :absolute t :recursive t))
      (unless (file-directory-p f)
	(delete-file f :if-access-denied :force)))
    (dolist (d (sort (directory dir :absolute t :recursive t :directory-only t)
		     #'> :key #'length))
      (delete-directory d))
    (delete-directory dir)))

(defmacro with-unicode-path-dir ((dir) &body body)
  `(let ((,dir (append-trail-slash
	       ;; TEMP が短い名前 (RUNNER~1 など) でも、長い名前で比べる
	       (truename (make-temp-file-name "u" nil nil t)))))
     (unwind-protect
	 (save-window-excursion ,@body)
       (unicode-path-tests--cleanup ,dir))))

(defun unicode-path-tests--write (file text)
  (with-open-file (s file :direction :output)
    (princ text s)))

(defun unicode-path-tests--read (file)
  (with-open-file (s file)
    (read-line s nil)))

(defun unicode-path-tests--long-dir (dir)
  "DIR の下に、300 文字を超えるディレクトリを作って返す。"
  (dotimes (i 6)
    (setq dir (concat dir (format nil "~D" i)
		      (make-sequence 'string 50 :initial-element #\x) "/")))
  (create-directory dir)
  dir)

;; 書いて、一覧に出し、読んで、名前を変えて、消す
(deftest unicode-path-file-operations ()
  (with-unicode-path-dir (dir)
    (let (bad)
      (dolist (name *unicode-path-tests-names* (nreverse bad))
	(let ((f (concat dir name))
	      (g (concat dir "x" name)))
	  (handler-case
	      (progn
		(unicode-path-tests--write f name)
		(unless (and (file-exist-p f)
			     (equal (directory dir) (list name))
			     (equal (truename f) f)
			     (equal (namestring f) f)
			     (equal (file-namestring f) name)
			     (= (file-length f)
				(progn (copy-file f g) (file-length g))))
		  (push (list name :list (directory dir)) bad))
		(delete-file f)
		(rename-file g f)
		(unless (equal (directory dir) (list name))
		  (push (list name :rename) bad))
		(delete-file f)
		(when (directory dir)
		  (push (list name :delete) bad)))
	    (error (c)
	      (push (list name (si:*condition-string c)) bad)))))))
  => nil)

(deftest unicode-path-find-file ()
  (with-unicode-path-dir (dir)
    (let (bad)
      (dolist (name *unicode-path-tests-names* (nreverse bad))
	(let ((f (concat dir name)))
	  (unicode-path-tests--write f "abc\n")
	  (find-file f nil t)
	  (let ((b (selected-buffer)))
	    (unless (and (equal (get-buffer-file-name) f)
			 (eq (get-file-buffer f) b)
			 (equal (buffer-substring 0 3) "abc"))
	      (push (list name :open) bad))
	    (insert "x")
	    (save-buffer)
	    (unless (and (equal (unicode-path-tests--read f) "xabc")
			 (verify-visited-file-modtime))
	      (push (list name :save) bad))
	    (delete-buffer b))))))
  => nil)

;; é と e、¥ と \ は別のファイル
(deftest unicode-path-no-best-fit ()
  (with-unicode-path-dir (dir)
    (let ((f (concat dir (unicode-path-tests--name #xe9 ".txt"))))
      (unicode-path-tests--write (concat dir "e.txt") "plain")
      (list (file-exist-p f)
	    (progn (unicode-path-tests--write f "accent")
		   (unicode-path-tests--read (concat dir "e.txt")))
	    (length (directory dir)))))
  => (nil "plain" 2))

(deftest unicode-path-directory ()
  (with-unicode-path-dir (dir)
    (let ((d (concat dir (unicode-path-tests--name #x1f600 #xd55c) "/")))
      (create-directory d)
      (unicode-path-tests--write (concat d "a.txt") "a")
      (list (file-directory-p d)
	    (equal (directory dir :recursive t :file-only t)
		   (list (concat (file-namestring (remove-trail-slash d)) "/a.txt")))
	    (equal (truename (concat d "a.txt")) (concat d "a.txt"))
	    (sub-directory-p d dir)
	    (path-equal (concat d "a.txt") (concat d "./A.TXT")))))
  => (t t t t t))

(deftest unicode-path-wildcard ()
  (with-unicode-path-dir (dir)
    (let ((name (unicode-path-tests--name #x1f600 "a.txt")))
      (unicode-path-tests--write (concat dir name) "")
      (list (equal (directory dir :wild (unicode-path-tests--name #x1f600 "*")) (list name))
	    (equal (directory dir :wild "*.txt") (list name))
	    (directory dir :wild "*.doc")
	    (pathname-match-p name (unicode-path-tests--name #x1f600 "*")))))
  => (t t nil t))

(deftest unicode-path-completion ()
  (with-unicode-path-dir (dir)
    (let ((name (unicode-path-tests--name #x1f600 "abc.txt")))
      (unicode-path-tests--write (concat dir name) "")
      (equal (*do-completion (concat dir (unicode-path-tests--name #x1f600)) :file-name)
	     (concat dir name))))
  => t)

(deftest unicode-path-backup-and-auto-save ()
  (with-unicode-path-dir (dir)
    (let* ((name (unicode-path-tests--name #xd55c ".txt"))
	   (f (concat dir name)))
      (unicode-path-tests--write f "abc\n")
      (find-file f nil t)
      (insert "1")
      (do-auto-save t)
      (let ((auto (file-exist-p (concat dir "#" name "#"))))
	(save-buffer)
	(prog1
	    (list auto
		  (file-exist-p (concat dir "#" name "#"))
		  (length (directory dir)))
	  (delete-buffer (selected-buffer))))))
  => (t nil 2))

(deftest unicode-path-load ()
  (with-unicode-path-dir (dir)
    (let ((f (concat dir (unicode-path-tests--name #x1f600 ".l"))))
      (unicode-path-tests--write f "(setq *unicode-path-loaded* *load-pathname*)")
      (load f)
      (equal *unicode-path-loaded* f)))
  => t)

(deftest unicode-path-recycle ()
  (with-unicode-path-dir (dir)
    (let ((f (concat dir (unicode-path-tests--name #x1f600 ".txt"))))
      (unicode-path-tests--write f "a")
      (delete-file f :recycle t)
      (file-exist-p f)))
  => nil)

;; プロセスの引数、作業ディレクトリ、出力先
(deftest unicode-path-process ()
  (with-unicode-path-dir (dir)
    (let* ((name (unicode-path-tests--name #x1f600 #xd55c ".txt"))
	   (d (concat dir (unicode-path-tests--name #xe9 #xd55c) "/")))
      (create-directory d)
      (unicode-path-tests--write (concat d name) "x")
      (call-process (concat "cmd.exe /c copy \"" name "\" b.txt")
		    :exec-directory d :show :hide :wait t
		    :output (concat d (unicode-path-tests--name #xe01 ".log")))
      (list (file-exist-p (concat d "b.txt"))
	    (length (directory d)))))
  => (t 3))

(deftest unicode-path-make-process ()
  (with-unicode-path-dir (dir)
    (let ((d (concat dir (unicode-path-tests--name #x1f600) "/"))
	  (name (unicode-path-tests--name "c " #xd55c #x1f600 ".txt")))
      (create-directory d)
      (let* ((buffer (create-new-buffer "*unicode-path*"))
	     (proc (make-process (concat "cmd.exe /c echo a> \"" name "\"")
				 :exec-directory d :output buffer)))
	(while (eq (process-status proc) :run)
	  (sit-for .05))
	(delete-buffer buffer)
	(equal (directory d) (list name)))))
  => t)

(deftest unicode-path-grep ()
  (with-unicode-path-dir (dir)
    (let ((name (unicode-path-tests--name #x1f600 ".txt")))
      (unicode-path-tests--write (concat dir name) "needle\n")
      (ed::scan-files "needle" '("*.txt") dir nil)
      (set-buffer "*grep*")
      (goto-char (point-min))
      (prog1
	  (and (scan-buffer name) t)
	(set-buffer-modified-p nil)
	(delete-buffer "*grep*"))))
  => t)

;;; 260 文字を超えるパス

(deftest long-path-file-operations ()
  (with-unicode-path-dir (dir)
    (let* ((d (unicode-path-tests--long-dir dir))
	   (f (concat d "a.txt"))
	   (g (concat d "b.txt")))
      (unicode-path-tests--write f "abc")
      (copy-file f g)
      (rename-file g (concat d "c.txt"))
      (list (> (length f) 300)
	    (file-exist-p f)
	    (equal (truename f) f)
	    (sort (directory d) #'string<)
	    (file-exist-p (concat d "../" (file-namestring (remove-trail-slash d)) "/a.txt"))
	    (sub-directory-p d dir)
	    (length (directory dir :recursive t :file-only t)))))
  => (t t t ("a.txt" "c.txt") t t 2))

(deftest long-path-find-file ()
  (with-unicode-path-dir (dir)
    (let ((f (concat (unicode-path-tests--long-dir dir) "a.txt")))
      (unicode-path-tests--write f "abc\n")
      (find-file f nil t)
      (insert "x")
      (do-auto-save t)
      (save-buffer)
      (prog1
	  (list (equal (get-buffer-file-name) f)
		(unicode-path-tests--read f)
		(length (directory (directory-namestring f))))
	(delete-buffer (selected-buffer)))))
  => (t "xabc" 2))

(deftest long-path-new-version ()
  (with-unicode-path-dir (dir)
    (let ((f (concat (unicode-path-tests--long-dir dir) "a.txt")))
      (dotimes (i 2)
	(with-open-file (s f :direction :output :if-exists :supersede
			   :if-does-not-exist :create)
	  (format s "~D" i)))
      (list (unicode-path-tests--read f)
	    (directory (directory-namestring f)))))
  => ("1" ("a.txt")))

(deftest long-path-too-long ()
  (file-exist-p (concat "c:/" (make-sequence 'string 1100 :initial-element #\x)))
  !! simple-error)

;; ルートを開いたときのエラーは、Unicode 版の API にしても 0.2.2.235 と同じ
;; (ERROR_PATH_NOT_FOUND になると、:probe がエラーにならずに nil を返す)
(deftest open-root-directory ()
  (mapcar #'(lambda (path)
	      (handler-case (open path :direction :probe)
		(error (c)
		  (if (typep c 'access-denied) :denied c))))
	  '("/" "C:/" "\\"))
  => (:denied :denied :denied))
