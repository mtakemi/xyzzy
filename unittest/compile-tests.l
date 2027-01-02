;;; -*- Mode: Lisp; Package: user; Encoding: utf-8 -*-
;;;
;;; This file is part of xyzzy.
;;;
;;; バイトコンパイルしても、結果が変わらないこと

(defvar *compile-tests-special* :global)

(defun compile-tests--name ()
  :global)

(defun compile-tests--run (fn)
  (handler-case (multiple-value-list (funcall fn))
    (error (c) (list :error (si:*condition-string c)))))

(defun compile-tests--differences (forms)
  "FORMS のうち、そのまま評価した結果と、コンパイルした結果が違うものを返す。"
  (let ((result nil))
    (dolist (form forms (nreverse result))
      (let ((interpreted (compile-tests--run (coerce `(lambda () ,form) 'function)))
	    (compiled (compile-tests--run (compile nil `(lambda () ,form)))))
	(unless (equal interpreted compiled)
	  (push (list form interpreted compiled) result))))))

(defun compile-tests--value (form)
  (values (funcall (compile nil `(lambda () ,form)))))

;;; return-from の値の途中で、内側に抜ける (xyzzy-022/xyzzy#62)

(deftest compile-handler-case-no-error ()
  (list (compile-tests--value '(handler-case 3 (:no-error (x) x)))
	(compile-tests--value '(handler-case (values 3 4)
				 (error (c) :error)
				 (:no-error (x y) (list x y))))
	(compile-tests--value '(handler-case (error "z")
				 (error (c) :error)
				 (:no-error (x) x))))
  => (3 (3 4) :error))

(deftest compile-return-from-nested-block ()
  (list (compile-tests--value
	 '(block foo
	    (string (block bar
		      (return-from foo (let (a) (return-from bar "x")))))))
	;; 待っている引数 (1 2) が壊れない
	(compile-tests--value
	 '(block foo
	    (list 1 2 (block bar (return-from foo (list 3 (return-from bar 4)))))))
	(compile-tests--value
	 '(block foo
	    (list 1 2 (handler-case (return-from foo (list 3 (error "x")))
			(error (c) 9)))))
	(compile-tests--value
	 '(block foo
	    (list 1 2 (catch 'k (return-from foo (list 3 4 5 (throw 'k 7))))))))
  => ("x" (1 2 4) (1 2 9) (1 2 7)))

(deftest compile-return-from-same-as-interpreted ()
  (compile-tests--differences
   '((list 0 (block foo (list 1 2 (block bar (return-from foo (list 3 (return-from bar 4)))))))
     (block foo (list 1 2 (catch 'k (return-from foo (list 3 4 5)))))
     (multiple-value-list (block foo (list 1 2 (return-from foo (values 1 2 3)))))
     (multiple-value-list (block foo (list 1 2 (return-from foo (values)))))
     (multiple-value-list (block foo (list 1 2 (return-from foo 5))))
     (multiple-value-list (block foo (list 1 2 (return-from foo (floor 7 2)))))
     (list 'a (block b (list 'x (return-from b 1))) 'c)
     (list 'a (block b (list 'x (return-from b (car (list 1))))) 'c)
     (list 'a (block b (list 'x (return-from b '(1 2)))) 'c)
     (list 'a (block b (list 'x (return-from b))) 'c)
     (let ((r nil))
       (dotimes (i 5 (nreverse r))
	 (push (block b (list i (if (oddp i) (return-from b (* i 10)) i))) r)))
     (let ((l nil))
       (list (block b
	       (list 1 (unwind-protect (return-from b (list 2 (push 3 l)))
			 (push 4 l))))
	     l))
     (block a
       (list 1 (block b
		 (list 2 (block c
			   (list 3 (return-from a
				     (list 4 (return-from b
					       (list 5 (return-from c 6)))))))))))
     (block a (list 1 (tagbody (return-from a (list 2 (go end))) end)))
     (block a (list 1 (tagbody (return-from a (list 2 3)) end)))
     (let ((x 1))
       (block a
	 (list x (let ((*compile-tests-special* 2))
		   (declare (special *compile-tests-special*))
		   (return-from a (list *compile-tests-special* x))))))
     (block a (list 1 (funcall #'(lambda () (return-from a (list 2 3))))))
     (block a
       (list 1 (block b
		 (funcall #'(lambda () (return-from a (list 2 (return-from b 7))))))))
     (do ((i 0 (+ i 1)) (r nil)) ((> i 3) r)
       (push (list i (block b (list i (return-from b (list i i))))) r))
     (let ((i 0))
       (list (loop (incf i) (list 1 2 (when (> i 5) (return (list i 'done)))))))))
  => nil)

;;; 引数の初期値 (xyzzy-022/xyzzy#61)

(deftest compile-labels-init-form ()
  (list (compile-tests--value
	 '(labels ((compile-tests--name () :local)
		   (f (&optional (v (compile-tests--name))) v))
	    (f)))
	(compile-tests--value
	 '(let ((y 1)) (funcall #'(lambda (&optional (v (+ y 1))) v)))))
  => (:local 2))

(deftest compile-init-form-same-as-interpreted ()
  (compile-tests--differences
   '((labels ((f (&optional (v (compile-tests--name))) v)
	      (compile-tests--name () :local))
       (f))
     (labels ((compile-tests--name () :local)
	      (f (&key (v (compile-tests--name)) (w (list v (compile-tests--name))))
		(list v w)))
       (list (f) (f :v 1) (f :w 2)))
     (labels ((compile-tests--name () :local)
	      (f (&aux (v (compile-tests--name)) (w v)) (list v w)))
       (f))
     (labels ((compile-tests--name () :local)
	      (f (&key ((:z v) (compile-tests--name) s)) (list v s)))
       (list (f) (f :z 1)))
     (flet ((compile-tests--name () :outer))
       (flet ((compile-tests--name () :inner)
	      (f (&optional (v (compile-tests--name))) v))
	 (list (f) (compile-tests--name))))
     (macrolet ((compile-tests--name () ''macro))
       (funcall #'(lambda (&optional (v (compile-tests--name))) v)))
     (let ((y 1)) (funcall #'(lambda (&optional (v y)) v)))
     (let ((y 1))
       (funcall #'(lambda (a &optional (v (+ y a)) (w (+ v a y))) (list a v w)) 10))
     (let ((y 1))
       (setq y 5)
       (funcall #'(lambda (&optional (v (+ y 1))) (setq y v) (list v y))))
     (let ((y 1)) (labels ((f (&optional (v (incf y))) v)) (list (f) (f) y)))
     ;; 初期値の closure から見える引数を、本体で変える
     (funcall #'(lambda (a &optional (f #'(lambda () a))) (setq a 2) (list a (funcall f))) 1)
     (funcall #'(lambda (a &optional (f #'(lambda () (incf a)))) (funcall f) a) 1)
     ;; 初期値の中で、前の引数を変える
     (funcall #'(lambda (a &optional (b (setq a 5))) (list a b)) 1)
     (funcall #'(lambda (a &optional (b (incf a) bp) (c (list bp a))) (list a b bp c)) 1)
     ;; スペシャル変数の引数
     (funcall #'(lambda (*compile-tests-special*
			 &optional (b (symbol-value '*compile-tests-special*)))
		  (list *compile-tests-special* b))
	      1)
     (funcall #'(lambda (*compile-tests-special*
			 &optional (b (setq *compile-tests-special* 8)))
		  (list *compile-tests-special* b (symbol-value '*compile-tests-special*)))
	      1)
     (funcall #'(lambda (q &optional (b (list q)))
		  (declare (special q))
		  (list q b (symbol-value 'q)))
	      1)
     (block z (funcall #'(lambda (&optional (v (return-from z :escaped))) v)) :no)
     (labels ((f (n &optional (r (if (zerop n) nil (f (- n 1))))) (cons n r))) (f 3))
     (labels ((f (&optional (v '(1 2)) (w "s") (x :k) (y nil) (z 3)) (list v w x y z))) (f))
     (let ((y 1))
       (funcall #'(lambda (&optional (v (let ((y 2)) y)) (w (let* ((a y) (b a)) (list a b))))
		    (list v w))))
     (let ((fs nil))
       (dotimes (i 3)
	 (let ((j i)) (push #'(lambda (&optional (v (* j 10))) (incf j) v) fs)))
       (mapcar #'(lambda (f) (list (funcall f) (funcall f))) fs))))
  => nil)

(deftest compile-keeps-toplevel-lambda-list ()
  "外側に何もない関数の引数リストは、ヘルプなどに表示されるので、もとのまま残す"
  (let ((fn (compile nil '(lambda (a &optional (b (+ a 1)) &key (c (list b) cp)) (list a b c cp)))))
    (values (cadr (si:closure-body fn))
	    (funcall fn 1)))
  => (a &optional (b (+ a 1)) &key (c (list b) cp))
  => (1 2 (2) nil))

;;; setf の評価の順序 (xyzzy-022/xyzzy#63)

(defvar *compile-tests-log* nil)
(defvar *compile-tests-table* nil)

(defun compile-tests--log (x)
  (push x *compile-tests-log*)
  x)

(defun compile-tests--store (value &rest args)
  (push (append args (list value)) *compile-tests-table*)
  value)

(defsetf compile-tests--place (a b) (v)
  `(compile-tests--store ,v ,a ,b))

;; 2 つ目の式が、1 つ目の一時変数を参照する
(define-setf-method compile-tests--method (a b)
  (let ((ta (gensym)) (tb (gensym)) (store (gensym)))
    (values (list ta tb) (list a `(list ,ta ,b)) (list store)
	    `(compile-tests--store ,store ,ta ,tb)
	    `(compile-tests--method ,ta ,tb))))

(defmacro compile-tests--setf (&body body)
  "BODY で格納された (引数 ... 値) のリストと、compile-tests--log の順序を返す。"
  `(let ((*compile-tests-log* nil)
	 (*compile-tests-table* nil))
     ,@body
     (list (reverse *compile-tests-table*) (reverse *compile-tests-log*))))

(deftest defsetf-evaluates-subforms-in-order ()
  (compile-tests--setf
    (setf (compile-tests--place (compile-tests--log 1) (compile-tests--log 2))
	  (compile-tests--log 3)))
  => (((1 2 3)) (1 2 3)))

(deftest defsetf-variable-changed-by-later-subform ()
  (let ((x 2))
    (compile-tests--setf
      (setf (compile-tests--place x (incf x)) :v)))
  => (((2 3 :v)) nil))

(deftest defsetf-variable-changed-by-new-value ()
  (let ((x 2))
    (compile-tests--setf
      (setf (compile-tests--place x 0) (incf x))
      (setf (compile-tests--place 1 x) x)))
  => (((2 0 3) (1 3 3)) nil))

(deftest setf-builtin-places-evaluation-order ()
  (let ((l (list 1 2 3)) (v (vector 0 0 0)) (i 0) (j 0) (p (list :a 1)) (k :a))
    (setf (nth i l) (incf i))
    (setf (aref v j) (incf j))
    (setf (getf p k) (progn (setq k :b) 9))
    (list l (coerce v 'list) p))
  => ((1 2 3) (1 0 0) (:a 9)))

(deftest setf-method-refering-earlier-temporary ()
  (let ((x 5))
    (compile-tests--setf
      (setf (compile-tests--method (compile-tests--log 1) (compile-tests--log 2))
	    (compile-tests--log 3))
      (setf (compile-tests--method x 2) 3)
      (setf (compile-tests--method x (incf x)) (incf x))))
  => (((1 (1 2) 3) (5 (5 2) 3) (5 (5 6) 7)) (1 2 3)))

(deftest setf-simple-place-expansion ()
  "変数と定数だけなら、今までどおり一時変数を使わない"
  (values (macroexpand-1 '(setf (compile-tests--place 1 x) y)))
  => (compile-tests--store y 1 x))
