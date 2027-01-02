;;; -*- Mode: Lisp; Encoding: utf-8 -*-
;;;
;;; reference/reference.xml に、公開しているビルトイン関数の項目があることの確認。

;; *load-pathname* はロード中だけ有効なので、ここで覚えておく。
(defvar *reference-tests-file*
  (merge-pathnames "../reference/reference.xml"
		   (directory-namestring *load-pathname*)))

(defun reference-tests--titles ()
  "reference.xml の <title> をキーにしたハッシュ表を返す"
  (let ((titles (make-hash-table :test #'equal)))
    (with-open-file (in *reference-tests-file* :encoding :binary)
      (let (line)
	(while (setq line (read-line in nil nil))
	  (when (string-match "^<title>\\(.*\\)</title>" line)
	    (let ((title (match-string 1)))
	      (dolist (x '(("&lt;" . "<") ("&gt;" . ">") ("&amp;" . "&")))
		(setq title (substitute-string title (car x) (cdr x))))
	      (setf (gethash title titles) t))))))
    titles))

(defun reference-tests--undocumented (package)
  "PACKAGE の公開ビルトイン関数のうち、項目がないものの名前を返す"
  (let ((titles (reference-tests--titles))
	(result nil))
    (do-external-symbols (sym package)
      (let ((name (symbol-name sym)))
	(when (and (eq (symbol-package sym) (find-package package))
		   (fboundp sym)
		   (si:*builtin-function-p (symbol-function sym))
		   ;; * で始まるものと |#(-reader| などは内部で使う関数
		   (not (string-match "^[*]." name))
		   (not (string-match "-reader$" name))
		   (not (gethash name titles))
		   (not (gethash (concat "si:" name) titles)))
	  (push name result))))
    (sort result #'string<)))

(deftest reference-documents-lisp-builtins ()
  (reference-tests--undocumented "lisp")
  => nil)

(deftest reference-documents-system-builtins ()
  (reference-tests--undocumented "system")
  => nil)

(deftest reference-documents-editor-builtins ()
  (reference-tests--undocumented "editor")
  => nil)

;; 公開している関数と変数を、すべてリファレンスに書いておく Lisp ライブラリ。
;; 新しいライブラリを作ったら足す。
(defvar *reference-tests-libraries*
  '("hideif" "http" "jumplist" "process" "remote" "secret" "shell"
    "shell-complete" "terminal"))

(defun reference-tests--library-file (library)
  (merge-pathnames (concat "../../lisp/" library ".l") *reference-tests-file*))

(defun reference-tests--exported-names (library)
  "lisp/LIBRARY.l の export に書かれている名前を返す"
  (let ((*package* (find-package "editor"))
	(names nil))
    (with-open-file (in (reference-tests--library-file library)
			:encoding :binary)
      (let (form)
	(while (setq form (read in nil nil))
	  (when (and (consp form) (eq (car form) 'export))
	    ;; (export '(...)) か (export 'name)
	    (let ((syms (cadadr form)))
	      (dolist (sym (if (listp syms) syms (list syms)))
		(push (symbol-name sym) names)))))))
    names))

(deftest reference-documents-libraries ()
  (let ((titles (reference-tests--titles)))
    (mapcan #'(lambda (library)
		(let ((names (reference-tests--exported-names library)))
		  ;; export を読めていなければ、テストが何も調べずに成功してしまう
		  (if names
		      (mapcar #'(lambda (name) (cons library name))
			      (remove-if #'(lambda (name) (gethash name titles)) names))
		    (list (cons library :no-exports)))))
	    *reference-tests-libraries*))
  => nil)
