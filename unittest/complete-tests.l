;;; -*- Mode: Lisp; Package: user; Encoding: utf-8 -*-

(deftest *do-completion-matched-list-order ()
  (*do-completion "1" :list nil '("100" "12" "123" "222" "111" "333" "11"))
  => "1"
  => ("11" "111" "123" "12" "100")
  => nil)

;;; ファイル名の補完での * と ? による絞り込み

(defmacro with-complete-tests-files ((dir &rest files) &body body)
  "空の FILES (末尾が / ならディレクトリ) のある一時フォルダを DIR にして、BODY を実行する。"
  `(let ((,dir (append-trail-slash (make-temp-file-name nil nil nil t))))
     (unwind-protect
	 (progn
	   (dolist (f ',files)
	     (if (string-match "/$" f)
		 (create-directory (concat ,dir f))
	       (with-open-file (s (concat ,dir f) :direction :output))))
	   ,@body)
       (dolist (f (directory ,dir :absolute t))
	 (if (file-directory-p f)
	     (delete-directory f)
	   (delete-file f)))
       (delete-directory ,dir))))

(defun complete-tests--tab (dir input &optional (type :file-name-list))
  "DIR のあとに INPUT を入力して補完したときの、結果、DIR を除いた入力、表示する一覧
を返す。"
  (let ((shown nil))
    (with-temp-buffer
      (insert dir input)
      (let ((result (with-fake-functions ((ed::print-completion-list
					   (list prefix &rest args)
					   (setq shown (cons (string= prefix (subseq (concat dir input) 0 (length prefix)))
							     (sort (copy-list list) #'string<)))))
		      (ed::do-completion-internal (point-min) (point-max) type))))
	(list result
	      (subseq (buffer-substring (point-min) (point-max)) (length dir))
	      shown)))))

(deftest complete-wildcard-list ()
  "2 つ以上あれば、入力を変えずに一覧を表示する"
  (with-complete-tests-files (dir "a.c" "b.c" "b.h" "c.c/" "日本 語.c" ".x.c")
    (values (complete-tests--tab dir "*.c")
	    (complete-tests--tab dir "?.C")
	    (complete-tests--tab dir "b*")
	    (complete-tests--tab dir "*.c" :directory-name)))
  => (t "*.c" (t "a.c" "b.c" "c.c/" "日本 語.c"))
  => (t "?.C" (t "a.c" "b.c" "c.c/"))
  => (t "b*" (t "b.c" "b.h"))
  => (t "c.c/" nil))

(deftest complete-wildcard-solo ()
  "1 つなら、それに置き換える"
  (with-complete-tests-files (dir "a.c" "日本 語.txt" "sub/")
    (values (complete-tests--tab dir "*.c")
	    (complete-tests--tab dir "*本*")
	    (complete-tests--tab dir "s*")
	    (complete-tests--tab (concat "C:/foo/" dir) "*.c")))
  => (t "a.c" nil)
  => (t "日本 語.txt" nil)
  => (t "sub/" nil)
  => (t "a.c" nil))

(deftest complete-wildcard-no-match ()
  (with-complete-tests-files (dir "a.c")
    (values (complete-tests--tab dir "*.h")
	    (complete-tests--tab dir "x")))
  => (:no-match "*.h" nil)
  => (:no-match "x" nil))

(deftest complete-wildcard-dot-files ()
  ". で始まる名前は、. から入力したときだけ候補にする。./ と ../ は候補にしない"
  (with-complete-tests-files (dir ".x.c" ".y.c" "a.c" "b.c")
    (values (complete-tests--tab dir ".*")
	    (complete-tests--tab dir "*")))
  => (t ".*" (t ".x.c" ".y.c"))
  => (t "*" (t "a.c" "b.c")))

(deftest complete-wildcard-ignored-extensions ()
  "候補にしない拡張子のファイルは、それだけに一致するときに候補にする"
  (with-complete-tests-files (dir "a.l" "a.lc" "b.lc")
    (let ((ignored-extensions '(".lc")))
      (declare (special ignored-extensions))
      (values (complete-tests--tab dir "*.l*")
	      (complete-tests--tab dir "*.lc"))))
  => (t "a.l" nil)
  => (t "*.lc" (t "a.lc" "b.lc")))

(deftest complete-wildcard-only-file-names ()
  "ファイル名以外の補完では、* は普通の文字のまま"
  (with-temp-buffer
    (insert "a*")
    (values (ed::do-completion-internal (point-min) (point-max) :list '("ab" "ac"))
	    (buffer-substring (point-min) (point-max))))
  => :no-match
  => "a*")

(deftest complete-wildcard-start ()
  (mapcar #'ed::completion-wildcard-start
	  '("*.c" "C:/a/b?" "C:*.c" "a\\*.c" "C:/*/a.c" "C:/a/" "" "a.c"))
  => (0 5 2 2 nil nil nil nil))

(deftest complete-wildcard-select-from-list ()
  "一覧の候補を RET で選ぶと、入力を置き換える。入力を変えたあとは選べない"
  (with-complete-tests-files (dir "a.c" "b.c")
    (flet ((choose (edit)
	     (let ((buffer (get-buffer-create "*complete-tests*")))
	       (save-window-excursion
		 (unwind-protect
		     (progn
		       (set-buffer buffer)
		       (erase-buffer buffer)
		       (insert dir "*.c")
		       (ed::do-completion-internal (point-min) (point-max) :file-name)
		       (insert edit)
		       (pop-to-buffer " *Completion*")
		       (goto-line 3)
		       (goto-column 40)
		       (handler-case (ed::completion-list-copy)
			 (error () nil))
		       (set-buffer buffer)
		       (subseq (buffer-substring (point-min) (point-max)) (length dir)))
		   (delete-buffer buffer))))))
      (values (choose "") (choose "x"))))
  => "b.c"
  => "*.cx")

(deftest complete-wildcard-find-file ()
  "C-x C-f で TAB を押して、1 つに決まったファイルを開く"
  (with-complete-tests-files (dir "only.zzz" "b.c")
    (save-window-excursion
      (save-excursion
	(command-execute (concat (string #\C-x) (string #\C-f) (string #\C-a) (string #\C-k)
				 dir "*.zzz" (string #\TAB) (string #\RET)))
	(prog1 (file-namestring (get-buffer-file-name))
	  (delete-buffer (selected-buffer))))))
  => "only.zzz")
