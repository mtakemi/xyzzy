;;; -*- Mode: Lisp; Package: user; Encoding: utf-8 -*-
;;; remote-tests.l
;;;
;;; lisp/remote.l (リモートのファイルを扱う拡張の差し込み口) のテスト。
;;; ほかに拡張がなくても動くように、一時フォルダを /fake:x:/ として見せる見本の
;;; 拡張を使う。

(require "grepd")

(defvar *remote-tests-root* nil)
(defvar *remote-tests-calls* nil)

(defun remote-tests--local (name)
  (if (string-match "^/fake:x:/?\\(.*\\)$" name)
      (concat *remote-tests-root* (match-string 1))
    name))

(defun remote-tests--handler (operation &rest args)
  (push operation *remote-tests-calls*)
  (let ((name (car args)))
    (case operation
      (:find-file
       (let ((buffer (ed::find-file-internal (remote-tests--local name))))
	 (set-buffer-display-file-name name buffer)
	 buffer))
      (:write-file
       (write-region (point-min) (point-max) (remote-tests--local name)))
      (:save-buffer-as
       (write-region (point-min) (point-max) (remote-tests--local name))
       (set-buffer-file-name (remote-tests--local name))
       (set-buffer-display-file-name name)
       t)
      (:call-with-local-copy
       (funcall (second args) (remote-tests--local name)))
      (:file-exist-p (file-exist-p (remote-tests--local name)))
      (:connected-p t)
      (:expand-file-name (subseq name (string-match "/fake:" name)))
      (:complete (values (concat name "!") (list "!") ""))
      (:buffer-directory
       (let ((file (ed::buffer-persistent-file-name name)))
	 (and file (string-match "^/fake:.*/" file)
	      (subseq file 0 (match-end 0)))))
      (:filer-copy (list (car args) (second args) (third args) (fourth args)))
      (:filer-merge-pathnames (concat (second args) name))
      (:grep-source
       (let ((files (list "a.txt" "b.txt")))
	 #'(lambda ()
	     (let ((f (pop files)))
	       (and f (values (concat "/fake:x:/" f)
			      #'(lambda ()
				  (insert-file-contents (concat *remote-tests-root* f)))))))))
      (:shell (list :shell name))
      (:terminal-command (list "fake" name)))))

(defmacro with-remote-tests-handler ((&rest files) &body body)
  "/fake: だけが登録された状態で BODY を実行する。FILES は ((名前 中身) ...)。"
  `(with-temp-dirs (dir)
     (let ((*remote-tests-root* (append-trail-slash dir))
	   (*remote-tests-calls* nil)
	   (ed::*remote-file-handlers* nil)
	   (ed::*remote-file-methods-regexp* nil)
	   (ed::*remote-file-prefixes* nil))
       (register-remote-file-handler '("fake") 'remote-tests--handler)
       (dolist (f ',files)
	 (with-open-file (s (concat *remote-tests-root* (first f)) :direction :output)
	   (princ (second f) s)))
       (unwind-protect
	   (save-window-excursion
	     (save-excursion ,@body))
	 (dolist (b (buffer-list))
	   (when (string-match "^/fake:" (or (ed::buffer-persistent-file-name b) ""))
	     (set-buffer-modified-p nil b)
	     (delete-buffer b)))
	 (dolist (f (directory *remote-tests-root* :absolute t))
	   (delete-file f))))))

(defmacro without-remote-tests-handlers (&body body)
  "拡張が何もない状態で BODY を実行する。"
  `(let ((ed::*remote-file-handlers* nil)
	 (ed::*remote-file-methods-regexp* nil)
	 (ed::*remote-file-prefixes* nil))
     ,@body))

;;; 登録と名前

(deftest remote-file-name-p ()
  (with-remote-tests-handler ()
    (mapcar #'(lambda (fn)
		(mapcar #'(lambda (name) (and (funcall fn name) t))
			'("/fake:x:/a" "/fake:x:/a/" "/fake:x" "C:/foo//fake:x:/a" "/ssh:h:/a" "C:/a" nil)))
	    '(remote-file-name-p ed::remote-completion-name-p ed::remote-directory-name-p
	      ed::filer-remote-name-p ed::remote-file-unknown-name-p)))
  => ((t t nil t nil nil nil)
      (t t t t nil nil nil)
      (nil t nil nil nil nil nil)
      (t t nil nil nil nil nil)
      (nil nil nil nil t nil nil)))

