;;; -*- Mode: Lisp; Package: EDITOR; Encoding: utf-8 -*-
;;;
;;; This file is part of xyzzy.
;;;

(provide "minibuf")

(in-package "editor")

(export '(*minibuffer-maximum-history-count* *enable-recursive-minibuffers*
	  *minibuffer-default-directory-function*
	  *minibuffer-enable-add-to-menu* add-history
	  *minibuffer-file-name-history*
	  *minibuffer-directory-name-history*
	  *minibuffer-search-string-history*
	  *minibuffer-buffer-name-history*
	  *minibuffer-symbol-name-history*
	  *minibuffer-lisp-sexp-history*
	  *minibuffer-execute-history*
	  *minibuffer-default-history*
	  *minibuffer-complex-command-history*
	  *minibuffer-popup-completion-list*
	  history-ignore-case
	  minibuffer-search-history-forward minibuffer-search-history-backward
	  minibuffer-isearch-history-forward minibuffer-isearch-history-backward
	  minibuffer-next-line-or-search-history
	  minibuffer-previous-line-or-search-history
	  minibuffer-history-forward minibuffer-history-backward
	  minibuffer-next-line-or-history
	  minibuffer-previous-line-or-history
	  minibuffer-complete minibuffer-complete-word minibuffer-exit
	  minibuffer-complete-and-exit minibuffer-copy-word
	  minibuffer-scroll-other-window
	  minibuffer-convert-slash-to-backslash-region
	  minibuffer-convert-backslash-to-slash-region
	  minibuffer-local-map minibuffer-local-completion-map
	  minibuffer-local-command-line-map
	  minibuffer-local-must-match-map))

(defvar *minibuffer-maximum-history-count* 200)
(defvar *minibuffer-popup-completion-list* nil)

(defvar *enable-recursive-minibuffers* nil)

;; ファイル名を読むミニバッファに入れる既定のディレクトリを決める関数。
;; バッファと補完の種類 (:file-name-list など) を引数にして呼ばれ、文字列を
;; 返したらそれを、nil を返したらバッファの default-directory を入れる
;; (insert-default-directory が non-nil で、:default の指定がないとき)。
(defvar *minibuffer-default-directory-function* nil)

(defvar *minibuffer-enable-add-to-menu* t)

(defvar *minibuffer-file-name-history* nil)
(setf (get '*minibuffer-file-name-history* 'history-ignore-case) t)
(defvar *minibuffer-directory-name-history* nil)
(setf (get '*minibuffer-directory-name-history* 'history-ignore-case) t)
(defvar *minibuffer-search-string-history* nil)
(defvar *minibuffer-buffer-name-history* nil)
(defvar *minibuffer-symbol-name-history* nil)
(defvar *minibuffer-lisp-sexp-history* nil)
(defvar *minibuffer-execute-history* nil)
(defvar *minibuffer-default-history* nil)
(defvar *minibuffer-complex-command-history* nil)

