;;; -*- Mode: Lisp; Package: user; Encoding: utf-8 -*-
;;;
;;; lisp/http.l (HTTP / HTTPS のクライアント) のテスト。
;;; 外部のネットワークには接続しない。送受信は、127.0.0.1 で待ち受けて、
;;; クライアントが受信を待つ間に動くタイマーで応答する。

(require "http")

(defun http-tests--bytes (&rest codes)
  (map 'string #'code-char codes))

(defun http-tests--utf8 (string)
  (ed::http-string-to-bytes string *encoding-utf8n*))

(defun http-tests--response (string &optional (method "GET"))
  (with-input-from-string (s string)
    (ed::http-read-response s method)))

;;; URL

(deftest http-parse-url ()
  (mapcar #'ed::http-parse-url
	  '("http://example.com"
	    "https://Example.COM/a/b?x=1#frag"
	    "http://127.0.0.1:8080?q"
	    "HTTPS://h:/p"))
  => (("http" "example.com" 80 "/")
      ("https" "example.com" 443 "/a/b?x=1")
      ("http" "127.0.0.1" 8080 "/?q")
      ("https" "h" 443 "/p")))

(deftest http-parse-url-errors ()
  (mapcar #'(lambda (url)
	      (handler-case (progn (ed::http-parse-url url) :ok)
		(error () :error)))
	  '("example.com/" "ftp://h/" "http://user:pw@h/" "http:///x"))
  => (:error :error :error :error))