(deftest remote-file-name-p-without-handler ()
  "拡張がなければ、どれも普通の名前として扱う"
  (without-remote-tests-handlers
    (mapcar #'(lambda (fn) (and (funcall fn "/fake:x:/a/") t))
	    '(remote-file-name-p ed::remote-completion-name-p ed::remote-directory-name-p
	      ed::filer-remote-name-p remote-buffer-directory)))
  => (nil nil nil nil nil))

(deftest register-remote-file-handler ()
  "同じ方式は置き換え、ほかは残す"
  (without-remote-tests-handlers
    (register-remote-file-handler '("aa" "bb") 'h1)
    (register-remote-file-handler '("bb" "cc") 'h2)
    (values (mapcar #'ed::remote-file-handler '("/aa:x:/" "/bb:x:/" "/cc:x:/"))
	    ed::*remote-file-prefixes*
	    (ed::remote-file-host "/bb:me@x:/a:b")))
  => (h1 h2 h2)
  => ("/aa:" "/bb:" "/cc:")
  => "/bb:me@x:")

(deftest register-remote-file-handler-drive ()
  "ドライブの名前と区別できない名前は登録できない"
  (without-remote-tests-handlers
    (register-remote-file-handler '("c") 'h1))
  !! simple-error)

(deftest remote-file-operation-unknown ()
  (without-remote-tests-handlers
    (remote-file-operation :find-file "/fake:x:/a"))
  !! simple-error)

(deftest remote-files-operation-mixed ()
  "違う拡張のファイルを、一緒には扱わない"
  (without-remote-tests-handlers
    (register-remote-file-handler '("aa") 'h1)
    (register-remote-file-handler '("bb") 'h2)
    (ed::remote-files-operation :filer-copy '("/aa:x:/a" "/bb:x:/")))
  !! simple-error)

;;; 本体のコマンド

(deftest remote-find-file ()
  (with-remote-tests-handler (("a.txt" "abc"))
    (find-file "/fake:x:/a.txt")
    (list (buffer-substring (point-min) (point-max))
	  (ed::buffer-persistent-file-name)
	  (remote-buffer-directory)
	  (ed::grep-default-directory)
	  (eq (selected-buffer) (ed::find-persistent-file-buffer "/fake:x:/a.txt"))))
  => ("abc" "/fake:x:/a.txt" "/fake:x:/" "/fake:x:/" t))

(deftest remote-write-and-insert-file ()
  (with-remote-tests-handler (("a.txt" "abc"))
    (with-temp-buffer
      (insert "xyz")
      (write-file "/fake:x:/b.txt" t)
      (insert-file "/fake:x:/a.txt")
      (insert-file "/fake:x:/b.txt")
      (buffer-substring (point-min) (point-max))))
  => "xyzxyzabc")

(deftest remote-emacs-write-file ()
  (with-remote-tests-handler ()
    (let ((buffer (create-new-buffer "*remote-tests*")))
      (set-buffer buffer)
      (insert "xyz")
      (emacs-write-file "/fake:x:/c.txt")
      (list (ed::buffer-persistent-file-name)
	    (file-exist-p (concat *remote-tests-root* "c.txt")))))
  => ("/fake:x:/c.txt" t))

(deftest remote-complete ()
  (with-remote-tests-handler ()
    (with-temp-buffer
      (insert "/fake:x:/a")
      (ed::do-completion-internal (point-min) (point-max) :file-name)
      (buffer-substring (point-min) (point-max))))
  => "/fake:x:/a!")

(defun remote-tests--tab-with-files (input files &optional (type :file-name-list) word)
  "ルートに FILES があることにして、INPUT を補完したときの、結果、入力、一覧とその前の部分を
返す。FILES が関数なら、代わりに呼ぶ。"
  (let ((original (symbol-function 'ed::*do-completion))
	(shown nil))
    (with-temp-buffer
      (insert input)
      (with-fake-functions
	  ((ed::*do-completion (string type &optional word list)
	     (cond ((eq type :list-ignore-case)
		    (funcall original string type word list))
		   ((functionp files)
		    (funcall files))
		   (t
		    (multiple-value-bind (result list)
			(funcall original (subseq string (string-match "[^/]*$" string))
				 :list-ignore-case word files)
		      (values (if (stringp result) (concat "C:/" result) result)
			      list "C:/")))))
	   (ed::print-completion-list (list prefix &rest args)
	     (setq shown (cons prefix (sort (copy-list list) #'string<)))))
	(list (ed::do-completion-internal (point-min) (point-max) type nil nil word)
	      (buffer-substring (point-min) (point-max))
	      shown)))))

(deftest remote-complete-method ()
  "/方式: の途中も補完する。前の部分は変えない"
  (with-remote-tests-handler ()
    (values (remote-tests--tab-with-files "/fa" nil)
	    (remote-tests--tab-with-files "C:/foo//f" nil)
	    (remote-tests--tab-with-files "C://fake" nil)
	    (remote-tests--tab-with-files "C:/foo//FA" nil :directory-name)
	    (remote-tests--tab-with-files "//sv/share//fa" nil :exist-file-name)
	    (remote-tests--tab-with-files "/fa" nil :file-name t)))
  => (t "/fake:" nil)
  => (t "C:/foo//fake:" nil)
  => (t "C://fake:" nil)
  => (t "C:/foo//fake:" nil)
  => (t "//sv/share//fake:" nil)
  => (t "/fake:" nil))

(deftest remote-complete-method-and-files ()
  "同じ名前で始まるファイルがあれば、両方を候補にする"
  (with-remote-tests-handler ()
    (flet ((tab (input)
	     (remote-tests--tab-with-files input '("fake.txt" "fake-d/" "other"))))
      (values (tab "C:/foo//f")
	      (tab "C:/foo//fake")
	      (tab "C:/foo//fake.")
	      (tab "/o")
	      (tab "/zz")
	      (remote-tests--tab-with-files "/fake" '("fake")))))
  => (t "C:/foo//fake" nil)
  => (t "C:/foo//fake" ("C:/foo//" "fake-d/" "fake.txt" "fake:"))
  => (t "C:/fake.txt" nil)
  => (t "C:/other" nil)
  => (:no-match "/zz" nil)
  => (:not-unique "/fake" ("/" "fake" "fake:")))

(deftest remote-complete-method-not-root ()
  "普通のパスの途中、サーバーの名前、/ だけの入力、方式の名前でないものは、今までどおり"
  (with-remote-tests-handler ()
    (mapcar #'(lambda (input)
		(let ((n (remote-tests--tab-with-files input '("fake.txt"))))
		  (list (second n) (third n))))
	    '("C:/fa" "C:/foo/fa" "fa" "//fa" "C:/foo//" "/" "C:/foo//fakes" "C:/foo//.f")))
  => (("C:/fake.txt" nil) ("C:/fake.txt" nil) ("C:/fake.txt" nil) ("C:/fake.txt" nil)
      ("C:/fake.txt" nil) ("C:/fake.txt" nil) ("C:/foo//fakes" nil) ("C:/foo//.f" nil)))

(deftest remote-complete-method-without-handler ()
  (without-remote-tests-handlers
    (remote-tests--tab-with-files "C:/foo//fa" '("fake.txt")))
  => (t "C:/fake.txt" nil))

(deftest remote-complete-method-file-error ()
  "ドライブを読めなくても、方式の名前は補完する。方式の名前でなければ、エラーのまま"
  (with-remote-tests-handler ()
    (let ((files #'(lambda () (error "not ready"))))
      (values (remote-tests--tab-with-files "Q:/foo//fa" files)
	      (handler-case (remote-tests--tab-with-files "Q:/foo//x" files)
		(simple-error () :error)))))
  => (t "Q:/foo//fake:" nil)
  => :error)

(deftest remote-file-name-substitute ()
  "リモートの名前のあとに続けて入力した名前。ローカルの名前や Emacs の TRAMP と同じ"
  (with-remote-tests-handler ()
    (register-remote-file-handler '("loc") 'remote-tests--handler :local t)
    (let ((r nil))
      (dolist (x '(;; 同じホストのルートから
		   ("/fake:x:/a//b/c" "/fake:x:/b/c") ("/fake:x:/a//b//c" "/fake:x:/c")
		   ("/fake:x://b" "/fake:x:/b") ("/fake:x:/a//" "/fake:x:/")
		   ("/fake:x:~/a//b" "/fake:x:/b") ("/fake:x:a//b" "/fake:x:/b")
		   ("/fake:x:/a//fake:y:/b" "/fake:x:/fake:y:/b") ("/fake:x:/a//C:/b" "/fake:x:/C:/b")
		   ("C:/foo//fake:x:/a//b" "C:/foo//fake:x:/b")
		   ;; 同じホストのホームから
		   ("/fake:x:/a/~/b" "/fake:x:~/b") ("/fake:x:/a//b/~/c" "/fake:x:~/c")
		   ("/fake:x:/a/~/b//c" "/fake:x:/c")
		   ;; 打ち消して、ローカルか別のホストにする
		   ("/fake:x:/a///b" "/b") ("/fake:x:/a////b" "/b") ("/fake:x:///b" "/b")
		   ("/fake:x:/a///" "/") ("/fake:x:/a//b///c" "/c")
		   ("/fake:x:/a//~/b" "~/b") ("/fake:x:/a///~/b" "~/b")
		   ("/fake:x:/a///C:/b" "C:/b") ("/fake:x:/a////C:/b" "C:/b")
		   ("/fake:x:/a///fake:y:/b" "/fake:y:/b") ("/fake:x:/a////fake:y:" "/fake:y:")
		   ("/fake:x:/a///fake:y:/b//c" "/fake:y:/c")
		   ("/fake:x:/a///fake:y:/b///fake:z:" "/fake:z:")
		   ("/fake:x:/a///loc::C:/b//c" "/loc::C:/b//c")
		   ;; sudo するユーザーは変えない
		   ("/fake:x|sudo:u@x:/a//b" "/fake:x|sudo:u@x:/b")
		   ("/fake:x|sudo::/a//b" "/fake:x|sudo::/b")
		   ("/fake:me@x#22|sudo:u@:/a/~/b" "/fake:me@x#22|sudo:u@:~/b")
		   ;; 変えないもの
		   ("/fake:x:/a/b" nil) ("/fake:x:" nil) ("/fake:x:/" nil) ("/fake:x:~/a" nil)
		   ("/fake:x:/fake:y:/b" nil) ("/fake:x:/a/fake:y:/b" nil)
		   ("/fake:x:/a/~b" nil) ("/fake:x:/a/b~/c" nil) ("/fake:x:/a/~" nil)
		   ("/fake:x|sudo:u@x:/a" nil)
		   ("/loc::C:/a//b" nil) ("/loc:://sv/share" nil) ("/fake:x" nil) ("/fake:" nil)
		   ("C:/a//b" nil) ("//sv/share" nil) ("C:/foo///fake:y:/b" nil) ("" nil)))
	(let ((v (ed::remote-file-name-substitute (first x))))
	  (unless (equal v (second x))
	    (push (list (first x) v) r))))
      r))
  => nil)

(deftest remote-file-name-substitute-without-handler ()
  (without-remote-tests-handlers
    (ed::remote-file-name-substitute "/fake:x:/a//b"))
  => nil)

(deftest remote-complete-substitute ()
  "補完すると、前の部分を消して、あとの名前で補完する"
  (with-remote-tests-handler ()
    (values (remote-tests--tab-with-files "/fake:x:/a//b" nil)
	    (remote-tests--tab-with-files "/fake:x:/a/~/b" nil)
	    (remote-tests--tab-with-files "/fake:x:/a///fake:y:/b" nil)
	    (remote-tests--tab-with-files "/fake:x:/a//fake:y:/b" nil)
	    (remote-tests--tab-with-files "/fake:x:/a///f" nil)
	    (remote-tests--tab-with-files "/fake:x:///fake" '("fake.txt"))
	    (remote-tests--tab-with-files "/fake:x:/a///o" '("other"))
	    (remote-tests--tab-with-files "/fake:x:/a/f" nil)))
  => (t "/fake:x:/b!" nil)
  => (t "/fake:x:~/b!" nil)
  => (t "/fake:y:/b!" nil)
  => (t "/fake:x:/fake:y:/b!" nil)
  => (t "/fake:" nil)
  => (t "/fake" ("/" "fake.txt" "fake:"))
  => (t "C:/other" nil)
  => (t "/fake:x:/a/f!" nil))

(deftest remote-complete-substitute-other-types ()
  "ファイル名でない補完では、何も消さない"
  (with-remote-tests-handler ()
    (with-temp-buffer
      (insert "/fake:x:/a///fake:y:/b")
      (ed::do-completion-internal (point-min) (point-max) :list '("z"))
      (buffer-substring (point-min) (point-max))))
  => "/fake:x:/a///fake:y:/b")

(defvar *remote-tests-read* nil)

(defun remote-tests-read-file ()
  (interactive)
  (setq *remote-tests-read*
	(read-file-name "Test: " :default "/fake:x:/a/")))

(deftest remote-substitute-in-minibuffer ()
  "最初に入っている /fake:x:/a/ のあとに入力して RET を押したとき"
  (with-remote-tests-handler ()
    (mapcar #'(lambda (input)
		(command-execute (concat (string #\ESC) "xremote-tests-read-file" (string #\RET)
					 input (string #\RET)))
		*remote-tests-read*)
	    '("b" "/b" "~/b" "/fake:y:/b" "//fake:y:/b" "//zzz" "//C:/zzz")))
  => ("/fake:x:/a/b" "/fake:x:/b" "/fake:x:~/b" "/fake:x:/fake:y:/b" "/fake:y:/b" "/zzz" "C:/zzz"))

(deftest remote-complete-wildcard ()
  "拡張が返した候補を * で絞り込む。/方式:場所: の直後と、: を含む名前も扱う"
  (with-remote-tests-handler ()
    (flet ((tab (input names)
	     (with-temp-buffer
	       (insert input)
	       (let ((shown nil))
		 (with-fake-functions
		     ((remote-tests--handler (op string &rest args)
			(if (string-match "[*?]" string)
			    :no-match
			  (if names (values string names string) :error)))
		      (ed::print-completion-list (list prefix &rest args)
			(setq shown (cons prefix list))))
		   (list (ed::do-completion-internal (point-min) (point-max) :file-name-list)
			 (buffer-substring (point-min) (point-max))
			 shown))))))
      (values (tab "/fake:x:/d/*.c" (quote ("a.c" "b.c" "b.h")))
	      (tab "/fake:x:*.c" (quote ("a.c" "b.h")))
	      (tab "C:/foo//fake:x:/a:*" (quote ("a:1" "b")))
	      (tab "/fake:x*" (quote ("a")))
	      (tab "/fake:x:/*" nil))))
  => (t "/fake:x:/d/*.c" ("/fake:x:/d/" "a.c" "b.c"))
  => (t "/fake:x:a.c" nil)
  => (t "C:/foo//fake:x:/a:1" nil)
  => (:no-match "/fake:x*" nil)
  => (:error "/fake:x:/*" nil))

(deftest remote-filer-functions ()
  (with-remote-tests-handler ()
    (list (ed::filer-merge-pathnames "b" "/fake:x:/a/")
	  (ed::filer-merge-pathnames "b" "C:/a/")
	  (ed::filer-remote-operation :filer-copy '("C:/a" "/fake:x:/") '("C:/a") "/fake:x:/" 3 nil)))
  => ("/fake:x:/a/b" "C:/a/b" (("C:/a") "/fake:x:/" 3 nil)))

(deftest remote-grep ()
  (with-remote-tests-handler (("a.txt" "foo") ("b.txt" "bar"))
    (let ((ed::*grep-regexp-search* nil) (ed::*grep-subdir* nil))
      (declare (special ed::*grep-regexp-search* ed::*grep-subdir*))
      (ed::scan-files "bar" (quote ("*")) "/fake:x:/" nil)
      (set-buffer "*grep*")
      (prog1 (and (progn (goto-char (point-min)) (scan-buffer "/fake:x:/b.txt")) t)
	(delete-buffer "*grep*"))))
  => t)

(deftest remote-grep-scan-files-1-wrapped ()
  "拡張 (xdoc2txt など) が scan-files-1 を 0.2.2.235 と同じ 4 引数の関数で包んでいても、中身を渡せる"
  (with-remote-tests-handler (("a.txt" "foo") ("b.txt" "bar"))
    (let ((ed::*grep-regexp-search* nil) (ed::*grep-subdir* nil)
	  (original #'ed::scan-files-1)
	  (files nil))
      (declare (special ed::*grep-regexp-search* ed::*grep-subdir*))
      (with-fake-functions
	  ((ed::scan-files-1 (file pattern buffer scanner)
	     (push file files)
	     (funcall original file pattern buffer scanner)))
	(flet ((grep (async)
		 (ed::scan-files "bar" (quote ("*")) "/fake:x:/" async)
		 (set-buffer "*grep*")
		 (let ((limit (+ (get-internal-real-time) (* 10 internal-time-units-per-second))))
		   (while (and ed::async-grep-timer-callback
			       (< (get-internal-real-time) limit))
		     (do-events)
		     (sleep-for 0.01)))
		 (prog1 (list (buffer-substring (point-min) (point-max))
			      (and (gethash "/fake:x:/b.txt" ed::*find-error-remote-files*) t))
		   (ed::stop-async-grep)
		   (delete-buffer "*grep*"))))
	  (values (grep nil) (grep t) (reverse files))))))
  => ("/fake:x:/b.txt:1:bar\n" t)
  => ("/fake:x:/b.txt:1:bar\n" t)
  => ("/fake:x:/a.txt" "/fake:x:/b.txt" "/fake:x:/a.txt" "/fake:x:/b.txt"))

(deftest remote-grep-scan-files-sync-async-wrapped ()
  "scan-files-sync / scan-files-async を 0.2.2.235 と同じ 6 引数の関数で包んでいても、
リモートのファイルを調べる。フックなどから呼んだ Grep には、リモートのファイルを見せない"
  (with-remote-tests-handler (("a.txt" "foo") ("b.txt" "bar"))
    (let* ((ed::*grep-regexp-search* nil) (ed::*grep-subdir* nil)
	   (sync-definition #'ed::scan-files-sync)
	   (async-definition #'ed::scan-files-async)
	   (sources nil)
	   (ed::*before-grepd-hook* (list #'(lambda (&rest args)
					      (push ed::*scan-files-source* sources)))))
      (declare (special ed::*grep-regexp-search* ed::*grep-subdir* ed::*before-grepd-hook*
			ed::*scan-files-source*))
      (with-fake-functions
	  ((ed::scan-files-sync (pattern buffer temp scanner file dir)
	     (funcall sync-definition pattern buffer temp scanner file dir))
	   (ed::scan-files-async (pattern buffer temp scanner file dir)
	     (funcall async-definition pattern buffer temp scanner file dir)))
	(flet ((grep (async)
		 (ed::scan-files "bar" (quote ("*")) "/fake:x:/" async)
		 (set-buffer "*grep*")
		 (let ((limit (+ (get-internal-real-time) (* 10 internal-time-units-per-second))))
		   (while (and ed::async-grep-timer-callback
			       (< (get-internal-real-time) limit))
		     (do-events)
		     (sleep-for 0.01)))
		 (prog1 (buffer-substring (point-min) (point-max))
		   (ed::stop-async-grep)
		   (delete-buffer "*grep*"))))
	  (values (grep nil) (grep t) sources ed::*scan-files-source*)))))
  => "/fake:x:/b.txt:1:bar\n"
  => "/fake:x:/b.txt:1:bar\n"
  => (nil nil)
  => nil)

(deftest remote-shell-and-terminal ()
  "シェルと端末は、拡張に任せる"
  (with-remote-tests-handler (("a.txt" "abc"))
    (find-file "/fake:x:/a.txt")
    (let ((command nil))
      (require "terminal")
      (with-fake-functions ((ed::terminal-windows-terminal () nil)
			    (call-process (line &rest args) (setq command line)))
	(open-terminal))
      (require "shell")
      (list (shell) command)))
  => ((:shell "/fake:x:/") "fake /fake:x:/"))

(deftest wsl-shell-without-handler ()
  "WSL のシェルを扱う拡張がなければ、ローカルのシェルを開く"
  (without-remote-tests-handlers
    (let ((command nil))
      (require "shell")
      (with-fake-functions ((default-directory (&optional buffer) "//wsl$/Ubuntu/etc/")
			    (make-process (line &rest args) (setq command line)))
	(save-window-excursion
	  (save-excursion
	    (unwind-protect
		(shell)
	      (delete-buffer "*Shell*")))))
      (and (stringp command) t)))
  => t)

(deftest session-keeps-names-without-handler ()
  "拡張を読み込んでいなければ、開かずに、セッションの記録に残す"
  (without-remote-tests-handlers
    (let ((ed::*session-unopened-remote-info* nil))
      (ed::restore-buffer-info '(("/fake:x:/a" 0 text-mode nil)))
      (mapcar #'car ed::*session-unopened-remote-info*)))
  => ("/fake:x:/a"))