(make-variable-buffer-local 'minibuffer-last-input)
(make-variable-buffer-local 'minibuffer-last-history)
(make-variable-buffer-local 'minibuffer-current-history-number)
(make-variable-buffer-local 'minibuffer-buffer-point)
(make-variable-buffer-local 'minibuffer-current-history)
(make-variable-buffer-local 'minibuffer-current-history-variable)

(add-hook '*enter-minibuffer-hook* 'prologue-minibuffer)
(add-hook '*exit-minibuffer-hook* 'epilogue-minibuffer)

(mapc #'(lambda (x)
	  (setf (get (car x) 'minibuffer-history-variable) (cdr x)))
      '((:file-name . *minibuffer-file-name-history*)
	(:directory-name . *minibuffer-directory-name-history*)
	(search . *minibuffer-search-string-history*)
	(:buffer-name . *minibuffer-buffer-name-history*)
	(:symbol-name . *minibuffer-symbol-name-history*)
	(:lisp-sexp . *minibuffer-lisp-sexp-history*)
	(execute . *minibuffer-execute-history*)))

(mapc #'(lambda (x)
	  (setf (get x 'minibuffer-reject-newline) t))
      '(*minibuffer-file-name-history*
	*minibuffer-directory-name-history*
	*minibuffer-buffer-name-history*
	*minibuffer-symbol-name-history*
	*minibuffer-execute-history*))

(setf (get '*minibuffer-file-name-history* 'add-lru-menu-function)
      'add-file-history-to-menu)

(defun minibuffer-initialize (buffer history point)
  (save-excursion
    (set-buffer buffer)
    (setq minibuffer-last-input "")
    (setq minibuffer-last-history "")
    (setq minibuffer-current-history-number -1)
    (setq minibuffer-buffer-point point)
    (setq minibuffer-current-history-variable
	  (or (and history (symbolp history)
		   (get history 'minibuffer-history-variable))
	      '*minibuffer-default-history*))
    (setq minibuffer-current-history
	  (symbol-value minibuffer-current-history-variable))))

(defun prologue-minibuffer (buffer history)
  (let ((point (point)))
    (with-set-buffer
      (minibuffer-initialize buffer history point))))

(defun minibuffer-add-history (buffer contents)
  (save-excursion
    (when buffer
      (set-buffer buffer))
    (when (and (stringp contents)
	       (string/= contents ""))
      (setq minibuffer-current-history
	    (cons contents (delete contents minibuffer-current-history :test
				   (if (get minibuffer-current-history-variable
					    'history-ignore-case)
				       #'equalp #'equal))))
      (let ((exceed (- (length minibuffer-current-history)
		       *minibuffer-maximum-history-count*)))
	(if (> exceed 0)
	    (setq minibuffer-current-history
		  (nbutlast minibuffer-current-history exceed))))
      (set minibuffer-current-history-variable
	   minibuffer-current-history)
      (when *minibuffer-enable-add-to-menu*
	(let ((f (get minibuffer-current-history-variable
		      'add-lru-menu-function)))
	  (and f (funcall f)))))))

(defun epilogue-minibuffer (buffer contents)
  (with-set-buffer
    (minibuffer-add-history buffer contents)))

(defun add-history (item var)
  (let ((minibuffer-current-history (symbol-value var))
	(minibuffer-current-history-variable var))
    (declare (special minibuffer-current-history minibuffer-current-history-variable))
    (minibuffer-add-history nil item)))

;;; 履歴の検索
;;;
;;; 入力した文字列で始まるものを先に、そのあとに途中に含むものを、どちらも新しい順に出す。
;;; ファイル名では、最初に入っていたディレクトリ (insert-default-directory) のあとに入力
;;; した部分だけでも探し、\ と / を区別しない。リモートのファイルの名前 (/ssh:HOST:PATH
;;; など) も履歴の文字列として比べるだけなので、接続はしない。

(defun minibuffer-history-file-name-p (variable)
  "VARIABLE がファイル名かディレクトリ名の履歴なら t を返す。"
  (and (member variable '(*minibuffer-file-name-history*
			  *minibuffer-directory-name-history*))
       t))

(defun minibuffer-history-matches (input history variable &optional default)
  "INPUT に一致する HISTORY の要素の番号を、表示する順に並べて返す。DEFAULT は最初に
入っていた文字列。大文字と小文字は、VARIABLE に history-ignore-case があれば区別しない。"
  (let* ((fold (get variable 'history-ignore-case))
	 (compare (if fold #'string-not-equal #'string/=))
	 (file-p (minibuffer-history-file-name-p variable))
	 (regexps nil)
	 (prefix nil)
	 (partial nil)
	 (number 0))
    (when file-p
      (setq input (map-backslash-to-slash input))
      ;; 最初に入っていたディレクトリに続けて入力した部分。何も入力していなければ探さない
      ;; (空の文字列の compile-regexp は nil を返すので、string-match がエラーになる)
      (when (and (stringp default)
		 (string/= default ""))
	(setq default (map-backslash-to-slash default))
	(let ((mismatch (string-not-equal default input)))
	  (when (and mismatch
		     (= mismatch (length default))
		     (> (length input) (length default)))
	    (push (subseq input (length default)) regexps)))))
    (push input regexps)
    (setq regexps (mapcar #'(lambda (s) (compile-regexp (regexp-quote s) fold))
			  regexps))
    (dolist (item history)
      (when (stringp item)
	(when file-p
	  (setq item (map-backslash-to-slash item)))
	(let ((mismatch (funcall compare item input)))
	  (cond ((or (null mismatch)
		     (= mismatch (length input)))
		 (push number prefix))
		((some #'(lambda (r) (string-match r item)) regexps)
		 (push number partial)))))
      (incf number))
    (nconc (nreverse prefix) (nreverse partial))))

(defun minibuffer-next-history-number (direct number matches)
  "MATCHES の中で、NUMBER の次 (DIRECT が down なら前) の番号を返す。入力に戻るなら -1、
なければ nil。"
  (let ((rest (member number matches)))
    (cond ((eq direct 'down)
	   (cond ((= number -1) nil)
		 (rest
		  (or (car (last (ldiff matches rest))) -1))
		 (t
		  ;; 検索せずにたどった (minibuffer-history-backward など) あと
		  (or (find-if #'(lambda (n) (< n number)) (reverse matches)) -1))))
	  ((= number -1)
	   (car matches))
	  (rest
	   (cadr rest))
	  (t
	   (find-if #'(lambda (n) (> n number)) matches)))))

(defun minibuffer-search-history (direct &optional (search t))
  (let ((line (if (pre-selection-p) ""
		(buffer-substring (point-min) (point-max)))))
    (when (not (equal minibuffer-last-history line))
      (setq minibuffer-current-history-number -1)
      (setq minibuffer-last-history "")
      (setq minibuffer-last-input line))
    (let ((number (minibuffer-next-history-number
		   direct minibuffer-current-history-number
		   (minibuffer-history-matches
		    (if search minibuffer-last-input "")
		    minibuffer-current-history
		    minibuffer-current-history-variable
		    (and search
			 (minibuffer-window-p (selected-window))
			 (minibuffer-default)))))
	  history)
      (unless number
	(plain-error))
      (setq history (if (= number -1)
			minibuffer-last-input
		      (nth number minibuffer-current-history)))
      (setq minibuffer-current-history-number number)
      (setq minibuffer-last-history history)
      (delete-region (point-min) (point-max))
      (insert history)
      (when (eq direct 'down)
	(goto-char (point-min))
	(goto-eol))
      t)))

(defun minibuffer-search-history-forward ()
  (interactive)
  (minibuffer-search-history 'down))

(defun minibuffer-search-history-backward ()
  (interactive)
  (minibuffer-search-history 'up))

;;; 履歴のインクリメンタルサーチ (C-r と C-s)
;;;
;;; Emacs のミニバッファでの isearch に合わせてある。今の入力の中を探してから、C-r なら
;;; 古いほう、C-s なら新しいほうの履歴を探す。端まで行って見つからないときに同じキーを
;;; 押すと、反対の端から探す (Wrapped)。C-g は、見つからなければ見つかっていたところまで
;;; 戻り、見つかっていれば元の入力に戻してやめる。RET で終えると、見つかったものが
;;; ミニバッファに入る (まだ確定しない)。
;;;
;;; 履歴の番号は 0 が一番新しく、-1 は元の入力。

(defvar *minibuffer-isearch-last-string* ""
  "前に履歴のインクリメンタルサーチで探した文字列。")

(defun minibuffer-isearch-match-p (string item file-p)
  "履歴の ITEM が STRING を含むなら t を返す。STRING が小文字だけなら、大文字と小文字を
区別しない (isearch と同じ)。"
  (and (stringp item)
       (string-match (compile-regexp
		      (regexp-quote (if file-p (map-backslash-to-slash string) string))
		      :smart)
		     (if file-p (map-backslash-to-slash item) item))
       t))

(defun minibuffer-isearch-find (string items number forward file-p)
  "ITEMS (番号 -1 からのリスト) の NUMBER から、STRING を含むものを探して番号を返す。
FORWARD なら新しいほうに探す。なければ nil。"
  (let ((max (- (length items) 2)))
    (loop
      (unless (<= -1 number max)
	(return nil))
      (when (minibuffer-isearch-match-p string (nth (1+ number) items) file-p)
	(return number))
      (if forward
	  (decf number)
	(incf number)))))

(defun minibuffer-isearch-history (forward)
  "履歴をインクリメンタルに探し、見つかったものをミニバッファに入れる。"
  (let* ((input (buffer-substring (point-min) (point-max)))
	 (items (cons input minibuffer-current-history))
	 (file-p (minibuffer-history-file-name-p minibuffer-current-history-variable))
	 (oldest (1- (length minibuffer-current-history)))
	 (string "")
	 (number -1)
	 (failing nil)
	 (wrapped nil)
	 (status nil)
	 c)
    (labels ((push-status ()
	       (push (list string number failing wrapped forward) status))
	     (pop-status ()
	       (multiple-value-setq (string number failing wrapped forward)
		 (values-list (pop status))))
	     (find-from (start)
	       (let ((found (minibuffer-isearch-find string items start forward file-p)))
		 (cond (found
			(setq number found failing nil))
		       (t
			(setq failing t)
			(ding)))))
	     (add-string (s)
	       (push-status)
	       (setq string (concat string s))
	       (if failing
		   (ding)
		 (find-from number)))
	     (repeat (new-forward)
	       (let ((same (eq new-forward forward))
		     (new (string= string "")))
		 (push-status)
		 (setq forward new-forward)
		 (when new
		   (setq string *minibuffer-isearch-last-string*))
		 (cond ((string= string ""))
		       ;; 始めたばかりなら、今の入力から探す
		       (new
			(find-from number))
		       ((and failing same)
			(setq wrapped t)
			(find-from (if forward oldest -1)))
		       (t
			(find-from (if forward (1- number) (1+ number))))))))
      (unwind-protect
	  (loop
	    (minibuffer-prompt "~:[~;Failing ~]~:[~;Wrapped ~]I-search~:[ backward~;~]: ~A  =>  ~A"
			       failing wrapped forward string (nth (1+ number) items))
	    (setq c (read-char *keyboard*))
	    (case c
	      (#\C-r (repeat nil))
	      (#\C-s (repeat t))
	      ((#\C-h #\DEL #\Delete)
	       (if status
		   (pop-status)
		 (ding)))
	      (#\C-g
	       (unless (and failing status)
		 (quit))
	       (while (and failing status)
		 (pop-status))
	       (ding))
	      (t
	       (cond ((or (graphic-char-p c)
			  (kanji-char-p c))
		      (add-string (string c)))
		     (t
		      ;; RET と ESC は検索を終えるだけ。ほかのキーは、終えてから実行する
		      (unless (member c '(#\RET #\ESC))
			(unread-char c *keyboard*))
		      (return))))))
	(clear-minibuffer-message)))
    (unless (string= string "")
      (setq *minibuffer-isearch-last-string* string))
    (when (>= number 0)
      (delete-region (point-min) (point-max))
      (insert (nth number minibuffer-current-history))
      ;; 続けて M-p などを押したら、ここからたどる
      (setq minibuffer-last-input input)
      (setq minibuffer-last-history (nth number minibuffer-current-history))
      (setq minibuffer-current-history-number number))
    t))

(defun minibuffer-isearch-history-backward ()
  (interactive)
  (minibuffer-isearch-history nil))

(defun minibuffer-isearch-history-forward ()
  (interactive)
  (minibuffer-isearch-history t))

(defun minibuffer-next-line-or-search-history ()
  (interactive)
  (unless (next-line 1)
    (minibuffer-search-history-forward)))

(defun minibuffer-previous-line-or-search-history ()
  (interactive)
  (unless (previous-line 1)
    (minibuffer-search-history-backward)))

(defun minibuffer-history-forward ()
  (interactive)
  (minibuffer-search-history 'down nil))

(defun minibuffer-history-backward ()
  (interactive)
  (minibuffer-search-history 'up nil))

(defun minibuffer-next-line-or-history ()
  (interactive)
  (unless (next-line 1)
    (minibuffer-history-forward)))

(defun minibuffer-previous-line-or-history ()
  (interactive)
  (unless (previous-line 1)
    (minibuffer-history-backward)))

(defun minibuffer-complete (&optional word)
  (interactive "*p")
  (do-completion (point-min) (point-max)
		 (minibuffer-completion-type)
		 (minibuffer-completion-list)
		 word
		 *last-command-char*
		 *minibuffer-popup-completion-list*)
  (setq *this-command* 'minibuffer-complete))

(defun minibuffer-complete-word ()
  (interactive "*")
  (minibuffer-complete t))

(defun minibuffer-select-in-filer (dir type)
  "ファイラーで DIR のファイルを選ばせ、それを入力してミニバッファを終わる。
選ばなければミニバッファも中止する。"
  (toggle-ime nil)
  (multiple-value-bind (files result)
      (filer dir (eq type :file-name-list)
	     (minibuffer-dialog-title))
    (unless result
      (quit-recursive-edit t))
    (delete-region (point-min) (point-max))
    (cond ((stringp files)
	   ;; リモートの名前に namestring を使うと、ローカルのパスになってしまう
	   (unless (filer-remote-name-p files)
	     (setq files (namestring files)))
	   (insert files))
	  ((consp files)
	   (insert (car files))
	   (let ((*minibuffer-enable-add-to-menu* nil))
	     (dolist (x (cdr files))
	       (minibuffer-add-history nil x)))))
    (exit-recursive-edit files)))

(defun minibuffer-exit-check ()
  (let ((type (minibuffer-completion-type)))
    (case type
      (:symbol-name
       (when (/= (point-min) (point-max))
	 (exit-recursive-edit)))
      (:exist-buffer-name
       (if (and (= (point-min) (point-max))
		(equal (minibuffer-default) ""))
	   (exit-recursive-edit)
	 t))
      ((:file-name :exist-file-name :file-name-list :directory-name)
       (let ((contents (buffer-substring (point-min) (point-max))))
	 ;; /ssh:HOST:/foo///ssh:HOST2:/bar なら、前の名前を消す
	 (let ((name (remote-file-name-after-cancel contents)))
	   (when name
	     (delete-region (point-min) (point-max))
	     (insert name)
	     (setq contents name)))
	 ;; リモートのディレクトリなら、ローカルと同じようにファイラーで選ばせる
	 (when (and (eq type :file-name-list)
		    (remote-file-name-p contents))
	   (let ((dir (remote-file-operation :minibuffer-directory contents)))
	     (when dir
	       (minibuffer-select-in-filer dir type))
	     (return-from minibuffer-exit-check t)))
	 ;; write-file など、ほかのコマンドではファイラーを使わずに、補完の一覧を
	 ;; 表示する
	 (when (and (not (eq type :directory-name))
		    (remote-directory-name-p contents))
	   (completion-message
	    (do-completion-internal (point-min) (point-max) type nil nil nil nil
				    *minibuffer-popup-completion-list*))
	   (return-from minibuffer-exit-check nil))
	 (if (string-match "[/\\]\\.$" contents)
	     (progn
	       (delete-region (point-min) (point-max))
	       (insert (cwd))
	       (return-from minibuffer-exit-check nil)))
	 (let ((file (namestring contents)))
	   (and (eq type :directory-name)
		(file-directory-p file)
		(progn
		  (delete-region (point-min) (point-max))
		  (insert file)
		  (exit-recursive-edit)))
	   (if (or (file-directory-p file)
		   (wild-pathname-p file))
	       (minibuffer-select-in-filer file type)
	     t))))
      (:integer
       (if (ignore-errors (parse-integer (buffer-substring (point-min) (point-max))
					 :junk-allowed t))
	   t
	 (progn
	   (delete-region (point-min) (point-max))
	   nil)))
      (t t))))

(defun minibuffer-newline (&optional (arg 1))
  (interactive "*")
  (let ((v minibuffer-current-history-variable))
    (if (and (symbolp v) (get v 'minibuffer-reject-newline))
	(ding)
      (let ((*last-command-char* #\LFD))
	(self-insert-command arg)))))

(defun minibuffer-exit ()
  (interactive)
  (and (minibuffer-exit-check)
       (exit-recursive-edit)))

(defun minibuffer-complete-and-exit ()
  (interactive "*")
  (minibuffer-exit-check)
  (let ((status (do-completion-internal (point-min) (point-max)
					(minibuffer-completion-type)
					(minibuffer-completion-list)
					t nil *minibuffer-popup-completion-list*)))
    (if (or (eq status :solo-match)
	    (eq status :not-unique))
	(exit-recursive-edit)
      (completion-message status))))

(defun minibuffer-copy-word ()
  (interactive)
  (let ((point minibuffer-buffer-point)
	(buffer (minibuffer-buffer))
	word)
    (with-set-buffer
      (save-excursion
	(set-buffer buffer)
	(goto-char point)
	(unless (eobp)
	  (setq word
		(buffer-substring point
				  (progn
				    (if (eolp)
					(forward-word 1)
				      (let ((lnum (current-line-number)))
					(forward-word 1)
					(or (= lnum (current-line-number))
					    (progn
					      (goto-line lnum)
					      (goto-eol)))))
				    (point))))
	  (setq point (point)))))
    (when word
      (setq minibuffer-buffer-point point)
      (when (pre-selection-p)
	(delete-region (selection-mark) (selection-point))
	(stop-selection))
      (insert word))))

(defun minibuffer-scroll-other-window ()
  (interactive)
  (let ((w (let ((buffer (find-buffer " *Completion*")))
	     (and buffer (get-buffer-window buffer)))))
    (if w
	(let ((ow (selected-window)))
	  (unwind-protect
	      (progn
		(set-window w)
		(if (pos-visible-in-window-p (point-max))
		    (goto-char (point-min))
		  (next-page)))
	    (set-window ow)))
      (scroll-other-window))))

(defun minibuffer-replace-chars (r1 r2 c1 c2)
  (save-restriction
    (narrow-to-region r1 r2)
    (goto-char (point-min))
    (replace-buffer c1 c2)
    t))

(defun minibuffer-convert-slash-to-backslash-region (from to)
  (interactive "*r")
  (minibuffer-replace-chars from to "/" "\\"))

(defun minibuffer-convert-backslash-to-slash-region (from to)
  (interactive "*r")
  (minibuffer-replace-chars from to "\\" "/"))

(defun minibuffer-define-keymap ()
  (let ((keymap (make-sparse-keymap)))
    (define-key keymap #\Up 'minibuffer-previous-line-or-search-history)
    (define-key keymap #\C-p 'minibuffer-previous-line-or-search-history)
    (define-key keymap #\M-p 'minibuffer-previous-line-or-search-history)
    (define-key keymap #\Down 'minibuffer-next-line-or-search-history)
    (define-key keymap #\C-n 'minibuffer-next-line-or-search-history)
    (define-key keymap #\M-n 'minibuffer-next-line-or-search-history)
    (define-key keymap #\C-r 'minibuffer-isearch-history-backward)
    (define-key keymap #\C-s 'minibuffer-isearch-history-forward)
    (define-key keymap #\C-Up 'minibuffer-previous-line-or-history)
    (define-key keymap #\C-Down 'minibuffer-next-line-or-history)
    (define-key keymap #\Home 'minibuffer-copy-word)
    (define-key keymap #\RET 'minibuffer-exit)
    (define-key keymap #\LFD 'minibuffer-newline)
    (define-key keymap #\C-M-v 'minibuffer-scroll-other-window)
    (define-key keymap #\C-g 'quit-recursive-edit)
    (define-key keymap '(#\ESC #\ESC) 'quit-recursive-edit)
    (define-key keymap '(#\C-c #\\) 'minibuffer-convert-slash-to-backslash-region)
    (define-key keymap '(#\C-c #\/) 'minibuffer-convert-backslash-to-slash-region)
    keymap))

(defvar minibuffer-local-map nil)
(unless minibuffer-local-map
  (setq minibuffer-local-map (minibuffer-define-keymap)))

(defvar minibuffer-local-completion-map nil)
(unless minibuffer-local-completion-map
  (setq minibuffer-local-completion-map (minibuffer-define-keymap))
  (define-key minibuffer-local-completion-map #\TAB 'minibuffer-complete)
  (define-key minibuffer-local-completion-map #\SPC 'minibuffer-complete-word))

(defvar minibuffer-local-must-match-map nil)
(unless minibuffer-local-must-match-map
  (setq minibuffer-local-must-match-map (minibuffer-define-keymap))
  (define-key minibuffer-local-must-match-map #\RET 'minibuffer-complete-and-exit)
  (define-key minibuffer-local-must-match-map #\TAB 'minibuffer-complete)
  (define-key minibuffer-local-must-match-map #\SPC 'minibuffer-complete-word))

(defvar minibuffer-local-command-line-map nil)
(unless minibuffer-local-command-line-map
  (setq minibuffer-local-command-line-map (minibuffer-define-keymap))
  (define-key minibuffer-local-command-line-map #\TAB 'minibuffer-complete))
