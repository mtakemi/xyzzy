;;; -*- Mode: Lisp; Encoding: utf-8 -*-
(deftest test-number-negate-int64 ()
  (let ((shortint 2)
        (longint (expt 2 30))
        (bignum (expt 2 32)))
    (values
     (- shortint)
     (- longint)
     (- bignum)))
  => -2
  => -1073741824
  => -4294967296)

(deftest test-number-add-int64 ()
  (let ((shortint 2)
        (longint (expt 2 30))
        (bignum (expt 2 32)))
    (values
     (+ shortint shortint)
     (+ shortint longint)
     (+ shortint bignum)
     (+ longint shortint)
     (+ longint longint)
     (+ longint bignum)
     (+ bignum shortint)
     (+ bignum longint)
     (+ bignum bignum)
     ))
  => 4
  => 1073741826
  => 4294967298
  => 1073741826
  => 2147483648
  => 5368709120
  => 4294967298
  => 5368709120
  => 8589934592)

(deftest test-number-subtract-int64 ()
  (let ((shortint 2)
        (longint (expt 2 30))
        (bignum (expt 2 32)))
    (values
     (- shortint shortint)
     (- shortint longint)
     (- shortint bignum)
     (- longint shortint)
     (- longint longint)
     (- longint bignum)
     (- bignum shortint)
     (- bignum longint)
     (- bignum bignum)
     ))
  => 0
  => -1073741822
  => -4294967294
  => 1073741822
  => 0
  => -3221225472
  => 4294967294
  => 3221225472
  => 0)

(deftest test-number-multiply-int64 ()
  (let ((shortint 2)
        (longint (expt 2 30))
        (bignum (expt 2 32)))
    (values
     (* shortint shortint)
     (* shortint longint)
     (* shortint bignum)
     (* longint shortint)
     (* longint longint)
     (* longint bignum)
     (* bignum shortint)
     (* bignum longint)
     (* bignum bignum)
     ))
  => 4
  => 2147483648
  => 8589934592
  => 2147483648
  => 1152921504606846976
  => 4611686018427387904
  => 8589934592
  => 4611686018427387904
  => 18446744073709551616)

(deftest test-number-divide-int64 ()
  (let ((shortint 2)
        (longint (expt 2 30))
        (bignum (expt 2 32)))
    (values
     (/ shortint shortint)
     (/ shortint longint)
     (/ shortint bignum)
     (/ longint shortint)
     (/ longint longint)
     (/ longint bignum)
     (/ bignum shortint)
     (/ bignum longint)
     (/ bignum bignum)
     ))
  => 1
  => 1/536870912
  => 1/2147483648
  => 536870912
  => 1
  => 1/4
  => 2147483648
  => 4
  => 1)

(deftest test-fix-number-int64 ()
  (let ((shortint 2)
        (longint (expt 2 30))
        (bignum (expt 2 32)))
    (values
     (mod shortint -1)
     (mod longint -1)
     (mod bignum -1)
     ))
  => 0
  => 0
  => 0)

;;; ash (xyzzy-022/xyzzy#422)

(defun num-arith-tests--ash-errors ()
  "ash の結果 r が r * 2^c <= n < (r + 1) * 2^c (右に c ずらすとき) にならないものを返す。"
  (let ((errors nil))
    (dolist (k '(0 1 5 15 16 17 30 31 32 33 47 48 63 64 65 100) errors)
      (dolist (d '(-1 0 1 12345))
	(dolist (n (list (+ (expt 2 k) d) (- (+ (expt 2 k) d))))
	  (dolist (c '(0 1 15 16 17 31 32 33 47 48 49 63 64 65 80 96 100 112 128 129))
	    (let ((r (ash n (- c)))
		  (p (expt 2 c)))
	      (unless (and (<= (* r p) n)
			   (< n (* (+ r 1) p))
			   (= (ash n c) (* n p)))
		(push (list n c r) errors)))))))))

(deftest ash-right-by-32-or-more ()
  "fixnum を 32 ビット以上右にずらす"
  (list (ash 64 -64) (ash 64 -32) (ash 1 -32) (ash 64 -65) (ash 64 -31)
	(ash -1 -64) (ash -64 -64) (ash -64 -32) (ash -64 -3))
  => (0 0 0 0 0 -1 -1 -1 -8))

(deftest ash-negative-bignum ()
  "負の多倍長整数を、ちょうど割り切れるだけ右にずらす"
  (list (ash (- (expt 2 40)) -20)
	(ash (- -1 (expt 2 40)) -20)
	(ash (- (expt 2 40)) -40)
	(ash (- (expt 2 40)) -41))
  => (-1048576 -1048577 -1 -1))

(deftest ash-huge-count ()
  "(ash (expt 2 80) -2147483648) は異常終了していた"
  (list (ash 5 -2147483648) (ash -5 -2147483648)
	(ash (expt 2 80) -2147483648) (ash (- (expt 2 80)) -2147483648)
	(ash 5 -10000000000) (ash (- (expt 2 80)) -10000000000))
  => (0 -1 0 -1 0 -1))

(deftest ash-matches-definition ()
  (num-arith-tests--ash-errors)
  => nil)
