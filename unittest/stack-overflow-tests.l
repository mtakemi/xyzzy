;;; -*- Mode: Lisp; Package: user; Encoding: utf-8 -*-
;;; stack-overflow-tests.l
;;;
;;; 終わらない再帰が、異常終了せずに stack-overflow のコンディションになること。
;;; x64 版では、block などを通るたびに例外を catch の中から送り直していたので、
;;; 巻き戻しの途中でスタックを使い切って異常終了していた (src/eval.cc)。

(defvar *stack-overflow-tests-count* 0)

(defmacro stack-overflow-tests--catch (&body body)
  "BODY を評価して、stack-overflow になれば :overflow を返す。
深い呼び出し履歴を出力しないように、*trace-on-error* を nil にする。"
  `(let ((si:*trace-on-error* nil))
     (declare (special si:*trace-on-error*))
     (handler-case (progn ,@body)
       (stack-overflow (c) :overflow))))

(defmacro stack-overflow-tests--twice (&body body)
  "2 回続けて同じ結果になること (1 回目のあとも、普通に使えること) を確かめる。"
  `(list (stack-overflow-tests--catch ,@body)
	 (stack-overflow-tests--catch ,@body)))

(defun stack-overflow-tests--call (n)
  (+ 1 (stack-overflow-tests--call n)))

