;;; -*- Mode: Lisp; Package: user; Encoding: utf-8 -*-
;;; hash-table-tests.l
;;;
;;; ハッシュテーブルの要素の削除と作り直し (src/hash.cc)

(deftest hash-table-does-not-grow-by-remhash ()
  "追加と削除を繰り返しても、大きくなり続けない"
  (let ((h (make-hash-table)))
    (dotimes (i 20000)
      (setf (gethash i h) i)
      (remhash i h))
    (values (hash-table-count h)
	    (< (hash-table-size h) 200)))
  => 0
  => t)

(deftest hash-table-remhash-keeps-entries ()
  "削除と追加を混ぜて何度も作り直しても、残っている要素を失わない"
  (let ((h (make-hash-table :test #'equal))
	(bad 0))
    (dotimes (i 6000)
      (setf (gethash (format nil "~D" i) h) i)
      (when (>= i 100)
	(remhash (format nil "~D" (- i 100)) h)))
    (dotimes (i 6000)
      (let ((v (gethash (format nil "~D" i) h)))
	(unless (eql v (if (>= i 5900) i nil))
	  (incf bad))))
    (let ((n 0))
      (maphash #'(lambda (k v) (incf n)) h)
      (list bad n (hash-table-count h) (< (hash-table-size h) 1000))))
  => (0 100 100 t))

(deftest hash-table-reuse-deleted-entry ()
  "同じキーの追加と削除を繰り返せる"
  (let ((h (make-hash-table)))
    (dotimes (i 1000)
      (setf (gethash :a h) i)
      (setf (gethash :b h) i)
      (remhash :a h))
    (list (gethash :a h) (gethash :b h) (hash-table-count h) (< (hash-table-size h) 100)))
  => (nil 999 1 t))

(deftest hash-table-grows ()
  "要素が増えれば大きくなり、すべて取り出せる"
  (let ((h (make-hash-table)))
    (dotimes (i 5000)
      (setf (gethash i h) (* i 2)))
    (list (hash-table-count h)
	  (>= (hash-table-size h) 5000)
	  (dotimes (i 5000 t)
	    (unless (eql (gethash i h) (* i 2))
	      (return i)))))
  => (5000 t t))
