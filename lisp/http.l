;;; -*- Mode: Lisp; Package: EDITOR; Encoding: utf-8 -*-
;;;
;;; This file is part of xyzzy.
;;;
;;; http.l --- HTTP / HTTPS のクライアント
;;;
;;; connect (:ssl t なら TLS) の上で HTTP/1.1 のリクエストを送り、レスポンスを
;;; 受け取る。使う前に (require "http") する。
;;;
;;;   (http-get "https://example.com/")
;;;   => #S(http-response status 200 reason "OK" headers (...) body "..." url "...")
;;;   (http-response-body (http-get "https://example.com/"))
;;;   (http-post "https://example.com/form" (http-form-encode '(("q" . "日本語"))))
;;;
;;; - リクエストごとに接続し、Connection: close で受け取ったら閉じる
;;;   (接続を使い回さない)。
;;; - レスポンスの本文は Content-Length・chunked・接続が閉じるまでの
;;;   どれでも読める。Content-Encoding: gzip は展開する (si:inflate-stream)。
;;; - リダイレクト (301 302 303 307 308) は :redirect 回までたどる。301 302 303 は
;;;   GET にし、本文を送らない (HEAD は HEAD のまま)。307 308 はそのまま送り直す。
;;;   https から http へのリダイレクトはたどらない。ほかのホストへのリダイレクト
;;;   では、Authorization と Cookie のヘッダーを送らない。
;;; - 本文の文字コードは、:response-encoding が :auto (既定) なら Content-Type の
;;;   charset、なければテキスト (text/* や JSON・XML など) は判定して (判定できな
;;;   ければ UTF-8)、それ以外はバイト列 (文字コードが 0〜255 の文字の文字列) の
;;;   ままにする。:binary ならいつもバイト列、文字コードを渡せばそれで変換する。
;;; - リクエストの本文は :request-encoding (既定は BOM なしの UTF-8) にして送る。
;;; - 証明書は既定で検証する (:ssl-verify-mode :peer)。TLS は 1.2 と 1.3 を使う
;;;   (Windows の SChannel。TLS 1.3 は Windows 11 から)。
;;; - *http-proxy* を設定すると、プロキシを通す (認証は、なしか Basic)。https は
;;;   CONNECT でつないだ上で TLS を始めるので、プロキシには内容が見えない。
;;; - Cookie の保存と、サーバーの認証 (Basic など) には対応していない
;;;   (ヘッダーは :headers で渡せる)。
;;; - 受信を待つ間も xyzzy は止まらない (ソケットの待ち方による)。C-g で中断できる。

(provide "http")

(in-package "editor")

(export '(http-request http-get http-post http-head
	  http-response http-response-p http-response-status http-response-reason
	  http-response-headers http-response-body http-response-url
	  http-response-header http-form-encode http-url-encode
	  http-error http-error-response
	  *http-user-agent* *http-timeout* *http-max-redirects*
	  *http-proxy* *http-no-proxy*
	  *http-max-response-size*))

(defvar *http-user-agent* "xyzzy-http/1.0"
  "リクエストの User-Agent ヘッダー。")

(defvar *http-timeout* 60
  "受信を待つ秒数。nil なら無制限。")

(defvar *http-max-redirects* 5
  "リダイレクトをたどる回数の既定値。")

(defvar *http-proxy* nil
  "プロキシ。\"http://ホスト:ポート\"。認証が要るなら \"http://ユーザー名:パスワード@ホスト:ポート\"
とし、ユーザー名とパスワードの英数字以外の文字は %XX (UTF-8) で書く。nil なら使わない。")

(defvar *http-no-proxy* '("localhost" "127")
  "プロキシを通さないホストのリスト。\"example.com\" は www.example.com なども含む。
\"192.168\" は 192.168. で始まるアドレス。\"*\" はすべて。")

(defvar *http-max-response-size* (* 100 1024 1024)
  "受け取る本文の最大のバイト数 (展開したあとも)。超えたら http-error にする。
nil なら無制限。")

;; ステータス行、ヘッダー、chunked の長さの 1 行の最大の長さと、ヘッダーの最大の行数
(defconstant *http-max-line-length* 65536)
(defconstant *http-max-header-lines* 1000)

(defstruct http-response
  status					; 200 など
  reason					; "OK" など
  headers				; (("content-type" . "text/html") ...) 名前は小文字
  body					; 文字列 (バイト列のこともある)
  url)					; 最後にリクエストした URL

(define-condition http-error (simple-error)
  (response)
  (:report (lambda (c s)
	     (apply #'format s (simple-condition-format-string c)
		    (simple-condition-format-arguments c)))))

(defun http-response-header (response name)
  "RESPONSE のヘッダー NAME (大文字・小文字は区別しない) の値を返す。
同じ名前のヘッダーが複数あれば、, でつないだものを返す。"
  (let ((values nil))
    (dolist (h (http-response-headers response))
      (when (string-equal (car h) name)
	(push (cdr h) values)))
    (and values (format nil "~{~A~^, ~}" (nreverse values)))))

;;; URL

(defun http-parse-url (url)
  "URL を (SCHEME HOST PORT PATH) に分ける。PATH はクエリを含み、#以降は除く。"
  ;; 改行などがあると、リクエストに余分な行を差し込める
  (when (find-if #'(lambda (c) (or (< (char-code c) 33) (= (char-code c) 127))) url)
    (error "URL に空白や改行を含めることはできません: ~S" url))
  (unless (string-match "^\\([A-Za-z][-+.A-Za-z0-9]*\\)://\\([^/?#]*\\)\\([^#]*\\)" url)
    (error "URL の形式が正しくありません: ~A" url))
  (let ((scheme (string-downcase (match-string 1)))
	(authority (match-string 2))
	(path (match-string 3)))
    (unless (member scheme '("http" "https") :test #'string=)
      (error "対応していない URL です: ~A" url))
    (when (find #\@ authority)
      (error "URL にユーザー名を含めることはできません: ~A" url))
    (let ((host authority)
	  (port nil))
      (when (string-match "^\\(.*\\):\\([0-9]*\\)$" authority)
	(setq host (match-string 1))
	(let ((p (match-string 2)))
	  (when (plusp (length p))
	    (setq port (parse-integer p)))))
      (when (zerop (length host))
	(error "URL にホスト名がありません: ~A" url))
      (list scheme (string-downcase host)
	    (or port (if (string= scheme "https") 443 80))
	    (cond ((zerop (length path)) "/")
		  ((char= (char path 0) #\?) (concat "/" path))
		  (t path))))))

(defun http-default-port-p (scheme port)
  (= port (if (string= scheme "https") 443 80)))

(defun http-merge-url (base location)
  "リダイレクト先 LOCATION を、BASE からの相対 URL として解決する。"
  (cond ((string-match "^[A-Za-z][-+.A-Za-z0-9]*:" location)
	 location)
	(t
	 (multiple-value-bind (scheme host port path) (values-list (http-parse-url base))
	   (let ((origin (format nil "~A://~A~:[:~D~;~*~]"
				 scheme host (http-default-port-p scheme port) port)))
	     (cond ((string-match "^//" location)
		    (concat scheme ":" location))
		   ((string-match "^/" location)
		    (concat origin location))
		   ((string-match "^\\?" location)
		    (concat origin (subseq path 0 (or (position #\? path) (length path))) location))
		   (t
		    (let* ((dir-path (subseq path 0 (or (position #\? path) (length path))))
			   (pos (position #\/ dir-path :from-end t)))
		      (concat origin (subseq dir-path 0 (1+ pos)) location)))))))))

(defun http-url-encode (string &optional (encoding *encoding-utf8n*))
  "STRING を ENCODING (既定は UTF-8) にして、RFC 3986 の unreserved な文字
(英数字と - . _ ~) 以外を %XX にする。"
  (si:www-url-encode (http-string-to-bytes string encoding) nil "0-9A-Za-z---._~"))

(defun http-form-encode (alist &optional (encoding *encoding-utf8n*))
  "((名前 . 値) ...) を application/x-www-form-urlencoded の文字列にする。"
  (format nil "~{~A~^&~}"
	  (mapcar #'(lambda (x)
		      (concat (http-url-encode (princ-to-string (car x)) encoding)
			      "="
			      (http-url-encode (princ-to-string (cdr x)) encoding)))
		  alist)))

;;; 文字コード

(defun http-split-bytes (string)
  "STRING の 2 バイトがまとめられている文字を、1 バイトずつに分ける。
convert-encoding-from-internal や si:inflate-stream の結果は、2 バイトが Shift_JIS の
1 文字に見えると、まとめられていることがある。"
  (if (string-match "[\X100-\Xffff]" string)
      (with-output-to-string (o)
	(dotimes (i (length string))
	  (let ((code (char-code (char string i))))
	    (when (> code 255)
	      (write-char (code-char (ash code -8)) o))
	    (write-char (code-char (logand code 255)) o))))
    string))

(defun http-string-to-bytes (string encoding)
  "STRING を ENCODING にしたバイト列 (文字コードが 0〜255 の文字の文字列) を返す。"
  (http-split-bytes (convert-encoding-from-internal encoding string)))

(defun http-content-type-charset (content-type)
  (when (and content-type
	     (string-matchp ";[ \t]*charset[ \t]*=[ \t]*\"?\\([^\"; \t]+\\)" content-type))
    (match-string 1)))

(defun http-text-content-type-p (content-type)
  (and content-type
       (string-matchp "^[ \t]*\\(text/\\|application/\\([^;]*[+/]\\)?\\(json\\|xml\\|javascript\\|ecmascript\\|x-www-form-urlencoded\\)\\)"
		      content-type)))

(defun http-decode-body (bytes content-type encoding)
  "本文のバイト列 BYTES を、ENCODING (:auto :binary か文字コード) で文字列にする。"
  (cond ((eq encoding :binary)
	 bytes)
	((char-encoding-p encoding)
	 (convert-encoding-to-internal encoding bytes))
	(t
	 (let* ((charset (http-content-type-charset content-type))
		(enc (and charset (gethash (string-downcase charset) *mime-charset-name-hash-table*))))
	   (cond ((char-encoding-p enc)
		  (convert-encoding-to-internal enc bytes))
		 ((http-text-content-type-p content-type)
		  (let ((detected (detect-char-encoding bytes)))
		    (convert-encoding-to-internal
		     (if (and (char-encoding-p detected)
			      (not (eq (char-encoding-type detected) :auto-detect)))
			 detected
		       *encoding-utf8n*)
		     bytes)))
		 (t bytes))))))

;;; リクエスト

(defun http-header-present-p (name headers)
  (find name headers :key #'car :test #'string-equal))

(defun http-request-string (method scheme host port path headers body-length)
  "送るリクエストの行とヘッダー (空行まで) を返す。HEADERS ((名前 . 値) ...) で
既定のヘッダー (Host User-Agent Accept Accept-Encoding Connection) を置き換えられる。
値が nil のヘッダーは送らない。"
  (let ((defaults (list (cons "Host" (if (http-default-port-p scheme port)
					 host
				       (format nil "~A:~D" host port)))
			(cons "User-Agent" *http-user-agent*)
			(cons "Accept" "*/*")
			(cons "Accept-Encoding" "gzip")
			(cons "Connection" "close"))))
    (with-output-to-string (o)
      (format o "~A ~A HTTP/1.1\r\n" method path)
      (dolist (h defaults)
	(unless (http-header-present-p (car h) headers)
	  (format o "~A: ~A\r\n" (car h) (cdr h))))
      (dolist (h headers)
	(when (cdr h)
	  (when (find-if #'(lambda (c) (member c '(#\RET #\LFD)))
			 (concat (car h) (princ-to-string (cdr h))))
	    (error "ヘッダーに改行を含めることはできません: ~A" (car h)))
	  (format o "~A: ~A\r\n" (car h) (cdr h))))
      (when (and body-length (not (http-header-present-p "Content-Length" headers)))
	(format o "Content-Length: ~D\r\n" body-length))
      (format o "\r\n"))))

