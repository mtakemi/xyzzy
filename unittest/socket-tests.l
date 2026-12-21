;;; -*- mode: lisp; package: user; Encoding: utf-8 -*-
;;;
;;; ソケット (connect, make-listen-socket, accept-connection など) のテスト。
;;; 127.0.0.1 の空いているポートで待ち受けて、同じ xyzzy から接続する。
;;; 外部のネットワークには接続しない。

(defun socket-tests--pair (&optional (host "127.0.0.1"))
  "待ち受けソケット、クライアント、サーバー側の接続、ポート番号を返す。"
  (let* ((server (make-listen-socket "127.0.0.1" 0))
         (port (socket-stream-local-port server))
         (client (connect host port))
         (conn (accept-connection server)))
    (values server client conn port)))

(defmacro socket-tests--with-pair ((server client conn port &optional (host "127.0.0.1")) &body body)
  `(multiple-value-bind (,server ,client ,conn ,port) (socket-tests--pair ,host)
     (unwind-protect
         (progn ,@body)
       (close ,client)
       (close ,conn)
       (close ,server))))

(deftest socket-roundtrip ()
  "双方向にデータを送受信できる"
  (socket-tests--with-pair (server client conn port)
    (format client "hello~%")
    (finish-output client)
    (let ((a (read-line conn)))
      (format conn "world~%")
      (finish-output conn)
      (values a (read-line client))))
  => "hello"
  => "world")

(deftest socket-connect-by-hostname ()
  "ホスト名で接続でき、アドレスとポートを取得できる"
  (socket-tests--with-pair (server client conn port "localhost")
    (values (socket-stream-peer-address client)
            (= (socket-stream-peer-port client) port)
            (socket-stream-local-address conn)
            (= (socket-stream-local-port conn) port)))
  => "127.0.0.1"
  => t
  => "127.0.0.1"
  => t)

(deftest socket-peer-name ()
  "アドレスからホスト名を逆引きできる"
  (socket-tests--with-pair (server client conn port)
    (stringp (socket-stream-peer-name client)))
  => t)

(deftest socket-unknown-host ()
  (connect "no-such-host.invalid" 80)
  !! socket-error)

(deftest socket-unknown-service ()
  (handler-case (connect "127.0.0.1" "no-such-service-xyzzy")
    (socket-error (c)
      (si:*condition-string c)))
  => "getservbyname: Valid name, no data record of requested type")

(deftest socket-service-name ()
  "サービス名をポート番号に変換できる (echo = 7)。7 番で何も待ち受けていなければ接続は拒否される"
  (member (handler-case
              (progn
                (close (connect "127.0.0.1" "echo"))
                :connected)
            (socket-error (c)
              ;; getservbyname で失敗したのではなく、connect で拒否された
              (and (string-match "^connect: " (si:*condition-string c)) :refused)))
          '(:connected :refused))
  => non-nil)

(deftest socket-connection-refused ()
  (let* ((s (make-listen-socket "127.0.0.1" 0))
         (port (socket-stream-local-port s)))
    (close s)
    (connect "127.0.0.1" port))
  !! socket-error)

(deftest socket-recv-timeout ()
  "タイムアウトを設定すると受信待ちがエラーになる。待っている間もタイマーなどのイベントが処理される"
  (socket-tests--with-pair (server client conn port)
    (let ((fired nil))
      (socket-stream-set-timeout conn 1)
      (start-timer 0.3 #'(lambda () (setq fired t)) t)
      (values (handler-case (read-char conn)
                (socket-error (c) :timeout))
              fired)))
  => :timeout
  => t)

(deftest socket-read-wakes-up-on-data ()
  "タイムアウトなしの受信待ちの間もイベントが処理され、届いたデータを読める"
  (socket-tests--with-pair (server client conn port)
    (start-timer 0.3 #'(lambda ()
                         (princ "z" client)
                         (finish-output client))
                 t)
    (read-char conn))
  => #\z)

(deftest socket-read-char-no-hang ()
  (socket-tests--with-pair (server client conn port)
    (values (read-char-no-hang conn nil :eof)
            (progn
              (princ "x" client)
              (finish-output client)
              (sleep-for 0.2)
              (read-char-no-hang conn nil :eof))))
  => nil
  => #\x)

(deftest socket-eof-after-peer-close ()
  (multiple-value-bind (server client conn port) (socket-tests--pair)
    (unwind-protect
        (progn
          (close client)
          (sleep-for 0.2)
          (read-char conn nil :eof))
      (close conn)
      (close server)))
  => :eof)
