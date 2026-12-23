;;; -*- Mode: Lisp; Package: user; Encoding: utf-8 -*-
;;; encdec-tests.l
;;;
;;; src/encdec.cc の si:www-url-encode など

(deftest www-url-encode-literal-range ()
  "そのまま残す文字の範囲に 256 以上の文字を指定しても、範囲の外に書き込まない"
  (let ((range (concat (string (code-char 1)) "-" (string (code-char 65000)))))
    (dotimes (i 200)
      (si:www-url-encode "a /%" nil range))
    (values (si:www-url-encode "a /%" nil range)
	    (si:www-url-encode "abc /" nil "a-b")
	    (si:www-url-encode "a b/")))
  => "a /%"
  => "ab%63%20%2F"
  => "a%20b%2F")

(deftest documentation-long-path ()
  "260 文字を超えるパスを渡しても、エラーになるだけで落ちない"
  (let ((path (concat "C:/" (make-sequence 'string 900 :initial-element #\a))))
    (handler-case (progn (si:*snarf-documentation path nil) :ok)
      (error () :error)))
  => :error)