;;; レスポンス

(defun http-check-size (n)
  (when (and *http-max-response-size* (> n *http-max-response-size*))
    (error 'http-error :format-string "レスポンスが大きすぎます (~D バイトまで)"
	   :format-arguments (list *http-max-response-size*))))

(defun http-read-line (stream)
  "STREAM から 1 行 (LF まで、CR を除く) を読む。終わりなら nil。"
  (let ((n 0)
	(c nil))
    (let ((line (with-output-to-string (o)
		  (loop
		    (setq c (read-char stream nil nil))
		    (when (or (null c) (char= c #\LFD))
		      (return))
		    (when (> (incf n) *http-max-line-length*)
		      (error 'http-error :format-string "レスポンスのヘッダーが長すぎます"
			     :format-arguments nil))
		    (write-char c o)))))
      (and (or c (plusp n))
	   (string-right-trim '(#\RET) line)))))

(defun http-read-bytes (stream n)
  "STREAM から N バイト読む。途中で終われば http-error。"
  (http-check-size n)
  (let ((rest n)
	(chunk (make-vector (min 65536 (max n 1)) :element-type 'character :fill-pointer 0)))
    (with-output-to-string (o)
      (loop
	(when (<= rest 0)
	  (return))
	(setf (fill-pointer chunk) 0)
	(unless (and (read-into chunk stream nil nil (min rest (array-dimension chunk 0)))
		     (plusp (length chunk)))
	  (error 'http-error :format-string "レスポンスが途中で終わりました"
		 :format-arguments nil))
	(princ chunk o)
	(decf rest (length chunk))))))

(defun http-read-to-end (stream)
  (with-output-to-string (o)
    (let ((total 0)
	  (chunk (make-vector 65536 :element-type 'character :fill-pointer 0)))
      (loop
	(setf (fill-pointer chunk) 0)
	(unless (read-into chunk stream nil nil)
	  (return))
	(http-check-size (incf total (length chunk)))
	(princ chunk o)))))

(defun http-read-chunked (stream)
  (let ((total 0))
  (with-output-to-string (o)
    (loop
      (let ((line (http-read-line stream)))
	(unless line
	  (error 'http-error :format-string "レスポンスが途中で終わりました"
		 :format-arguments nil))
	(let ((size (parse-integer line :end (or (position #\; line) (length line))
				   :radix 16 :junk-allowed t)))
	  (unless (and size (>= size 0))
	    (error 'http-error :format-string "chunked の長さが正しくありません: ~A"
		   :format-arguments (list line)))
	  (when (zerop size)
	    ;; トレーラーを読み捨てる
	    (loop
	      (let ((l (http-read-line stream)))
		(when (or (null l) (zerop (length l)))
		  (return))))
	    (return))
	  (http-check-size (incf total size))
	  (princ (http-read-bytes stream size) o)
	  (http-read-line stream)))))))

(defun http-read-status-and-headers (stream)
  "ステータス行とヘッダーを読み、ステータス・理由・ヘッダーを多値で返す。
1xx (100 Continue など) は読み飛ばす。"
  (loop
    (let ((line (http-read-line stream)))
      (unless line
	(error 'http-error :format-string "レスポンスが届く前に、接続が閉じられました"
	       :format-arguments nil))
      (unless (string-match "^HTTP/[0-9.]+[ \t]+\\([0-9][0-9][0-9]\\)[ \t]*\\(.*\\)$" line)
	(error 'http-error :format-string "HTTP のレスポンスではありません: ~A"
	       :format-arguments (list line)))
      (let ((status (parse-integer (match-string 1)))
	    (reason (match-string 2))
	    (headers nil)
	    (lines 0))
	(loop
	  (when (> (incf lines) *http-max-header-lines*)
	    (error 'http-error :format-string "レスポンスのヘッダーが多すぎます"
		   :format-arguments nil))
	  (let ((h (http-read-line stream)))
	    (when (or (null h) (zerop (length h)))
	      (return))
	    (cond ((and headers (member (char h 0) '(#\SPC #\TAB)))
		   ;; 折り返された行は前の値に続ける
		   (setf (cdar headers) (concat (cdar headers) " " (string-trim " \t" h))))
		  ((string-match "^\\([^:]+\\):[ \t]*\\(.*\\)$" h)
		   (push (cons (string-downcase (match-string 1))
			       (string-right-trim " \t" (match-string 2)))
			 headers)))))
	(unless (<= 100 status 199)
	  (return (values status reason (nreverse headers))))))))

(defun http-read-response (stream method &key (response-encoding :auto) (decode-content t))
  "STREAM から HTTP のレスポンスを読み、http-response を返す (url は設定しない)。"
  (multiple-value-bind (status reason headers)
      (http-read-status-and-headers stream)
    (flet ((header (name) (cdr (assoc name headers :test #'string=))))
      (let* ((bytes (cond ((or (string-equal method "HEAD")
			       (= status 204) (= status 304))
			   "")
			  ((and (header "transfer-encoding")
				(string-matchp "chunked" (header "transfer-encoding")))
			   (http-read-chunked stream))
			  ((header "content-length")
			   (let ((n (parse-integer (header "content-length") :junk-allowed t)))
			     (unless (and n (>= n 0))
			       (error 'http-error :format-string "Content-Length が正しくありません: ~A"
				      :format-arguments (list (header "content-length"))))
			     (http-read-bytes stream n)))
			  (t
			   (http-read-to-end stream))))
	     (coding (header "content-encoding")))
	(when (and decode-content coding (plusp (length bytes))
		   (string-matchp "^[ \t]*\\(x-\\)?gzip[ \t]*$" coding))
	  (setq bytes (http-split-bytes
		       (si:inflate-stream bytes nil *http-max-response-size*))))
	(make-http-response :status status :reason reason :headers headers
			    :body (http-decode-body bytes (header "content-type")
						    response-encoding))))))

;;; プロキシ

(defun http-percent-decode (string)
  "STRING の %XX をバイトにする。ほかの文字は UTF-8 のバイト列にする。"
  (let ((s (http-string-to-bytes string *encoding-utf8n*))
	(i 0))
    (with-output-to-string (o)
      (while (< i (length s))
	(if (and (char= (char s i) #\%)
		 (< (+ i 2) (length s))
		 (digit-char-p (char s (+ i 1)) 16)
		 (digit-char-p (char s (+ i 2)) 16))
	    (progn
	      (write-char (code-char (parse-integer s :start (+ i 1) :end (+ i 3) :radix 16)) o)
	      (incf i 3))
	  (progn
	    (write-char (char s i) o)
	    (incf i)))))))

(defun http-parse-proxy (proxy)
  "PROXY を (HOST PORT AUTHORIZATION) に分ける。AUTHORIZATION は Proxy-Authorization
ヘッダーの値で、認証しないなら nil。"
  ;; パスワードが書かれていることがあるので、エラーに PROXY を含めない
  (unless (and (stringp proxy)
	       (string-matchp "^\\(http://\\)?\\(\\([^@/ \t\r\n]*\\)@\\)?\\([-_.A-Za-z0-9]+\\)\\(:\\([0-9]+\\)\\)?/?$" proxy))
    (error "プロキシの指定が正しくありません (\"http://ホスト:ポート\" の形で指定してください)"))
  (let ((account (match-string 3))
	(host (match-string 4))
	(port (match-string 6)))
    (when (and account (not (find #\: account)))
      (setq account (concat account ":")))
    (list (string-downcase host)
	  (if port (parse-integer port) 80)
	  (and account
	       (concat "Basic "
		       (remove #\LFD (si:base64-encode (http-percent-decode account))))))))

(defun http-no-proxy-p (host)
  "HOST が *http-no-proxy* にあれば t を返す。"
  (let ((host (string-downcase host)))
    (dolist (x *http-no-proxy* nil)
      ;; "*.example.com" と ".example.com" は "example.com" と同じ
      (let ((x (string-trim "." (substitute-string (string-downcase x) "^\\*\\." ""))))
	(when (cond ((string= x "") nil)
		    ((string= x "*") t)
		    ((string= x host) t)
		    ((string-match "^[0-9.]+$" x)
		     (string-match (concat "^" (regexp-quote x) "\\.") host))
		    (t
		     (string-match (concat "\\." (regexp-quote x) "$") host)))
	  (return t))))))

(defun http-header-value (name headers)
  (cdr (assoc name headers :test #'string-equal)))

(defun http-connect-tunnel (stream host port headers authorization)
  "プロキシにつないだ STREAM で CONNECT を送り、HOST の PORT までつないでもらう。"
  (let ((target (format nil "~A:~D" host port)))
    (princ (http-request-string "CONNECT" "http" host port target
				(list (cons "Host" target)
				      (cons "User-Agent"
					    (or (http-header-value "User-Agent" headers)
						*http-user-agent*))
				      (cons "Accept" nil)
				      (cons "Accept-Encoding" nil)
				      (cons "Connection" nil)
				      (cons "Proxy-Authorization" authorization))
				nil)
	   stream)
    (finish-output stream)
    (multiple-value-bind (status reason)
	(http-read-status-and-headers stream)
      (unless (<= 200 status 299)
	(error 'http-error
	       :format-string (if (= status 407)
				  "プロキシの認証に失敗しました (~D ~A)。*http-proxy* のユーザー名とパスワードを確かめてください"
				"プロキシが接続を断りました (~D ~A): ~A")
	       :format-arguments (list status reason target))))))

;;; 送受信

(defun http-request-1 (method url headers body ssl-verify-mode response-encoding timeout
			      &optional (decode-content t) proxy)
  (multiple-value-bind (scheme host port path) (values-list (http-parse-url url))
    (let* ((ssl (string= scheme "https"))
	   (proxy (and proxy (not (http-no-proxy-p host))
		       (http-parse-proxy proxy)))
	   (authorization (and proxy
			       (or (third proxy)
				   (http-header-value "Proxy-Authorization" headers))))
	   (stream (if proxy
		       (connect (first proxy) (second proxy) :encoding :binary)
		     (connect host port :encoding :binary
			      :ssl ssl :ssl-verify-mode ssl-verify-mode))))
      (unwind-protect
	  (progn
	    (when timeout
	      (socket-stream-set-timeout stream timeout))
	    (when (and proxy ssl)
	      (http-connect-tunnel stream host port headers authorization)
	      (ssl-do-handshake stream host :ssl-verify-mode ssl-verify-mode)
	      (when timeout
		(socket-stream-set-timeout stream timeout)))
	    ;; プロキシの認証の情報は、プロキシだけに送る
	    (setq headers (remove "Proxy-Authorization" headers
				  :key #'car :test #'string-equal))
	    (when (and proxy (not ssl))
	      (setq path (format nil "http://~A~:[:~D~;~*~]~A"
				 host (http-default-port-p scheme port) port path))
	      (push (cons "Proxy-Authorization" authorization) headers))
	    (princ (http-request-string method scheme host port path headers
					(and body (length body)))
		   stream)
	    (when body
	      (princ body stream))
	    (finish-output stream)
	    (let ((response (http-read-response stream method
						:response-encoding response-encoding
						:decode-content decode-content)))
	      (setf (http-response-url response) url)
	      response))
	;; 閉じるときのエラー (相手が先に切断したときなど) で、受け取った
	;; レスポンスや本来のエラーを隠さない
	(ignore-errors (close stream))))))

(defun http-same-site-p (url next)
  "URL から NEXT へのリダイレクトで、認証の情報を送ってよければ t を返す。ホストと
ポートが同じか、同じホストの http から https (どちらも既定のポート) のとき。"
  (multiple-value-bind (s1 h1 p1) (values-list (http-parse-url url))
    (multiple-value-bind (s2 h2 p2) (values-list (http-parse-url next))
      (and (string= h1 h2)
	   (or (= p1 p2)
	       (and (= p1 80) (= p2 443) (string= s1 "http") (string= s2 "https")))))))

(defun http-request (method url &key headers body
			    (request-encoding *encoding-utf8n*)
			    (response-encoding :auto)
			    (decode-content t)
			    (redirect *http-max-redirects*)
			    (ssl-verify-mode :peer)
			    (timeout *http-timeout*)
			    (proxy *http-proxy*)
			    error)
  "METHOD (\"GET\" など) で URL にリクエストを送り、http-response を返す。
HEADERS は ((名前 . 値) ...)。BODY は送る本文の文字列で、REQUEST-ENCODING に
して送る (:binary なら変換しない)。RESPONSE-ENCODING は :auto :binary か
文字コード。DECODE-CONTENT が nil なら、Content-Encoding: gzip の本文を展開しない。
REDIRECT はリダイレクトをたどる回数 (nil か 0 ならたどらない)。
PROXY はプロキシ (*http-proxy* と同じ形式。nil なら使わない)。
ERROR が non-nil なら、ステータスが 400 以上のときに http-error にする。"
  (let ((method (string-upcase (string method)))
	(bytes (and body (if (eq request-encoding :binary)
			     body
			   (http-string-to-bytes body request-encoding))))
	(count 0))
    (unless (string-match "^[A-Z]+$" method)
      (error "メソッドの名前が正しくありません: ~S" method))
    (loop
      (let* ((response (http-request-1 method url headers bytes ssl-verify-mode
				       response-encoding timeout decode-content proxy))
	     (status (http-response-status response))
	     (location (http-response-header response "location")))
	(cond ((and (member status '(301 302 303 307 308))
		    location redirect (< count redirect))
	       (let ((next (http-merge-url url (substitute-string location " " "%20"))))
		 (when (and (string-matchp "^https:" url)
			    (not (string-matchp "^https:" next)))
		   (error 'http-error
			  :format-string "https から https でない URL へはリダイレクトしません: ~A"
			  :format-arguments (list next)))
		 (unless (http-same-site-p url next)
		   ;; ほかのホストには認証の情報を送らない
		   (setq headers (remove-if #'(lambda (h)
						(member (car h) '("Authorization" "Cookie" "Proxy-Authorization")
							:test #'string-equal))
					    headers)))
		 (when (and (member status '(301 302 303))
			    (not (string= method "HEAD")))
		   (setq method "GET" bytes nil)
		   (setq headers (remove-if #'(lambda (h)
						(member (car h) '("Content-Type" "Content-Length")
							:test #'string-equal))
					    headers)))
		 (setq url next)
		 (incf count)))
	      ((and error (>= status 400))
	       (error 'http-error :format-string "~A~%~D ~A" :response response
		      :format-arguments (list url status (http-response-reason response))))
	      (t
	       (return response)))))))

(defun http-get (url &rest keys)
  "URL を GET する。キーワード引数は http-request と同じ。"
  (apply #'http-request "GET" url keys))

(defun http-head (url &rest keys)
  "URL を HEAD する。キーワード引数は http-request と同じ。"
  (apply #'http-request "HEAD" url keys))

(defun http-post (url body &rest keys &key (content-type "application/x-www-form-urlencoded") headers &allow-other-keys)
  "URL に BODY を POST する。Content-Type は CONTENT-TYPE (既定は
application/x-www-form-urlencoded)。HEADERS に Content-Type があればそちらを使う。
ほかのキーワード引数は http-request と同じ。"
  (let ((keys (copy-list keys)))
    (remf keys :content-type)
    (remf keys :headers)
    (apply #'http-request "POST" url
	   :body body
	   :headers (if (http-header-present-p "Content-Type" headers)
			headers
		      (cons (cons "Content-Type" content-type) headers))
	   keys)))
