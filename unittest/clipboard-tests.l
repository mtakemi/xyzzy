;;; -*- Mode: Lisp; Package: user; Encoding: utf-8 -*-
;;;
;;; This file is part of xyzzy.
;;;
;;; クリップボードへのコピーと貼り付けのテスト
;;;
;;; 使っている人のクリップボードを書き換えてしまうので、環境変数 XYZZY_TEST_CLIPBOARD を
;;; 設定したときだけ実行する (CI では設定している)。設定しなければ、何もせずに成功する。

(require "foreign")

(c:define-dll-entry c:int clipboard-tests--open (c:void*) "user32" "OpenClipboard")
(c:define-dll-entry c:int clipboard-tests--close () "user32" "CloseClipboard")
(c:define-dll-entry c:int clipboard-tests--empty () "user32" "EmptyClipboard")
(c:define-dll-entry c:void* clipboard-tests--get (c:int) "user32" "GetClipboardData")
(c:define-dll-entry c:void* clipboard-tests--set (c:int c:void*) "user32" "SetClipboardData")
(c:define-dll-entry c:int clipboard-tests--register (c:void*) "user32" "RegisterClipboardFormatA")
(c:define-dll-entry c:void* clipboard-tests--alloc (c:int c:size_t) "kernel32" "GlobalAlloc")
(c:define-dll-entry c:void* clipboard-tests--lock (c:void*) "kernel32" "GlobalLock")
(c:define-dll-entry c:int clipboard-tests--unlock (c:void*) "kernel32" "GlobalUnlock")
(c:define-dll-entry c:void* clipboard-tests--move (c:void* c:void* c:size_t) "kernel32" "RtlMoveMemory")

(defconstant *clipboard-tests-cf-text* 1)
(defconstant *clipboard-tests-cf-unicodetext* 13)
(defconstant *clipboard-tests-gmem-moveable* 2)

(defmacro clipboard-tests--run (expected &body body)
  "クリップボードを使ってよければ BODY を実行する。そうでなければ EXPECTED を返す。"
  `(if (si:getenv "XYZZY_TEST_CLIPBOARD")
       (let ((*clipboard-char-encoding* *encoding-sjis*))
	 (declare (special *clipboard-char-encoding*))
	 ,@body)
     ,expected))

(defmacro clipboard-tests--with-clipboard (&body body)
  `(progn
     (dotimes (i 50)
       (unless (zerop (clipboard-tests--open 0))
	 (return))
       (sleep-for 0.02))
     (unwind-protect
	 (progn ,@body)
       (clipboard-tests--close))))

(defun clipboard-tests--units (format unit)
  "クリップボードの FORMAT のデータを、UNIT バイトずつの数のリストで返す。"
  (clipboard-tests--with-clipboard
    (let ((handle (clipboard-tests--get format)))
      (unless (zerop handle)
	(let ((p (clipboard-tests--lock handle))
	      (chunk (si:make-chunk nil 2))
	      (units nil))
	  (loop
	    (clipboard-tests--move chunk p unit)
	    (let ((n (if (= unit 1) (si:unpack-uint8 chunk 0) (si:unpack-uint16 chunk 0))))
	      (when (zerop n)
		(return))
	      (push n units))
	    (setq p (+ p unit)))
	  (clipboard-tests--unlock handle)
	  (nreverse units))))))

(defun clipboard-tests--put (format bytes)
  "ほかのプログラムのように、FORMAT のデータ BYTES だけをクリップボードに置く。"
  (let* ((handle (clipboard-tests--alloc *clipboard-tests-gmem-moveable* (length bytes)))
	 (p (clipboard-tests--lock handle))
	 (chunk (si:make-chunk nil 1)))
    (dolist (b bytes)
      (si:pack-uint8 chunk 0 b)
      (clipboard-tests--move p chunk 1)
      (incf p))
    (clipboard-tests--unlock handle)
    (clipboard-tests--with-clipboard
      (clipboard-tests--empty)
      (clipboard-tests--set format handle))))

;; 0.2.2.235 から、既定では Shift_JIS のテキストだけだったので、絵文字などが失われていた
(deftest clipboard-copy-emoji-unicode ()
  (clipboard-tests--run '(#x61 #xd83d #xdca6 #x62)
    (copy-to-clipboard "a💦b")
    (clipboard-tests--units *clipboard-tests-cf-unicodetext* 2))
  => (#x61 #xd83d #xdca6 #x62))

;; 内部のコードを出さない
(deftest clipboard-copy-emoji-text ()
  (clipboard-tests--run '(#x61 #x3f #x62)
    (copy-to-clipboard "a💦b")
    (clipboard-tests--units *clipboard-tests-cf-text* 1))
  => (#x61 #x3f #x62))

(deftest clipboard-copy-sjis ()
  (clipboard-tests--run '((#x3042 #x31 #xd #xa) (#x82 #xa0 #x31 #xd #xa))
    (copy-to-clipboard "あ1\n")
    (list (clipboard-tests--units *clipboard-tests-cf-unicodetext* 2)
	  (clipboard-tests--units *clipboard-tests-cf-text* 1)))
  => ((#x3042 #x31 #xd #xa) (#x82 #xa0 #x31 #xd #xa)))

;; xyzzy に貼り付けると、内部の文字まで同じ文字列に戻る
(deftest clipboard-round-trip ()
  (clipboard-tests--run nil
    (remove-if #'(lambda (s)
		   (copy-to-clipboard s)
		   (equal (get-clipboard-data) s))
	       (list "abc\nあ×÷±\n" "💦" "a💦×÷\n🎉b"
		     (concat "×" (convert-encoding-to-internal
				 *encoding-utf8n*
				 (map 'string #'code-char
				      '(#xc3 #x97 #xe0 #xb8 #x81 #xed #x95 #x9c)))))))
  => nil)

;; ほかのプログラムが置いた Unicode のテキスト
(deftest clipboard-paste-unicode ()
  (clipboard-tests--run "a💦\nb"
    (clipboard-tests--put *clipboard-tests-cf-unicodetext*
			  '(#x61 0 #x3d #xd8 #xa6 #xdc #xd 0 #xa 0 #x62 0 0 0))
    (get-clipboard-data))
  => "a💦\nb")

;; xyzzy の形式の大きさが正しくなければ使わない
(deftest clipboard-paste-broken-xyzzytext ()
  (clipboard-tests--run '(nil nil nil)
    (mapcar #'(lambda (bytes)
		(clipboard-tests--put
		 (clipboard-tests--register (si:make-string-chunk "xyzzy internal text"))
		 bytes)
		(get-clipboard-data))
	    '((255 255 255 127 65 0) (255 255 255 255 65 0) (1 0))))
  => (nil nil nil))

;; Shift_JIS のファイルに保存すると、絵文字は ? になる (内部のコードは出さない)
(deftest sjis-encode-emoji ()
  (map 'list #'char-code (convert-encoding-from-internal *encoding-sjis* "a💦b"))
  => (97 63 63 98))
