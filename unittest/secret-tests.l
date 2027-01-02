;;; -*- Mode: Lisp; Package: user; Encoding: utf-8 -*-
;;; secret-tests.l
;;;
;;; パスワードなどの入力と、期限つきの記憶 (lisp/secret.l) のテスト。

(require "secret")

(defmacro with-secret-tests ((&key (enable t) (expiry 7200)) &body body)
  "空の表で BODY を実行する。現在の時刻は now。"
  `(let ((ed::*secret-table* (make-hash-table :test #'equal))
	 (*secret-cache* ,enable)
	 (*secret-cache-expiry* ,expiry)
	 (*clear-secrets-hook* nil)
	 (now 1000))
     (with-fake-functions ((get-universal-time () now))
       ,@body)))

(defmacro with-secret-tests-keys (keys &body body)
  "read-char が KEYS を順に返すようにして BODY を実行する。表示したものを shown に、
si:set-kbd-secret-mode の引数を modes に集める。"
  `(let ((keys ,keys) (shown nil) (modes nil))
     (with-fake-functions ((read-char (&rest args) (pop keys))
			   (si:set-kbd-secret-mode (flag) (push flag modes) nil)
			   (minibuffer-prompt (fmt &rest args)
			     (push (apply #'format nil fmt args) shown)))
       ,@body)))

(deftest read-secret-string-hides-input ()
  "入力した文字は * で表示し、C-h で 1 文字、C-u ですべて消し、RET で終わる"
  (with-secret-tests-keys (list #\x #\C-u #\a #\b #\C-h #\c #\SPC #\d #\RET)
    (values (read-secret-string "pw:")
	    (reverse shown)
	    (reverse modes)))
  => "ac d"
  => ("pw: " "pw: *" "pw: " "pw: *" "pw: **" "pw: *" "pw: **" "pw: ***" "pw: ****")
  => (t nil))

(deftest read-secret-string-show ()
  ":show なら、そのまま表示し、記録も止めない"
  (with-secret-tests-keys (list #\m #\e #\RET)
    (values (read-secret-string "user:" :show t) (reverse shown) modes))
  => "me"
  => ("user: " "user: m" "user: me")
  => nil)

(deftest read-secret-string-quit ()
  "C-g やエラーでやめても、記録を止めたままにしない"
  (list (with-secret-tests-keys (list #\a #\C-g)
	  (list (handler-case (read-secret-string "pw:") (quit () :quit))
		(reverse modes)))
	(with-secret-tests-keys nil
	  (with-fake-functions ((read-char (&rest args) (error "x")))
	    (list (handler-case (read-secret-string "pw:") (error () :error))
		  (reverse modes)))))
  => ((:quit (t nil)) (:error (t nil))))

(defun secret-tests-paste (clipboard keys &rest args)
  "クリップボードが CLIPBOARD のときに KEYS を入力した結果と、最後の表示を返す。本物の
クリップボードは使わない。"
  (with-secret-tests-keys keys
    (with-fake-functions ((get-clipboard-data () clipboard))
      (list (apply #'read-secret-string "pw:" args) (car shown)))))

(deftest read-secret-string-paste-keys ()
  "C-y、C-v、S-Insert で貼り付ける。隠すときは * で、:show ならそのまま表示する"
  (list (mapcar #'(lambda (key) (secret-tests-paste "a b" (list key #\RET)))
		(list #\C-y #\C-v #\S-Insert))
	(secret-tests-paste "a b" (list #\C-y #\RET) :show t))
  => ((("a b" "pw: ***") ("a b" "pw: ***") ("a b" "pw: ***"))
      ("a b" "pw: a b")))

(deftest read-secret-string-paste-and-type ()
  "手で入力した文字の末尾に加える。C-h は 1 文字、C-u はすべて消す"
  (list (secret-tests-paste "bc" (list #\a #\C-y #\d #\C-v #\RET))
	(secret-tests-paste "bc" (list #\a #\C-y #\C-h #\d #\RET))
	(secret-tests-paste "bc" (list #\a #\C-y #\C-u #\C-y #\RET))
	(secret-tests-paste "日本" (list #\C-y #\RET)))
  => (("abcdbc" "pw: ******") ("abd" "pw: ***") ("bc" "pw: **") ("日本" "pw: **")))

(deftest read-secret-string-paste-trailing-newline ()
  "末尾の改行は除く"
  (mapcar #'(lambda (newlines)
	      (car (secret-tests-paste (concat "ab" (coerce newlines 'string))
				       (list #\C-y #\RET))))
	  '((#\LFD) (#\RET) (#\RET #\LFD) (#\LFD #\LFD)))
  => ("ab" "ab" "ab" "ab"))

(deftest read-secret-string-paste-rejected ()
  "途中の改行や使えない文字があれば、何も加えず、中身を出さずに理由を次のキーまで表示する"
  (mapcar #'(lambda (clipboard)
	      (with-secret-tests-keys (list #\x #\C-y #\z #\RET)
		(with-fake-functions ((get-clipboard-data () clipboard))
		  (list (read-secret-string "pw:") (reverse shown)))))
	  (list (format nil "ab~%cd") (concat "ab" (string #\RET) "cd")
		(concat "ab" (string #\TAB)) (concat (string #\ESC) "ab")))
  => (("xz" ("pw: " "pw: *" "pw: *  [途中に改行があるので貼り付けません]" "pw: **"))
      ("xz" ("pw: " "pw: *" "pw: *  [途中に改行があるので貼り付けません]" "pw: **"))
      ("xz" ("pw: " "pw: *" "pw: *  [使えない文字があるので貼り付けません]" "pw: **"))
      ("xz" ("pw: " "pw: *" "pw: *  [使えない文字があるので貼り付けません]" "pw: **"))))

(deftest read-secret-string-paste-empty ()
  "クリップボードが空、文字列でない、改行だけのときは、何も起こさずに続ける"
  (mapcar #'(lambda (clipboard)
	      (secret-tests-paste clipboard (list #\x #\C-y #\RET)))
	  (list nil "" (string #\LFD)))
  => (("x" "pw: *") ("x" "pw: *") ("x" "pw: *")))

(deftest read-secret-string-paste-leaves-no-trace ()
  "貼り付けても、キルリングは変わらず、記録を止めた状態も元に戻る"
  (let ((ring (copy-tree ed::*kill-ring*)))
    (with-secret-tests-keys (list #\C-y #\RET)
      (with-fake-functions ((get-clipboard-data () "secret-paste"))
	(list (read-secret-string "pw:")
	      (reverse modes)
	      (equal ring ed::*kill-ring*)))))
  => ("secret-paste" (t nil) t))

(deftest read-secret-string-dialog ()
  "ファイラーが開いていれば、ダイアログで聞く。隠すときだけ ES_PASSWORD を付ける"
  (let ((dialogs nil) (answer t))
    (with-fake-functions
	((dialog-box (template init handlers)
	   (push (list (second (assoc :caption (nthcdr 5 template)))
		       (logtest #x20 (fourth (find :edit (cdr (assoc :control (nthcdr 5 template)))
						   :key #'car))))
		 dialogs)
	   (values answer '((ed::text . "pw")))))
      (with-fake-functions ((filer-modal-p () t))
	(list (read-secret-string "pw:" :caption "題名")
	      (read-secret-string "user:" :show t)
	      (progn (setq answer nil)
		(handler-case (read-secret-string "pw:") (quit () :quit)))
	      (reverse dialogs)))))
  => ("pw" "pw" :quit (("題名" t) ("xyzzy" nil) ("xyzzy" t))))

(deftest read-secret-string-not-recorded-in-macro ()
  "本物のキーボードマクロの記録中でも、秘密の文字は残らない。前の状態に戻る"
  (let ((mode (si:set-kbd-secret-mode nil)))
    (unwind-protect
	(let ((inside nil) (keys (list #\a #\RET)))
	  (with-fake-functions ((read-char (&rest args)
				  (setq inside (si:set-kbd-secret-mode t))
				  (pop keys)))
	    (read-secret-string "pw:"))
	  (list inside (si:set-kbd-secret-mode nil)))
      (si:set-kbd-secret-mode mode)))
  => (t nil))

(deftest secret-put-and-get ()
  "GROUP ごとに分かれ、1 つずつ忘れられる"
  (with-secret-tests ()
    (list (secret-get :a "k")
	  (secret-put :a "k" "1")
	  (secret-put :b "k" "2")
	  (list (secret-get :a "k") (secret-get :b "k") (secret-get :a "K"))
	  (secret-keys :a)
	  (and (secret-forget :a "k") t)
	  (list (secret-get :a "k") (secret-get :b "k") (secret-keys :a))))
  => (nil t t ("1" "2" nil) ("k") t (nil "2" nil)))

(deftest secret-expiry ()
  "期限が切れたら、そのキーを使わなくても表から消える。nil なら忘れない"
  (with-secret-tests ()
    (secret-put :a "k" "1")
    (setq now (+ 1000 7199))
    (let ((before (secret-get :a "k")))
      (setq now (+ 1000 7200))
      (list before
	    (progn (secret-get :b "other") (hash-table-count ed::*secret-table*))
	    (let ((*secret-cache-expiry* nil))
	      (secret-put :a "k" "2")
	      (setq now 100000000)
	      (secret-get :a "k")))))
  => ("1" 0 "2"))

(deftest secret-cache-disabled ()
  "*secret-cache* が nil なら、覚えず、覚えているものも使わない"
  (with-secret-tests ()
    (secret-put :a "old" "1")
    (let ((*secret-cache* nil))
      (list (secret-put :a "k" "2") (secret-get :a "k") (secret-get :a "old")
	    (secret-keys :a) (hash-table-count ed::*secret-table*))))
  => (nil nil nil nil 1))

(deftest clear-secrets ()
  "すべての GROUP を忘れて、フックを呼ぶ"
  (with-secret-tests ()
    (let ((called nil))
      (secret-put :a "k" "1")
      (secret-put :b "k" "2")
      (add-hook '*clear-secrets-hook* #'(lambda () (setq called (hash-table-count ed::*secret-table*))))
      (list (clear-secrets) called (secret-get :b "k"))))
  => (t 0 nil))
