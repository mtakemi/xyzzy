;;; -*- Mode: Lisp; Package: user; Encoding: utf-8 -*-
;;;
;;; DDE サーバー (サービス Xyzzy、トピック Lisp) の登録のテスト。
;;; 既定では登録しない (登録すると、ほかのプロセスから認証なしで Lisp 式を
;;; 評価できるため)。dde-initiate での接続は、ほかに動いている xyzzy に
;;; つながることがあるので、ここでは登録の状態だけを確かめる。

(deftest dde-server-not-registered-by-default ()
  (dde-server-running-p)
  => nil)

(deftest dde-server-start-and-stop ()
  (unwind-protect
      (values (start-dde-server)
	      (dde-server-running-p)
	      ;; 2 回目は何もしない
	      (start-dde-server)
	      (progn (stop-dde-server) (dde-server-running-p))
	      ;; 登録していなければ何もしない
	      (stop-dde-server))
    (stop-dde-server))
  => t
  => t
  => t
  => nil
  => nil)
