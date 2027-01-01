;;; -*- Mode: Lisp; Package: EDITOR; Encoding: utf-8 -*-
;;;
;;; This file is part of xyzzy.
;;;

(provide "complete")

(in-package "editor")

(export '(*completion-auto-help* do-completion do-completion-internal
	  completion-message print-completion-list
	  *print-completion-list-hook*
	  *print-completion-sort-function*
	  *popup-completion-list-default*
	  *executable-file-suffixes*))

(defvar *completion-auto-help* t)
(defvar *popup-completion-list-default* nil)

(defvar-local *completion-related-buffer* nil)
(defvar-local *completion-list* nil)
(defvar-local *completion-list-column* nil)
(defvar-local *completion-prefix* nil)
(defvar-local *completion-last-string* nil)
;; ミニバッファで一覧を表示する前の、ウィンドウの配置
(defvar-local *completion-window-configuration* nil)

;; 一覧で RET を押したときに、選んだ候補を引数にして呼ぶ関数。nil なら、バッファ全体を候補に
;; 置き換える (ミニバッファ)。print-completion-list を呼ぶときに束縛しておく
(defvar *completion-insert-function* nil)
(defvar-local *completion-select-function* nil)

(defvar *executable-list* nil)
(defvar *executable-file-suffixes* '("*.exe" "*.bat" "*.com" "*.lnk"))

(defvar *completion-list-keymap* nil)
(unless *completion-list-keymap*
  (setq *completion-list-keymap* (make-sparse-keymap))
  (define-key *completion-list-keymap* #\RET 'completion-list-copy))

(defvar *print-completion-list-hook* nil)
(defvar *print-completion-sort-function* #'string<)

(defun completion-list-window ()
  "補完の一覧を表示しているウィンドウを返す。"
  (let ((buffer (find-buffer " *Completion*")))
    (and buffer (get-buffer-window buffer))))

(defun completion-save-window-configuration ()
  "ミニバッファから一覧を表示する前に、ウィンドウの配置を覚える。"
  (let ((w (selected-window)))
    (when (and (minibuffer-window-p w)
	       (not (completion-list-window)))
      (setq *completion-window-configuration*
	    ;; ミニバッファのウィンドウを選んだままの配置は、元に戻せない
	    (unwind-protect
		(progn
		  (set-window (next-window w))
		  (current-window-configuration))
	      (set-window w))))))

(defun completion-close-list ()
  "ミニバッファから表示した一覧を閉じて、表示する前のウィンドウの配置に戻す。"
  (let ((w (selected-window))
	(conf *completion-window-configuration*))
    (when (and conf (minibuffer-window-p w))
      (setq *completion-window-configuration* nil)
      (when (completion-list-window)
	(unwind-protect
	    (set-window-configuration conf)
	  (set-window w))))))

(defun completion-list-copy ()
  (interactive)
  (let ((w (when *completion-related-buffer*
	     (get-buffer-window *completion-related-buffer*))))
    (unless w
      (return-from completion-list-copy nil))
    (let ((s (nth (if (= *completion-list-column* 2)
		      (+ (* (- (current-line-number) 3) 2)
			 (if (< (current-column) 40) 0 1))
		    (- (current-line-number) 3))
		  *completion-list*)))
      (unless (stringp s)
	(plain-error))
      (when *completion-select-function*
	(let ((fn *completion-select-function*))
	  (set-window w)
	  (funcall fn s)
	  (return-from completion-list-copy t)))
      (when (stringp *completion-prefix*)
	(setq s (concatenate 'string *completion-prefix* s)))
      (save-excursion
	(set-buffer *completion-related-buffer*)
	(let ((o (buffer-substring (point-min) (point-max))))
	  (unless (or (eql (string-not-equal s o) (length o))
		      ;; "*.c" などで絞り込んだ一覧なら、入力とは一致しない
		      (and (equal o *completion-last-string*)
			   (or (completion-wildcard-start o)
			       (completion-minibuffer-wildcard-start
				o (minibuffer-completion-type)))))
	    (plain-error)))
	(delete-region (point-min) (point-max))
	(insert s))
      (set-window w)
      (goto-char (point-max))
      (completion-close-list))))

(defun scroll-completion-list (list prefix)
  (let ((w (let ((buffer (find-buffer " *Completion*")))
	     (and buffer (get-buffer-window buffer)))))
    (when w
      (let ((ow (selected-window))
	    (buffer (selected-buffer)))
	(unwind-protect
	    (progn
	      (set-window w)
	      (when (and (eq *completion-related-buffer* buffer)
			 (equal *completion-prefix* prefix)
			 (equal *completion-list* list))
		(if (pos-visible-in-window-p (point-max))
		    (goto-char (point-min))
		  (next-page))
		t))
	  (set-window ow))))))

(defun popup-completion-list (list from &optional (to from))
  (let ((buffer (selected-buffer))
	(point (point)))
    (popup-list list #'(lambda (string)
			 (when (and (eq buffer (selected-buffer))
				    (= point (point)))
			   (let ((l (- to from)))
			     (when (and (>= (length string) l)
					(save-excursion
					  (goto-char from)
					  (looking-for (subseq string 0 l))))
			       (incf from l)
			       (setq string (subseq string l))))
			   (delete-region from to)
			   (insert string)
			   (refresh-screen)))
		from)))

(defun print-completion-list (list prefix &optional string popup-p from to)
  (unless *executing-macro*
    (let ((last-string *completion-last-string*))
      (setq *completion-last-string* string)
      (if *print-completion-sort-function*
	  (setq list (sort list *print-completion-sort-function*))
	(setq list (nreverse list)))
      (cond (*print-completion-list-hook*
	     (funcall *print-completion-list-hook* list prefix))
	    ((and (cond ((eq popup-p ':always) t)
			((eq popup-p ':never) nil)
			((eq *popup-completion-list-default* ':always) t)
			((eq *popup-completion-list-default* ':never) nil)
			(t popup-p))
		  from to)
	     (popup-completion-list list (if prefix (+ from (length prefix)) from) to))
	    ((and (eq *last-command* 'minibuffer-complete)
		  (equal string last-string)
		  (scroll-completion-list list prefix)))
	    (t
	     (long-operation
	       (message "Making completion list...")
	       (completion-save-window-configuration)
	       (let ((w (selected-window))
		     (buffer (selected-buffer)))
		 (unwind-protect
		     (with-output-to-temp-buffer (" *Completion*")
		       (setq *completion-list* list)
		       (setq *completion-related-buffer* buffer)
		       (setq *completion-prefix* prefix)
		       (setq *completion-select-function* *completion-insert-function*)
		       (use-keymap *completion-list-keymap*)
		       (cond ((< (apply #'max (mapcar #'length *completion-list*)) 40)
			      (format t "Possible completions are:~%~%~{~A~^~39T ~A~%~}"
				      *completion-list*)
			      (setq *completion-list-column* 2))
			     (t
			      (format t "Possible completions are:~%~%~{~A~^~%~}"
				      *completion-list*)
			      (setq *completion-list-column* 1)))
		       (setq buffer-read-only t))
		   (set-window w)
		   (unless (eq buffer (selected-buffer))
		     (pop-to-buffer buffer))))
	       (message "Making completion list...done")))))))

(defun completion-insert-self (string list prefix last-char to)
  (when (and last-char
	     (eq *last-command* 'minibuffer-complete)
	     (equal string *completion-last-string*)
	     (let* ((s (concat (if (and prefix
					(eql (string-not-equal string prefix)
					     (length prefix)))
				   (subseq string (length prefix))
				 prefix)
			       (string last-char)))
		    (l (length s)))
	       (find-if #'(lambda (x)
			    (let ((d (string-not-equal s x)))
			      (or (null d) (eql d l))))
			list)))
    (goto-char to)
    (insert last-char)
    t))

(defun completion-wildcard-start (string)
  "ファイル名 STRING の最後の要素に * か ? があれば、その要素の開始位置を返す。"
  (let ((start (if (remote-completion-name-p string)
		   ;; /方式:場所: までは名前ではない。そのあとの : や \ は名前の一部
		   (and (remote-file-name-match string "[^:/]+:")
			(let ((path (match-end 0)))
			  (max path (1+ (or (position #\/ string :from-end t) -1)))))
		 (string-match "[^:/\\]*$" string))))
    (and start
	 (string-match "[*?]" string start)
	 start)))

(defun complete-wildcard-file-name (string start type)
  "STRING の START からのワイルドカードに一致するファイルの一覧を返す。
2 番目の値は、一覧を取得できなかったときの理由 (:no-match など)。"
  (let ((dir (subseq string 0 start))
	(pattern (subseq string start)))
    ;; . で始まる名前は、. から入力したときだけ候補にする
    (when (char= (char pattern 0) #\.)
      (setq dir (concat dir ".")))
    (flet ((matches ()
	     (multiple-value-bind (result list)
		 (if (remote-completion-name-p string)
		     (remote-file-operation :complete dir type nil)
		   (*do-completion dir type))
	       (values (remove-if-not
			#'(lambda (name)
			    (and (not (member name '("./" "../") :test #'string=))
				 (pathname-match-p (string-right-trim "/" name) pattern)))
			list)
		       (if (and result (symbolp result) (null list))
			   result
			 :no-match)))))
      (multiple-value-bind (list reason)
	  (matches)
	(if (or list
		(remote-completion-name-p string))
	    (values list reason)
	  ;; "*.lc" のように、いつもは候補にしない拡張子を指定したとき
	  (let ((ignored-extensions nil))
	    (declare (special ignored-extensions))
	    (matches)))))))

(defvar *completion-symbol-types*
  '(:symbol-name :function-name :command-name :variable-name :non-trivial-symbol-name))

(defun completion-minibuffer-wildcard-start (string type)
  "ミニバッファで入力したファイル名以外の STRING に * か ? があれば、それを含む名前の開始
位置を返す。バッファでの補完 (Lisp の変数名など) では、* は普通の文字なので nil を返す。"
  (and (not (eq type ':command-line))
       (eq type (minibuffer-completion-type))
       (or (member type *completion-symbol-types*)
	   (member type '(:buffer-name :exist-buffer-name :list :list-ignore-case
			  :char-encoding :exact-char-encoding)))
       ;; シンボルの名前なら、パッケージの名前 (ed: など) は除く
       (let ((start (if (member type *completion-symbol-types*)
			(string-match "[^:]*$" string)
		      0)))
	 (and (string-match "[*?]" string start)
	      start))))

(defun completion-wildcard-regexp (pattern)
  "* と ? を含む PATTERN に一致する正規表現を返す。大文字と小文字は区別しない。"
  (let ((regexp "^")
	(start 0))
    (while (string-match "[*?]" pattern start)
      (let ((pos (match-beginning 0)))
	(setq regexp (concat regexp
			     (regexp-quote (subseq pattern start pos))
			     (if (char= (char pattern pos) #\*) ".*" ".")))
	(setq start (1+ pos))))
    (compile-regexp (concat regexp (regexp-quote (subseq pattern start)) "$") t)))

(defun complete-wildcard-name (string start type compl)
  "STRING の START からのワイルドカードに一致する、ファイル名以外の候補の一覧を返す。
2 番目の値は、一致する候補がないときの理由。"
  (let ((prefix (subseq string 0 start))
	(regexp (completion-wildcard-regexp (subseq string start)))
	(seen (make-hash-table :test #'equal)))
    ;; 空白で始まる内部のバッファは、空白から入力したときだけ候補にする
    (when (and (member type '(:buffer-name :exist-buffer-name))
	       (char= (char string start) #\SPC))
      (setq prefix " "))
    (multiple-value-bind (result list)
	(*do-completion prefix type nil compl)
      (values (remove-if-not #'(lambda (name)
				  ;; パッケージとシンボルに同じ名前があれば、1 つにする
				  (and (string-match regexp name)
				       (not (gethash name seen))
				       (setf (gethash name seen) t)))
			      list)
	      (if (eq result :no-completions)
		  result
		:no-match)))))

(defun do-wildcard-completion (from to string start type popup-p &optional compl)
  "STRING のワイルドカードに一致する候補が 1 つなら、それに置き換える。
2 つ以上なら、入力はそのままにして一覧を表示する。"
  (multiple-value-bind (list reason)
      (if (member type '(:file-name :exist-file-name :file-name-list :directory-name))
	  (complete-wildcard-file-name string start type)
	(complete-wildcard-name string start type compl))
    (let ((prefix (subseq string 0 start)))
      (cond ((null list)
	     (completion-close-list)
	     reason)
	    ((null (cdr list))
	     (delete-region from to)
	     (insert prefix (car list))
	     (completion-close-list)
	     t)
	    (*completion-auto-help*
	     (print-completion-list list prefix string popup-p from to)
	     t)
	    (t
	     (setq *completion-last-string* string)
	     :ambigous)))))

(defun remote-method-name-start (string)
  "STRING が /方式: の途中 (/ss、C:/foo//ss など) かもしれなければ、方式の名前の開始位置を返す。
//ss はサーバーの名前、C:/ss は普通のパスなので、nil を返す。リモートの名前のあとでは、
前の名前を打ち消す /// のあと (/ssh:HOST:/foo///ss) だけを、方式の名前とみなす。"
  (and (string-match (if (remote-completion-name-p string)
			 "///[A-Za-z][A-Za-z0-9_-]*$"
		       "\\(^\\|/\\)/[A-Za-z][A-Za-z0-9_-]*$")
		     string)
       (not (string-match "^//[^/]*$" string))
       (string-match "[^/]*$" string)))

(defun complete-file-name (string type word)
  "ファイル名 STRING を補完する。リモートの名前は拡張が補完する (lisp/remote.l)。
/ss のように、拡張の方式の名前 (ssh: など) の途中かもしれなければ、方式の名前も候補にする。"
  (let* ((remote (remote-completion-name-p string))
	 (start (remote-method-name-start string))
	 (name (and start (subseq string start)))
	 (methods (and name
		       (mapcan #'(lambda (x)
				   (let ((method (concat (car x) ":")))
				     ;; 名前は : を含まないので、違いがなければ前方一致
				     (and (eql (string-not-equal name method) (length name))
					  (list method))))
			       *remote-file-handlers*))))
    (cond (methods
	   (let ((prefix (subseq string 0 start))
		 (files (and (not remote)
			     (handler-case (second (multiple-value-list
						    (*do-completion string type)))
			       ;; ドライブがないときなども、方式の名前は補完できる
			       (error () nil)))))
	     (multiple-value-bind (result list)
		 (*do-completion name :list-ignore-case word (append methods files))
	       ;; C:/foo//ssh を C:/ssh にすると方式の名前ではなくなるので、前の部分は変えない
	       (values (cond ((eq result name) string)
			     ((stringp result) (concat prefix result))
			     (t result))
		       list
		       prefix))))
	  (remote
	   (remote-file-operation :complete string type word))
	  (t
	   (*do-completion string type word)))))

(defun do-completion-internal (from to type &optional compl not-uniq-ok word last-char popup-p)
  (let ((string (buffer-substring from to))
	(file-type-p (member type '(:file-name :exist-file-name
				    :file-name-list :directory-name)))
	start)
    (let ((name (and file-type-p (remote-file-name-after-cancel string))))
      (when name
	(delete-region from to)
	(insert name)
	(setq string name
	      to (+ from (length name)))))
    (when (and file-type-p
	       (string-match "\\(^\\|[\\/]\\)\\.\\.[\\/]?$" string)
	       (not (remote-completion-name-p string))
	       (or (string-match "[\\/]$" string)
		   (null (directory (concat string "*") :count 1))))
      (delete-region from to)
      (insert (append-trail-slash (namestring string)))
      (return-from do-completion-internal t))
    (long-operation
      (multiple-value-bind (result list prefix)
	  (if file-type-p
	      (complete-file-name string type word)
	    (*do-completion string type word compl))
	(cond ((stringp result)
	       (cond ((eq string result)
		      (cond ((completion-insert-self string list prefix last-char to)
			     t)
			    (*completion-auto-help*
			     (print-completion-list list prefix string popup-p from to)
			     't)
			    (t
			     (setq *completion-last-string* string)
			     :ambigous)))
		     (t
		      (delete-region from to)
		      (insert result)
		      (when (and list (null (cdr list)))
			(completion-close-list))
		      't)))
	      ((eq result :not-unique)
	       (cond ((completion-insert-self string list prefix last-char to)
		      t)
		     (t
		      (or not-uniq-ok
			  (print-completion-list list prefix string popup-p from to))
		      result)))
	      ;; "*.c" という名前がなければ、ワイルドカードとして絞り込む
	      ((and (eq result :no-match)
		    (setq start (if file-type-p
				    (completion-wildcard-start string)
				  (completion-minibuffer-wildcard-start string type))))
	       (do-wildcard-completion from to string start type popup-p compl))
	      (t
	       ;; 1 つに決まったか、一致する候補がなくなった
	       (completion-close-list)
	       result))))))

(defun build-executable-list ()
  (message "Building executable list...")
  (setq *executable-list*
	(delete-duplicates
	 (mapcan #'(lambda (dir)
		     (directory dir :wild *executable-file-suffixes*))
		 (split-string (si:getenv "PATH") #\; t))
	 :test #'equalp))
  (message "Building executable list...done"))

(defun complete-command-line (from word)
  (let ((point (point))
	beg end
	cmdb cmde
	quote
	slash
	clist)
    (save-excursion
      (save-restriction
	(narrow-to-region from point)
	(goto-char from)
	(while (< (point) point)
	  (skip-chars-forward " \t")
	  (cond ((looking-for "\"")
		 (forward-char 1)
		 (setq quote t)
		 (setq beg (point))
		 (setq end (if (skip-chars-forward "^\"")
			       (prog1
				   (point)
				 (forward-char 1))
			     (progn
			       (goto-char point)
			       point))))
		(t
		 (setq quote nil)
		 (setq beg (point))
		 (skip-chars-forward "^ \t")
		 (setq end (point))))
	  (setq end (min end point))
	  (setq beg (min beg end))
	  (or cmdb
	      (setq cmdb beg cmde end)))
	(or beg
	    (setq beg point end point cmdb point cmde point))
	(unless quote
	  (save-restriction
	    (narrow-to-region beg end)
	    (goto-char end)
	    (skip-chars-backward "^&|<>(")
	    (setq beg (point))))
	(unless (= beg cmdb)
	  (goto-char beg)
	  (when quote
	    (forward-char -1))
	  (skip-chars-backward " \t")
	  (and (forward-char -1)
	       (looking-at "[&|(]")
	       (setq cmdb beg)))
	(setq slash (progn
		      (goto-char end)
		      (and (scan-buffer "[:/\\]" :reverse t :regexp t :limit beg :tail t)
			   (point)))))
      (let ((d (if slash
		   (buffer-substring beg slash)
		 ".")))
	(cond ((= cmdb beg)
	       (or slash
		   (setq clist (or *executable-list*
				   (progn
				     (build-executable-list)
				     *executable-list*))))
	       (setq clist (nconc (directory d :directory-only t :show-dots t)
				  (directory d :wild *executable-file-suffixes*)
				  clist)))
	      (t
	       (setq clist (directory d :show-dots t))))))
    (let ((status (do-completion-internal (or slash beg) point :list-ignore-case
					  clist nil word)))
      (save-excursion
	(setq end (point))
	(goto-char beg)
	(if (or (string-matchp *shell* "command.com$")
		(string-matchp *shell* "cmd.exe$"))
	    (replace-buffer "/" "\\" :limit end)
	  (replace-buffer "\\" "/" :limit end))
	(unless quote
	  (goto-char beg)
	  (when (scan-buffer " " :limit end)
	    (goto-char beg)
	    (insert "\"")
	    (setq quote t))))
      (when (eq status :solo-match)
	(or (looking-at " \t")
	    (insert (if quote "\" " " "))))
      status)))

(defun completion-message (status)
  (unless *executing-macro*
    (cond ((eq status :no-match)
	   (message "No match"))
	  ((eq status :no-completions)
	   (message "No completions"))
	  ((eq status :ambigous)
	   (message "Ambigous"))
	  ((eq status :solo-match)
	   (message "Solo match"))
	  ((eq status :not-unique)
	   (message "Complete, but not unique"))))
  status)

(defun do-completion (from to type &optional compl word last-char
			   (popup-p *popup-completion-list-default*))
  (completion-message
   (if (eq type ':command-line)
       (complete-command-line from word)
     (do-completion-internal from to type compl nil word last-char popup-p))))