(deftest http-merge-url ()
  (mapcar #'(lambda (loc) (ed::http-merge-url "http://h:8080/a/b/c?x=1" loc))
	  '("https://other/x" "//other/y" "/top" "rel" "../up" "?q=2"))
  => ("https://other/x" "http://other/y" "http://h:8080/top" "http://h:8080/a/b/rel"
      "http://h:8080/a/b/../up" "http://h:8080/a/b/c?q=2"))

(deftest http-url-encode ()
  (values (http-url-encode "a b&c=d/日本~._-")
	  (http-form-encode '(("q" . "日本語") ("n" . 1) ("x y" . "a+b"))))
  => "a%20b%26c%3Dd%2F%E6%97%A5%E6%9C%AC~._-"
  => "q=%E6%97%A5%E6%9C%AC%E8%AA%9E&n=1&x%20y=a%2Bb")

;;; リクエスト

(deftest http-request-string ()
  (let ((*http-user-agent* "ua"))
    (values (ed::http-request-string "GET" "https" "h" 443 "/x" nil nil)
	    (ed::http-request-string "POST" "http" "h" 8080 "/" '(("Accept" . "text/html")
								    ("X-A" . "1")
								    ("Accept-Encoding" . nil))
				     3)))
  => "GET /x HTTP/1.1\r\nHost: h\r\nUser-Agent: ua\r\nAccept: */*\r\nAccept-Encoding: gzip\r\nConnection: close\r\n\r\n"
  => "POST / HTTP/1.1\r\nHost: h:8080\r\nUser-Agent: ua\r\nConnection: close\r\nAccept: text/html\r\nX-A: 1\r\nContent-Length: 3\r\n\r\n")

(deftest http-request-string-header-injection ()
  (ed::http-request-string "GET" "http" "h" 80 "/" '(("X-A" . "1\r\nX-B: 2")) nil)
  !! error)

;;; レスポンス

(deftest http-read-response-content-length ()
  (let ((r (http-tests--response
	    "HTTP/1.1 200 OK\r\nContent-Type: text/plain; charset=utf-8\r\nContent-Length: 5\r\nX-A: 1\r\nX-A: 2\r\n\r\nhelloEXTRA")))
    (values (http-response-status r) (http-response-reason r) (http-response-body r)
	    (http-response-header r "x-a") (http-response-header r "Content-Type")
	    (http-response-header r "none")))
  => 200
  => "OK"
  => "hello"
  => "1, 2"
  => "text/plain; charset=utf-8"
  => nil)

(deftest http-read-response-chunked ()
  (http-response-body
   (http-tests--response
    "HTTP/1.1 200 OK\r\nTransfer-Encoding: chunked\r\nContent-Type: text/plain\r\n\r\n5;ext=1\r\nhello\r\n7\r\n, world\r\n0\r\nX-Trailer: 1\r\n\r\n"))
  => "hello, world")

(deftest http-read-response-to-end ()
  (http-response-body
   (http-tests--response "HTTP/1.0 200 OK\r\nContent-Type: text/plain\r\n\r\nline1\nline2\n"))
  => "line1\nline2\n")

(deftest http-read-response-continue-and-folding ()
  (let ((r (http-tests--response
	    "HTTP/1.1 100 Continue\r\n\r\nHTTP/1.1 404 Not Found\r\nX-Long: a\r\n  b\r\nContent-Length: 0\r\n\r\n")))
    (values (http-response-status r) (http-response-reason r) (http-response-header r "x-long")
	    (http-response-body r)))
  => 404
  => "Not Found"
  => "a b"
  => "")

(deftest http-read-response-head-and-204 ()
  (values (http-response-body
	   (http-tests--response "HTTP/1.1 200 OK\r\nContent-Length: 100\r\n\r\n" "HEAD"))
	  (http-response-body
	   (http-tests--response "HTTP/1.1 204 No Content\r\n\r\n")))
  => ""
  => "")

(deftest http-read-response-gzip ()
  (http-response-body
   (http-tests--response
    (concat "HTTP/1.1 200 OK\r\nContent-Type: text/plain\r\nContent-Encoding: gzip\r\nContent-Length: 26\r\n\r\n"
	    (http-tests--bytes #x1f #x8b #x08 #x00 #x00 #x00 #x00 #x00 #x00 #xff #xcb #x48 #xcd #xc9
			       #xc9 #xe7 #x02 #x00 #x20 #x30 #x3a #x36 #x06 #x00 #x00 #x00))))
  => "hello\n")

(deftest http-read-response-gzip-binary ()
  ":binary なら 1 文字が 1 バイト。:decode-content が nil なら展開しない"
  (let* ((body (http-tests--bytes #x1f #x8b #x08 0 0 0 0 0 0 #xff
				  1 5 0 #xfa #xff #x82 #xa0 #xe3 #x81 #x82 0 0 0 0 5 0 0 0))
	 (text (format nil "HTTP/1.1 200 OK\r\nContent-Type: text/plain\r\nContent-Encoding: x-gzip\r\nContent-Length: ~D\r\n\r\n~A"
		       (length body) body)))
    (flet ((get (&rest keys)
	     (with-input-from-string (s text)
	       (http-response-body (apply #'ed::http-read-response s "GET" :response-encoding :binary keys)))))
      (values (map 'list #'char-code (get))
	      (string= body (get :decode-content nil)))))
  => (#x82 #xa0 #xe3 #x81 #x82)
  => t)

(deftest http-read-response-encodings ()
  (flet ((body (type bytes &optional (encoding :auto))
	   (with-input-from-string
	       (s (format nil "HTTP/1.1 200 OK\r\n~@[Content-Type: ~A\r\n~]Content-Length: ~D\r\n\r\n~A"
			  type (length bytes) bytes))
	     (http-response-body (ed::http-read-response s "GET" :response-encoding encoding)))))
    (list (body "text/html; charset=UTF-8" (http-tests--utf8 "日本語"))
	  (body "text/plain; charset=\"Shift_JIS\"" (ed::http-string-to-bytes "日本語" *encoding-sjis*))
	  ;; charset がなければ判定する
	  (body "application/json" (http-tests--utf8 "{\"a\":\"日本語\"}"))
	  ;; テキストでなければバイト列のまま
	  (length (body "image/png" (http-tests--utf8 "日本")))
	  (length (body nil (http-tests--utf8 "日本")))
	  ;; 指定した文字コードで変換する / バイト列のまま
	  (body "text/plain; charset=iso-8859-1" (http-tests--utf8 "日本語") *encoding-utf8n*)
	  (length (body "text/plain; charset=utf-8" (http-tests--utf8 "日本語") :binary))))
  => ("日本語" "日本語" "{\"a\":\"日本語\"}" 6 6 "日本語" 9))

(deftest http-read-response-errors ()
  (mapcar #'(lambda (text)
	      (handler-case (progn (http-tests--response text) :ok)
		(http-error () :http-error)))
	  '("garbage\r\n\r\n"
	    "HTTP/1.1 200 OK\r\nContent-Length: 10\r\n\r\nshort"
	    "HTTP/1.1 200 OK\r\nTransfer-Encoding: chunked\r\n\r\nzz\r\n"))
  => (:http-error :http-error :http-error))

(deftest http-parse-url-rejects-control-characters ()
  "URL の改行や空白で、リクエストに余分な行を差し込めない"
  (mapcar #'(lambda (url)
	      (handler-case (progn (ed::http-parse-url url) :ok)
		(error () :error)))
	  (list "http://h/a\r\nX-Evil: 1" "http://h/a b" "http://h\n/" (format nil "http://h/~A" (code-char 127))
		"http://h/日本"))
  => (:error :error :error :error :ok))

(deftest http-request-rejects-bad-method ()
  (http-request "GET /x HTTP/1.1\r\nX-A: 1\r\n" "http://127.0.0.1:1/")
  !! error)

(deftest http-response-size-limit ()
  "本文 (展開したあとも) とヘッダーの大きさに上限がある"
  (let ((*http-max-response-size* 5)
	(gz (http-tests--bytes #x1f #x8b #x08 #x00 #x00 #x00 #x00 #x00 #x00 #xff #xcb #x48 #xcd #xc9
			       #xc9 #xe7 #x02 #x00 #x20 #x30 #x3a #x36 #x06 #x00 #x00 #x00)))
    (declare (special *http-max-response-size*))
    (flet ((try (text)
	     (handler-case (http-response-body (http-tests--response text))
	       (error () :error))))
      (values
       (list (try "HTTP/1.1 200 OK\r\nContent-Length: 5\r\n\r\nhello")
	     (try "HTTP/1.1 200 OK\r\nContent-Length: 6\r\n\r\nhello!")
	     (try "HTTP/1.1 200 OK\r\n\r\nhello!")
	     (try "HTTP/1.1 200 OK\r\nTransfer-Encoding: chunked\r\n\r\n3\r\nabc\r\n3\r\ndef\r\n0\r\n\r\n")
	     (try "HTTP/1.1 200 OK\r\nTransfer-Encoding: chunked\r\n\r\n-3\r\n0\r\n\r\n"))
       ;; 展開すると 6 バイト
       (let ((response (concat "HTTP/1.1 200 OK\r\nContent-Encoding: gzip\r\n\r\n" gz)))
	 (setq *http-max-response-size* nil)
	 (list (length (try response))
	       (progn (setq *http-max-response-size* 6)
		 ;; 圧縮したままの 26 バイトが上限を超える
		 (try response))
	       (handler-case (si:inflate-stream gz nil 5) (error () :error))
	       (si:inflate-stream gz nil 6)))
       (progn
	 (setq *http-max-response-size* nil)
	 (list (try (concat "HTTP/1.1 200 OK\r\nX: " (make-sequence 'string 70000 :initial-element #\a) "\r\n\r\n"))
	       (try (format nil "HTTP/1.1 200 OK\r\n~{~A~}\r\n"
			    (make-list 1001 :initial-element "X: 1\r\n"))))))))
  => ("hello" :error :error :error :error)
  => (6 :error :error "hello\n")
  => (:error :error))

(deftest http-same-site-p ()
  "リダイレクト先のポートが違えば、認証の情報を送らない"
  (mapcar #'(lambda (next) (ed::http-same-site-p "http://h/a" next))
	  '("http://h/b" "https://h/b" "http://h:8080/b" "http://other/b" "https://h:8443/b"))
  => (t t nil nil nil))

;;; 送受信 (127.0.0.1 の待ち受けにタイマーで応答する)
;;;
;;; タイマーは、クライアントが接続したあとに掛ける。接続する前に動くと、接続を待つ
;;; accept-connection の下でクライアントが止まったままになり、終わらなくなる

(defvar *http-tests-requests* nil
  "受け取ったリクエスト ((リクエストの行 ヘッダー 本文) ...)。")

(defun http-tests--handle (server responses)
  "SERVER で 1 つ接続を受け、リクエストを読んで RESPONSES の先頭を返す。"
  (let ((conn (accept-connection server :encoding :binary)))
    (unwind-protect
	(let ((line (ed::http-read-line conn))
	      (headers nil)
	      (length 0))
	  (loop
	    (let ((h (ed::http-read-line conn)))
	      (when (zerop (length h))
		(return))
	      (push h headers)
	      (when (string-matchp "^content-length: *\\([0-9]+\\)" h)
		(setq length (parse-integer (match-string 1))))))
	  (push (list line (nreverse headers)
		      (if (plusp length) (ed::http-read-bytes conn length) ""))
		*http-tests-requests*)
	  (let ((response (car responses)))
	    (princ (if (functionp response)
		       (funcall response (socket-stream-local-port server))
		     response)
		   conn)
	    (finish-output conn)))
      (close conn))))

(defmacro with-http-tests-server ((port responses) &body body)
  "127.0.0.1 で待ち受け、RESPONSES を順に返すサーバーを用意して BODY を実行する。
RESPONSES の要素は文字列か、ポート番号を受け取って文字列を返す関数。"
  `(let* ((server (make-listen-socket "127.0.0.1" 0))
	  (,port (socket-stream-local-port server))
	  (*http-tests-requests* nil)
	  (*http-timeout* 5)
	  (http-tests-responses ,responses)
	  (http-tests-connect #'connect))
     (unwind-protect
	 (with-fake-functions
	     ((connect (&rest args)
	       (prog1
		   (apply http-tests-connect args)
		 (when http-tests-responses
		   (let ((responses http-tests-responses))
		     (setq http-tests-responses (cdr responses))
		     (start-timer 0.01 #'(lambda () (http-tests--handle server responses)) t))))))
	   ,@body)
       (close server))))

(deftest http-get-local ()
  (with-http-tests-server (port (list (concat "HTTP/1.1 200 OK\r\nContent-Type: text/plain; charset=utf-8\r\nContent-Length: 9\r\n\r\n"
					      (http-tests--utf8 "日本語"))))
    (let ((r (http-get (format nil "http://127.0.0.1:~D/path?q=1" port))))
      (values (http-response-status r)
	      (http-response-body r)
	      (first (car *http-tests-requests*))
	      (and (member (format nil "Host: 127.0.0.1:~D" port) (second (car *http-tests-requests*))
			   :test #'string=)
		   t))))
  => 200
  => "日本語"
  => "GET /path?q=1 HTTP/1.1"
  => t)

(deftest http-post-local ()
  "本文は UTF-8 で送り、Content-Length はバイト数"
  (with-http-tests-server (port (list "HTTP/1.1 201 Created\r\nContent-Length: 0\r\n\r\n"))
    (let ((r (http-post (format nil "http://127.0.0.1:~D/form" port)
			(http-form-encode '(("q" . "あ"))))))
      (values (http-response-status r)
	      (third (car *http-tests-requests*))
	      (remove-if-not #'(lambda (h) (string-matchp "^content-" h))
			     (second (car *http-tests-requests*))))))
  => 201
  => "q=%E3%81%82"
  => ("Content-Type: application/x-www-form-urlencoded" "Content-Length: 11"))

(deftest http-post-raw-utf8-body ()
  (with-http-tests-server (port (list "HTTP/1.1 200 OK\r\nContent-Length: 0\r\n\r\n"))
    (http-post (format nil "http://127.0.0.1:~D/" port) "あ" :content-type "text/plain; charset=utf-8")
    (values (map 'list #'char-code (third (car *http-tests-requests*)))
	    (remove-if-not #'(lambda (h) (string-matchp "^content-" h))
			   (second (car *http-tests-requests*)))))
  => (#xe3 #x81 #x82)
  => ("Content-Type: text/plain; charset=utf-8" "Content-Length: 3"))

(deftest http-redirect-local ()
  "302 と 303 は GET にしてたどり、307 はそのまま送り直す"
  (with-http-tests-server (port (list "HTTP/1.1 307 Temporary\r\nLocation: /b\r\nContent-Length: 0\r\n\r\n"
				      "HTTP/1.1 303 See Other\r\nLocation: c?x=1\r\nContent-Length: 0\r\n\r\n"
				      #'(lambda (port)
					  (format nil "HTTP/1.1 302 Found\r\nLocation: http://127.0.0.1:~D/d\r\nContent-Length: 0\r\n\r\n" port))
				      "HTTP/1.1 200 OK\r\nContent-Type: text/plain\r\nContent-Length: 4\r\n\r\ndone"))
    (let ((r (http-post (format nil "http://127.0.0.1:~D/a" port) "x=1")))
      (values (http-response-body r)
	      (string= (http-response-url r) (format nil "http://127.0.0.1:~D/d" port))
	      (mapcar #'(lambda (req) (list (first req) (third req)))
		      (reverse *http-tests-requests*)))))
  => "done"
  => t
  => (("POST /a HTTP/1.1" "x=1") ("POST /b HTTP/1.1" "x=1") ("GET /c?x=1 HTTP/1.1" "") ("GET /d HTTP/1.1" "")))

(deftest http-redirect-limit-and-error ()
  (with-http-tests-server (port (list "HTTP/1.1 302 Found\r\nLocation: /x\r\nContent-Length: 0\r\n\r\n"
				      "HTTP/1.1 404 Not Found\r\nContent-Length: 0\r\n\r\n"))
    (values
     ;; たどらなければ 302 をそのまま返す
     (http-response-status (http-get (format nil "http://127.0.0.1:~D/" port) :redirect nil))
     ;; :error t なら 400 以上はエラーで、レスポンスも取り出せる
     (handler-case (http-get (format nil "http://127.0.0.1:~D/" port) :error t)
       (http-error (c) (http-response-status (http-error-response c))))))
  => 302
  => 404)

(deftest http-timeout-local ()
  "応答がなければ :timeout 秒でエラーになる"
  (let* ((server (make-listen-socket "127.0.0.1" 0))
	 (port (socket-stream-local-port server)))
    (unwind-protect
	(handler-case (http-get (format nil "http://127.0.0.1:~D/" port) :timeout 1)
	  (socket-error () :timeout))
      (close server)))
  => :timeout)

;;; プロキシ

(deftest http-parse-proxy ()
  (mapcar #'ed::http-parse-proxy
	  '("http://Proxy.example.com:8080" "proxy:3128/" "HTTP://proxy" "http://user:pass@proxy:8080"
	    "user@proxy:1"
	    ;; p@ss:w/d と、UTF-8 の日本語
	    "http://user:p%40ss%3Aw%2Fd@proxy:8080" "http://%E3%81%82:%@proxy:8080"))
  => (("proxy.example.com" 8080 nil) ("proxy" 3128 nil) ("proxy" 80 nil)
      ("proxy" 8080 "Basic dXNlcjpwYXNz")
      ("proxy" 1 "Basic dXNlcjo=")
      ("proxy" 8080 "Basic dXNlcjpwQHNzOncvZA==")
      ("proxy" 8080 "Basic 44GCOiU=")))

(deftest http-parse-proxy-long-password ()
  "長いパスワードでも、ヘッダーに改行が入らない"
  (find #\LFD (third (ed::http-parse-proxy
		      (concat "http://u:" (make-sequence 'string 200 :initial-element #\a) "@proxy:1"))))
  => nil)

(deftest http-parse-proxy-errors ()
  "正しくなければエラーにし、メッセージにパスワードを含めない"
  (mapcar #'(lambda (proxy)
	      (handler-case (progn (ed::http-parse-proxy proxy) :ok)
		(error (c) (if (string-match "secret" (si:*condition-string c)) :leaked :error))))
	  '("" 1 "https://proxy:1" "socks5://proxy:1" "http://u:secret@" "http://u:secret/x@proxy:1"
	    "http://proxy:1/path" "http://proxy:x" "http://u:secret\r\nX: 1@proxy:1"))
  => (:error :error :error :error :error :error :error :error :error))

(deftest http-no-proxy-p ()
  (let ((*http-no-proxy* '("localhost" "127" "Example.com" ".corp" "*.lan" "192.168." "10.1.2.3" "")))
    (mapcar #'(lambda (host) (and (ed::http-no-proxy-p host) t))
	    '("LOCALHOST" "127.0.0.1" "example.com" "www.example.com" "a.corp" "a.lan" "192.168.1.2" "10.1.2.3"
	      "notexample.com" "example.com.evil" "192.169.1.1" "1921.168.0.1" "10.1.2.30" "1270.0.0.1")))
  => (t t t t t t t t nil nil nil nil nil nil))

(deftest http-no-proxy-all ()
  (let ((*http-no-proxy* '("*")))
    (ed::http-no-proxy-p "example.com"))
  => t)

(defun http-tests--header (name request)
  "REQUEST (*http-tests-requests* の要素) のヘッダー NAME の値のリスト"
  (mapcan #'(lambda (h)
	      (and (string-matchp (concat "^" name ": *\\(.*\\)$") h)
		   (list (match-string 1))))
	  (copy-list (second request))))

(deftest http-proxy-http ()
  "http はプロキシに URL 全体を送る。リダイレクト先でも使う"
  (with-http-tests-server (port (list "HTTP/1.1 302 Found\r\nLocation: http://b.test:8080/y\r\nContent-Length: 0\r\n\r\n"
				      "HTTP/1.1 200 OK\r\nContent-Length: 2\r\n\r\nok"))
    ;; let* では、http-get を呼ぶときに *http-proxy* の新しい値が見えない
    (let ((*http-proxy* (format nil "http://user:pass@127.0.0.1:~D" port)))
     (let ((r (http-get "http://a.test/x?q=1")))
      (values (http-response-body r) (http-response-url r)
	      (mapcar #'(lambda (req) (list (first req) (http-tests--header "Host" req)
					    (http-tests--header "Proxy-Authorization" req)))
		      (reverse *http-tests-requests*))))))
  => "ok" => "http://b.test:8080/y"
  => (("GET http://a.test/x?q=1 HTTP/1.1" ("a.test") ("Basic dXNlcjpwYXNz"))
      ("GET http://b.test:8080/y HTTP/1.1" ("b.test:8080") ("Basic dXNlcjpwYXNz"))))

(deftest http-proxy-not-used ()
  "*http-no-proxy* のホストには直接つなぎ、プロキシの認証の情報を送らない"
  (with-http-tests-server (port (list "HTTP/1.1 200 OK\r\nContent-Length: 0\r\n\r\n"
				      "HTTP/1.1 200 OK\r\nContent-Length: 0\r\n\r\n"))
    (let ((url (format nil "http://127.0.0.1:~D/x" port)))
      (let ((*http-proxy* "http://user:pass@127.0.0.1:1"))
	(http-get url :headers '(("Proxy-Authorization" . "Basic eA==")))
	(let ((*http-no-proxy* nil))
	  (http-get url :proxy nil)))
      (mapcar #'(lambda (req) (list (first req) (http-tests--header "Proxy-Authorization" req)))
	      *http-tests-requests*)))
  => (("GET /x HTTP/1.1" nil) ("GET /x HTTP/1.1" nil)))

(deftest http-proxy-connect-refused ()
  "https は CONNECT を送る。断られたら http-error にし、パスワードを表示しない"
  (with-http-tests-server (port (list "HTTP/1.1 407 Proxy Authentication Required\r\nProxy-Authenticate: Basic realm=\"x\"\r\n\r\n"
				      "HTTP/1.0 403 Forbidden\r\n\r\n<html>"
				      "garbage\r\n"))
    (let ((*http-proxy* (format nil "http://user:pass@127.0.0.1:~D" port)))
      (flet ((try (url)
	       (handler-case (progn (http-get url :headers '(("Cookie" . "c=1") ("User-Agent" . "ua"))) :ok)
		 (http-error (c) (si:*condition-string c)))))
	(let ((e1 (try "https://a.test/secret"))
	      (e2 (try "https://a.test:8443/"))
	      (e3 (try "https://a.test/")))
	  (values (and (string-match "407" e1) (not (string-match "pass" e1)))
		  (and (string-match "403.*a\\.test:8443" e2) t)
		  (and (string-match "garbage" e3) t)
		  ;; プロキシには、パスも Cookie も見せない
		  (car (last *http-tests-requests*)))))))
  => t => t => t
  => ("CONNECT a.test:443 HTTP/1.1"
      ("Host: a.test:443" "User-Agent: ua" "Proxy-Authorization: Basic dXNlcjpwYXNz")
      ""))

(deftest http-proxy-variables-before-loading ()
  ".xyzzy で (require \"http\") より前に設定できる"
  (eval-in-another-xyzzy
   '(progn (setq *http-proxy* "proxy:1") (require "http") *http-proxy*)
   :options "-q")
  => "proxy:1")