(defun stack-overflow-tests--mapcar (x)
  (mapcar #'stack-overflow-tests--mapcar (list x)))

(defun stack-overflow-tests--apply (&rest args)
  (+ 1 (apply #'stack-overflow-tests--apply args)))

(defun stack-overflow-tests--sort (x)
  (sort (list 2 1) #'(lambda (a b) (stack-overflow-tests--sort x))))

(defun stack-overflow-tests--tagbody (n)
  (tagbody
    (stack-overflow-tests--tagbody n)
   end))

(defun stack-overflow-tests--catch-tag (n)
  (catch 'stack-overflow-tests
    (stack-overflow-tests--catch-tag n)))

(defun stack-overflow-tests--unwind (n)
  (incf *stack-overflow-tests-count*)
  (unwind-protect
      (stack-overflow-tests--unwind n)
    (decf *stack-overflow-tests-count*)))

(defun stack-overflow-tests--compiled-all (n)
  (incf *stack-overflow-tests-count*)
  (unwind-protect
      (catch 'stack-overflow-tests
	(block foo
	  (tagbody
	    (when (eql n -1)
	      (go end))
	    (stack-overflow-tests--compiled-all n)
	   end)
	  (when (eql n -2)
	    (return-from foo 1))
	  2))
    (decf *stack-overflow-tests-count*)))

(defun stack-overflow-tests--depth (n)
  (if (zerop n)
      0
    (+ 1 (stack-overflow-tests--depth (- n 1)))))

(deftest stack-overflow-interpreted ()
  (list (stack-overflow-tests--twice (stack-overflow-tests--call 1))
	(stack-overflow-tests--twice (stack-overflow-tests--mapcar 1))
	(stack-overflow-tests--twice (stack-overflow-tests--apply 1 2))
	(stack-overflow-tests--twice (stack-overflow-tests--sort 1))
	(stack-overflow-tests--twice (stack-overflow-tests--tagbody 1))
	(stack-overflow-tests--twice (stack-overflow-tests--catch-tag 1)))
  => ((:overflow :overflow) (:overflow :overflow) (:overflow :overflow)
      (:overflow :overflow) (:overflow :overflow) (:overflow :overflow)))

(deftest stack-overflow-runs-every-cleanup-form ()
  "あふれた場所の近くのものも含めて、unwind-protect の後始末をすべて実行する"
  (let ((*stack-overflow-tests-count* 0))
    (list (stack-overflow-tests--twice (stack-overflow-tests--unwind 1))
	  *stack-overflow-tests-count*))
  => ((:overflow :overflow) 0))

(deftest stack-overflow-compiled ()
  "バイトコンパイルした block / tagbody / catch / unwind-protect"
  (let ((*stack-overflow-tests-count* 0)
	(interpreted (symbol-function 'stack-overflow-tests--compiled-all)))
    (unwind-protect
	(progn
	  (compile 'stack-overflow-tests--compiled-all)
	  (list (stack-overflow-tests--twice (stack-overflow-tests--compiled-all 1))
		*stack-overflow-tests-count*))
      (setf (symbol-function 'stack-overflow-tests--compiled-all) interpreted)))
  => ((:overflow :overflow) 0))

(deftest stack-overflow-in-handler ()
  "ハンドラーの中でもう一度あふれても、外側のハンドラーで受けられる"
  (stack-overflow-tests--twice
    (handler-bind ((stack-overflow #'(lambda (c) (stack-overflow-tests--call 1))))
      (stack-overflow-tests--call 1)))
  => (:overflow :overflow))

(deftest stack-overflow-is-not-an-error ()
  "error では受けない (0.2.2.235 と同じ)"
  (stack-overflow-tests--catch
    (handler-case (stack-overflow-tests--call 1)
      (error (c) :error)))
  => :overflow)

(deftest stack-overflow-deep-recursion-still-works ()
  "普通の深い再帰はエラーにならない"
  (stack-overflow-tests--catch (stack-overflow-tests--depth 3000))
  => 3000)

(defun stack-overflow-tests--exits ()
  (let ((log nil) (i 0) x y)
    (setq x (block a
	      (unwind-protect
		  (unwind-protect
		      (return-from a 1)
		    (catch 'x (throw 'x 7))
		    (push 1 log))
		(push 2 log))))
    (setq y (catch 'a
	      (unwind-protect
		  (throw 'a 4)
		(block b (return-from b 9))
		(push 3 log))))
    (tagbody
     again
      (incf i)
      (unwind-protect
	  (when (< i 3)
	    (go again))
	(push i log)))
    (list x y i (reverse log))))

(deftest nonlocal-exit-through-unwind-protect ()
  "途中の unwind-protect と、後始末の中の脱出に影響されずに、目的の場所に戻る"
  (let ((interpreted (symbol-function 'stack-overflow-tests--exits)))
    (unwind-protect
	(values (stack-overflow-tests--exits)
		(progn
		  (compile 'stack-overflow-tests--exits)
		  (stack-overflow-tests--exits)))
      (setf (symbol-function 'stack-overflow-tests--exits) interpreted)))
  => (1 4 3 (1 2 3 1 2 3))
  => (1 4 3 (1 2 3 1 2 3)))

(defun stack-overflow-tests--go-in-argument ()
  (let ((i 0) l)
    (list 'a 'b
	  (tagbody
	   again
	    (incf i)
	    (unwind-protect
		(when (< i 3)
		  (go again))
	      (push i l)))
	  'c i l)))

(defun stack-overflow-tests--go-many-times ()
  (let ((i 0))
    (tagbody
     again
      (incf i)
      (unwind-protect
	  (when (< i 20000)
	    (go again))
	(identity i)))
    i))

(defun stack-overflow-tests--return-in-argument ()
  (let (l)
    (list 'a
	  (block x
	    (list 'b
		  (unwind-protect
		      (list 'c 'd (return-from x (list 5 6)))
		    (push 1 l)
		    (tagbody (go next) next))
		  'e))
	  'f l)))

(deftest compiled-jump-out-of-unwind-protect ()
  "コンパイルした関数で、引数を計算している途中に unwind-protect の外へ go や return-from
をしても、計算済みの引数を壊さず、繰り返してもスタックの位置がずれない"
  (mapcar #'(lambda (f)
	      (let ((interpreted (symbol-function f)))
		(unwind-protect
		    (list (funcall f)
			  (progn (compile f) (funcall f)))
		  (setf (symbol-function f) interpreted))))
	  '(stack-overflow-tests--go-in-argument
	    stack-overflow-tests--return-in-argument
	    stack-overflow-tests--go-many-times))
  => (((a b nil c 3 (3 2 1)) (a b nil c 3 (3 2 1)))
      ((a (5 6) f (1)) (a (5 6) f (1)))
      (20000 20000)))

;;; 深い入れ子のデータ (xyzzy-022/xyzzy#256)
;;;
;;; C++ の中でデータを再帰でたどる関数。32MB のスタックを使い切るほど深いデータを作らなくても
;;; 済むように、先に Lisp の再帰でスタックをほとんど使ってから呼ぶ。

(defvar *stack-overflow-tests-calls* 0)

(defun stack-overflow-tests--burn (n fn)
  (incf *stack-overflow-tests-calls*)
  (if (<= n 0)
      (funcall fn)
    (+ 0 (stack-overflow-tests--burn (- n 1) fn))))

(defun stack-overflow-tests--on-deep-stack (fn)
  "スタックをほとんど使った状態で FN を呼んで、その値を返す。"
  (let ((*stack-overflow-tests-calls* 0)
	(result nil))
    (stack-overflow-tests--catch
      (stack-overflow-tests--burn 1000000 nil))
    (stack-overflow-tests--burn
     (- *stack-overflow-tests-calls* 400)
     #'(lambda ()
	 (setq result (stack-overflow-tests--catch (funcall fn)))
	 0))
    result))

(defun stack-overflow-tests--nest (fn n)
  (let ((x nil))
    (dotimes (i n x)
      (setq x (funcall fn x)))))

(defun stack-overflow-tests--list-depth (x)
  (let ((n 0))
    (while x
      (setq x (car x))
      (incf n))
    n))

(deftest stack-overflow-deep-tree-functions ()
  "異常終了せず、stack-overflow になる"
  (let ((a (stack-overflow-tests--nest #'list 60000))
	(b (stack-overflow-tests--nest #'list 60000)))
    (mapcar #'stack-overflow-tests--on-deep-stack
	    (list #'(lambda () (equal a b))
		  #'(lambda () (equalp a b))
		  #'(lambda () (tree-equal a b))
		  #'(lambda () (copy-tree a))
		  #'(lambda () (subst 1 2 a))
		  #'(lambda () (nsubst 1 2 a))
		  #'(lambda () (sublis '((1 . 2)) a))
		  #'(lambda () (nsublis '((1 . 2)) a))
		  #'(lambda () (si:*tree-find 1 a))
		  #'(lambda () (si:*tree-count 1 a))
		  #'(lambda () (format nil "~S" a))
		  #'(lambda () (let ((*print-circle* t))
				 (format nil "~S" a))))))
  => (:overflow :overflow :overflow :overflow :overflow :overflow
      :overflow :overflow :overflow :overflow :overflow :overflow))

(deftest stack-overflow-deep-vectors ()
  (let ((a (stack-overflow-tests--nest #'vector 20000))
	(b (stack-overflow-tests--nest #'vector 20000)))
    (stack-overflow-tests--on-deep-stack #'(lambda () (equalp a b))))
  => :overflow)

(deftest stack-overflow-data-is-intact ()
  "途中であふれても、もとのデータは壊れず、そのあとの処理も正しい"
  (let ((a (stack-overflow-tests--nest #'list 60000)))
    (stack-overflow-tests--on-deep-stack #'(lambda () (nsubst 1 2 a)))
    (stack-overflow-tests--on-deep-stack #'(lambda () (subst 1 2 a)))
    (list (stack-overflow-tests--list-depth a)
	  (stack-overflow-tests--list-depth (subst 1 2 a))
	  (subst 1 2 '(1 (2 3) 2))
	  (equal '(1 (2 3)) (list 1 (list 2 3)))
	  (copy-tree '(1 (2 . 3)))))
  => (60000 60000 (1 (1 3) 1) t (1 (2 . 3))))

(deftest gc-deeply-nested-data ()
  "GC はスタックの残りが少なくても、深い入れ子の中身をすべて残す"
  (let ((a (stack-overflow-tests--nest #'list 100000))
	(v (stack-overflow-tests--nest #'vector 50000))
	(w (stack-overflow-tests--nest #'(lambda (x) (list x (format nil "~D" 7))) 20000)))
    (stack-overflow-tests--on-deep-stack
     #'(lambda ()
	 (gc)
	 ;; 残っていなければ、ここで使い回されて壊れる
	 (dotimes (i 100000) (list i))
	 (gc)))
    (list (stack-overflow-tests--list-depth a)
	  (let ((n 0))
	    (while v (setq v (svref v 0)) (incf n))
	    n)
	  (let ((n 0))
	    (while (and w (string= (cadr w) "7")) (setq w (car w)) (incf n))
	    n)))
  => (100000 50000 20000))
