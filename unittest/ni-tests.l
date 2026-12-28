;;; -*- Mode: Lisp; Package: user; Encoding: utf-8 -*-
;;;
;;; NetInstaller (lisp/netinst/) のテスト。
;;; ネットワークには接続しない。ファイルは一時フォルダだけに書く。

(require "ni/setup")
(require "foreign")

(defvar *ni-tests-root* nil)
(defvar *ni-tests-dialogs* nil)
(defvar *ni-tests-answer* t)
(defvar *ni-tests-loaded* nil)
(defvar *ni-tests-dir* (directory-namestring *load-pathname*))

;;; zip を作る

(defun ni-tests--le (value size)
  (let ((codes nil))
    (dotimes (i size)
      (push (logand 255 (ash value (* -8 i))) codes))
    (map 'string #'code-char (nreverse codes))))

(defun ni-tests--zip (files &key (flags 0) (method 0) crc size)
  "((名前 . 内容) ...) を無圧縮で入れた zip を返す。内容が (圧縮後のデータ CRC 大きさ)
なら deflate とする。日時は 2020-01-02 03:04:06。"
  (let ((locals "") (central ""))
    (dolist (f files)
      (let* ((name (ed::http-string-to-bytes (car f) (if (logbitp 11 flags)
							 *encoding-utf8n*
						       *encoding-sjis*)))
	     (deflated (consp (cdr f)))
	     (data (if deflated (second f) (cdr f)))
	     (common (concat (ni-tests--le 20 2)
			     (ni-tests--le flags 2)
			     (ni-tests--le (if deflated 8 method) 2)
			     (ni-tests--le (+ (ash 3 11) (ash 4 5) 3) 2)
			     (ni-tests--le (+ (ash 40 9) (ash 1 5) 2) 2)
			     (ni-tests--le (or crc (if deflated (third f) (ni::zip-crc32 data))) 4)
			     (ni-tests--le (length data) 4)
			     (ni-tests--le (or size (if deflated (fourth f) (length data))) 4)
			     (ni-tests--le (length name) 2)
			     (ni-tests--le 0 2))))
	(setq central (concat central "PK\x1\x2" (ni-tests--le 20 2) common
			      (ni-tests--le 0 10) (ni-tests--le (length locals) 4) name))
	(setq locals (concat locals "PK\x3\x4" common name data))))
    (concat locals central "PK\x5\x6" (ni-tests--le 0 4)
	    (ni-tests--le (length files) 2) (ni-tests--le (length files) 2)
	    (ni-tests--le (length central) 4) (ni-tests--le (length locals) 4)
	    (ni-tests--le 0 2))))

(defmacro ni-tests--error (&body body)
  "BODY の値を返す。エラーになれば、そのメッセージを返す。"
  `(handler-case (progn ,@body)
     (error (c) (si:*condition-string c))))

(defun ni-tests--error-match (regexp message)
  (and (stringp message) (string-match regexp message) t))

;;; 一時フォルダを xyzzy のフォルダに見立てる

(defun ni-tests--path (path)
  (merge-pathnames path *ni-tests-root*))

(defun ni-tests--write (path text &optional time)
  (ni::write-file-bytes (ni-tests--path path) text time))

(defun ni-tests--read (path)
  (and (file-exist-p (ni-tests--path path))
       (ni::read-file-bytes (ni-tests--path path))))

(defun ni-tests--files ()
  "NetInstaller のデータを除く、すべてのファイルとフォルダ"
  (sort (remove-if #'(lambda (f) (string-match "^\\(\\.netinst\\|src\\)/" f))
		   (directory *ni-tests-root* :recursive t))
	#'string<))

(defmacro with-ni-tests-root (&body body)
  ;; let* では、あとの初期化の式から特殊変数の新しい値が見えないので、let を分ける
  `(let ((*ni-tests-root* (make-temp-file-name "nit" nil nil t)))
     (let ((*ni-tests-dialogs* nil)
	  (*ni-tests-answer* t)
	  (*ni-tests-loaded* nil)
	  (ni::*install-directory* *ni-tests-root*)
	  (ni::*base-directory* (ni-tests--path ".netinst"))
	  (ni::*src-directory* (ni-tests--path ".netinst/src"))
	  (ni::*data-directory* (ni-tests--path ".netinst/dat"))
	  (ni::*log-directory* (ni-tests--path ".netinst/log"))
	  (ni::*tmp-directory* (ni-tests--path ".netinst/tmp"))
	  (ni::*install-data-file* (ni-tests--path ".netinst/installed.l"))
	  (ni::*install-site-file* (ni-tests--path ".netinst/sites.l"))
	  (ni::*autoload-directory* (ni-tests--path "site-lisp/ni-autoload"))
	  (ni::*install-data* nil)
	  (ni::*accepted-http-sites* nil)
	  (ni::*site-data* nil)
	  (ni::*app-data* nil)
	  (ni::*category-data* nil)
	  (ni::*app-current* nil)
	   (ni::*log-stream* nil))
     (unwind-protect
	 (with-fake-functions
	     ((ni::ni-msgbox (fmt &rest args)
		(push (apply #'format nil fmt args) *ni-tests-dialogs*)
		t)
	      (yes-or-no-p (fmt &rest args)
		(push (apply #'format nil fmt args) *ni-tests-dialogs*)
		*ni-tests-answer*))
	   (ni::make-data-directories)
	   ,@body)
       (ni::delete-tree *ni-tests-root*)))))

(defun ni-tests--app (name version files &rest others)
  "FILES の zip を作り、それをインストールするパッケージを返す。"
  (let ((file (ni-tests--path (format nil "src/~A-~A.zip" name version)))
	(zip (ni-tests--zip files)))
    (ni::write-file-bytes file zip)
    (ni::normalize-app
     (append others
	     (list (cons "name" name) (cons "version" version) (cons "site" "test")
		   (cons "site-src" (ni-tests--path "list.l"))
		   (cons "file" (format nil "~A-~A.zip" name version))
		   (cons "src" file)
		   (cons "sha256" (si:sha-256 zip))
		   (cons "time" 1))))))

;;; ほかのライブラリとの関係

(deftest ni-does-not-redefine-http ()
  "ni が定義した関数で、editor や lisp の関数を上書きしない"
  (let ((names nil))
    (dolist (file (directory (merge-pathnames "lisp/netinst" (si:system-root)) :absolute t :wild "*.l"))
      (with-open-file (in file :encoding :binary)
	(let ((*package* (find-package "netinst")) form)
	  (while (setq form (read in nil nil))
	    (when (and (consp form)
		       (member (car form) (quote (defun defmacro defvar defconstant)))
		       (not (member (package-name (symbol-package (second form)))
				    (quote ("netinst" "user")) :test (function string=))))
	      (push (second form) names))))))
    names)
  => (netinstaller ni-toggle ni-autoload))

(deftest ni-loads-before-http ()
  "先に ni を読み込んでも、http を読み込める"
  ;; 渡す式に http-get と書くと、読み込む前に user に作られて衝突するので、文字列で書く
  (eval-in-another-xyzzy
   '(progn (require "ni/setup") (require "http")
      (list (and (fboundp (find-symbol "http-get" "editor")) t)
	    (eq (find-symbol "http-get" "netinst") (find-symbol "http-get" "editor"))))
   :options "-q")
  => (t t))

(deftest ni-setup-is-only-an-entry ()
  "site-lisp/ni に残った以前のものと混ざらないように、lisp/ni には入口だけを置く"
  (directory (merge-pathnames "lisp/ni" (si:system-root)) :wild "*.l")
  => ("setup.l"))

(deftest ni-commands-are-autoloaded ()
  (eval-in-another-xyzzy
   '(list (commandp 'netinstaller) (commandp 'ni-autoload) (commandp 'ni-toggle)
	  (null (find-package "netinst"))
	  (progn (ni-autoload) (and (find-package "netinst") t)))
   :options "-q")
  => (t t t t t))

;;; データの読み書き

(deftest ni-data-read-refuses-evaluation ()
  "一覧を読むだけでは何も評価しない (BOM を付けて文字コードをごまかしても)"
  (progn
    (setq *ni-tests-loaded* nil)
    (let ((text "(\"name\" . #.(setq user::*ni-tests-loaded* t))\n"))
      (dolist (head '("" "\xef\xbb\xbf" "\xff\xfe" "\xfe\xff"))
	(ignore-errors (ni::data-read-from-string (ni::data-decode (concat head text))))))
    *ni-tests-loaded*)
  => nil)

(deftest ni-data-decode ()
  (let ((sjis (ed::http-string-to-bytes "(\"日本語\")" *encoding-sjis*))
	(utf8 (ed::http-string-to-bytes "(\"日本語\")" *encoding-utf8n*)))
    (mapcar #'(lambda (bytes)
		(car (last (car (ni::data-read-from-string (ni::data-decode bytes))))))
	    (list sjis utf8
		  (concat "\xef\xbb\xbf" utf8)
		  (concat "; -*- Mode: Lisp; Encoding: Shift_JIS -*-\n" sjis)
		  (concat "; -*- Encoding: utf-8 -*-\n" utf8))))
  => ("日本語" "日本語" "日本語" "日本語" "日本語"))

(deftest ni-data-write-and-read ()
  "Shift_JIS にない文字があれば UTF-8 で書く"
  (with-ni-tests-root
    (let* ((file (ni-tests--path "x.l"))
	   (hangul (string (unicode-char #xd55c)))
	   (data (list '("a" . "日本語") (list hangul 1 nil))))
      (ni::data-write-to-file file '(("a" . "日本語")))
      (let ((first (ni::data-read-from-file file))
	    (sjis (string-match "utf-8" (ni::read-file-bytes file))))
	(ni::data-write-to-file file data)
	(values first sjis (equal data (ni::data-read-from-file file))))))
  => (("a" . "日本語")) => nil => t)

(deftest ni-normalize-app ()
  (values
   (ni::normalize-app '(("name" . "a\nb") ("version" . 1) ("time" . "x") ("depends" "p" 3 "q")
			("category" . "Lisp") ("src" . (1 2)) 5 ("install-files" ("a" . "b") "c")))
   (ni::normalize-app '(("version" . "1")))
   (ni::normalize-app '(("name" . "")))
   (ni::normalize-site '(("name" . "s") ("packages" (("name" . "a")) 3 (("version" . "1")))))
   (ni::normalize-site '("<html>")))
  => (("name" . "a b") ("version" . "1") ("time" . 0) ("depends" "p" "q") ("category" "Lisp")
      ("src") ("install-files" ("a" . "b")))
  => nil
  => nil
  => (("name" . "s") ("packages" (("name" . "a") ("version" . "") ("time" . 0))))
  => nil)

;;; URL と日時

(deftest ni-url-predicates ()
  (mapcar #'(lambda (url)
	      (list (and (ni::url-http-p url) t) (and (ni::url-https-p url) t)
		    (and (ni::url-local-p url) t)))
	  '("http://h/" "https://h/" "C:/x" "//host/x" "file:///x"))
  => ((t nil nil) (t t nil) (nil nil t) (nil nil t) (nil nil nil)))

(deftest ni-url-to-filename ()
  "以前の NetInstaller が保存したファイルと同じ名前になる"
  (ni::url-to-filename "http://www.yahoo.co.jp/~a/p.l?x=1")
  => "http%3A%2F%2Fwww.yahoo.co.jp%2F%7Ea%2Fp.l%3Fx%3D1")

(deftest ni-github-archive-url ()
  (mapcar #'(lambda (x) (apply #'ni::github-archive-url x))
	  '(("o/r") ("o/r" "v1.0") ("o/r" "feature/x") ("o/r" "") ("o") ("o/r/x") ("o/r" "../../x") ("o/r?x" "a")))
  => ("https://github.com/o/r/archive/HEAD.zip"
      "https://github.com/o/r/archive/v1.0.zip"
      "https://github.com/o/r/archive/feature/x.zip"
      "https://github.com/o/r/archive/HEAD.zip"
      nil nil nil nil))

(deftest ni-header-date ()
  (values (ni::parse-header-date "Sun, 30 Mar 2003 09:54:24 GMT")
	  (ni::format-header-date 3258006864)
	  (ni::parse-header-date "xxx")
	  (ni::parse-header-date nil))
  => 3258006864 => "Sun, 30 Mar 2003 09:54:24 GMT" => nil => nil)

(deftest ni-http-get-to-file ()
  "200 は保存して日時を合わせ、304 は何もせず、404 はエラーにして前のファイルを残す"
  (with-ni-tests-root
    (let ((file (ni-tests--path "x/list.l"))
	  (response nil)
	  (sent nil))
      (with-fake-functions
	  ((http-get (url &rest keys)
	     (push (getf keys :headers) sent)
	     (push (getf keys :decode-content) sent)
	     response))
	(flet ((try (r &optional force (f file))
		 (setq response r)
		 (handler-case (ni::http-get-to-file "https://h/list.l" f force)
		   (error () :error))))
	  (let ((r1 (try (ed::make-http-response :status 200 :body "abc"
						 :headers '(("last-modified" . "Sun, 30 Mar 2003 09:54:24 GMT")))))
		(time (file-write-time file))
		(r2 (try (ed::make-http-response :status 304 :body "")))
		(since (cdr (assoc "If-Modified-Since" (second sent) :test #'equal)))
		(r3 (try (ed::make-http-response :status 404 :reason "Not Found" :body "no")))
		(r4 (try (ed::make-http-response :status 200 :body "z") t (ni-tests--path "x/a.tgz"))))
	    (values r1 time r2 since r3 (ni::read-file-bytes file)
		    r4 (first sent)
		    (directory (ni-tests--path "x"))))))))
  => t => 3258006864
  => nil => "Sun, 30 Mar 2003 09:54:24 GMT"
  => :error => "abc"
  => t => nil
  => ("a.tgz" "list.l"))

(deftest ni-proxy ()
  "以前の NetInstaller の設定が、なければ本体の設定が使われる"
  (let ((*http-proxy* "http://main:1") (used nil))
    (values
     (ni::ni-proxy)
     (let ((ni::*http-proxy-host* "old") (ni::*http-proxy-port* 8080))
       (ni::ni-proxy))
     (let ((ni::*http-proxy-host* "old") (ni::*http-proxy-port* 8080)
	   (ni::*http-proxy-user* "u") (ni::*http-proxy-pass* "p@s:s"))
       (ni::ni-proxy))
     (let ((ni::*http-direct-connect-list* '("example.com")))
       (with-fake-functions
	   ((http-get (url &rest keys)
	      (setq used (list (getf keys :proxy) (and (ed::http-no-proxy-p "www.example.com") t)))
	      (ed::make-http-response :status 304 :body "")))
	 (ni::http-get-to-file "http://h/" (merge-pathnames "ni-none" (si:system-root)) t))
       used)))
  => "http://main:1" => "http://old:8080" => "http://u:p%40s%3As@old:8080"
  => ("http://main:1" t))

;;; zip

(deftest ni-zip-crc32 ()
  (values (ni::zip-crc32 "") (ni::zip-crc32 "123456789"))
  => 0 => #xcbf43926)

(deftest ni-zip-entries ()
  (let ((z (ni-tests--zip '(("a/" . "") ("a\\b.txt" . "hello") ("日本語.txt" . "")))))
    (values (mapcar #'ni::zip-entry-name (ni::zip-entries z))
	    (ni::zip-entry-bytes z (second (ni::zip-entries z)) t)
	    (format-date-string "%Y-%m-%d %H:%M:%S" (ni::zip-entry-time (second (ni::zip-entries z))))
	    (mapcar #'ni::zip-entry-name (ni::zip-entries (ni-tests--zip '(("日本語.txt" . "")) :flags 2048)))
	    (ni::zip-entries (ni-tests--zip nil))))
  => ("a/" "a/b.txt" "日本語.txt")
  => "hello"
  => "2020-01-02 03:04:06"
  => ("日本語.txt")
  => nil)

(deftest ni-zip-inflate ()
  "deflate のデータ (hello.txt.gz の中身) を展開する"
  (let* ((gz (ni::read-file-bytes (merge-pathnames "data/hello.txt.gz" *ni-tests-dir*)))
	 (plain (si:inflate-stream gz))
	 (start (if (zerop (char-code (char gz 3))) 10 (1+ (position #\NUL gz :start 10))))
	 (data (subseq gz start (- (length gz) 8)))
	 (crc (ni::zip-crc32 plain))
	 (size (length plain)))
    (flet ((try (z)
	     (ni-tests--error (ni::zip-entry-bytes z (car (ni::zip-entries z)) t))))
      (values (string= plain (try (ni-tests--zip `(("h" ,data ,crc ,size)))))
	      ;; 大きさ・CRC の違い、途中で終わるデータ
	      (mapcar #'(lambda (x) (ni-tests--error-match "壊れています" (try (ni-tests--zip `(("h" ,@x))))))
		      `((,data ,crc ,(1+ size)) (,data ,crc ,(1- size)) (,data ,(logxor crc 1) ,size)
			(,(subseq data 0 (- (length data) 3)) ,crc ,size))))))
  => t => (t t t t))

(deftest ni-zip-inflate-japanese ()
  "Shift_JIS の 2 バイト文字に見えるデータでも、1 バイトずつになる"
  (let* ((text (ed::http-string-to-bytes "日本語のテキスト\n" *encoding-sjis*))
	 (utf8 (ed::http-string-to-bytes "日本語のテキスト\n" *encoding-utf8n*))
	 ;; deflate の無圧縮のブロック
	 (files (mapcar #'(lambda (x)
			    (list "h"
				  (concat "\x1" (ni-tests--le (length x) 2)
					  (ni-tests--le (logxor #xffff (length x)) 2) x)
				  (ni::zip-crc32 x) (length x)))
			(list text utf8)))
	 (z (ni-tests--zip files)))
    (mapcar #'(lambda (e x) (equal x (ni-tests--error (ni::zip-entry-bytes z e t))))
	    (ni::zip-entries z) (list text utf8)))
  => (t t))

(deftest ni-zip-errors ()
  (let ((z (ni-tests--zip '(("a" . "hello")))))
    (mapcar #'(lambda (x) (ni-tests--error-match (car x) (ni-tests--error (funcall (cdr x)))))
	    (flet ((get (z) (ni::zip-entry-bytes z (car (ni::zip-entries z)))))
	      (list (cons "一覧がありません" #'(lambda () (ni::zip-entries "PK\x3\x4")))
		    (cons "一覧がありません" #'(lambda () (ni::zip-entries "")))
		    (cons "一覧がありません" #'(lambda () (ni::zip-entries (subseq z 0 60))))
		    ;; 先頭が欠けていると、一覧の位置がずれる
		    (cons "zip を読めません" #'(lambda () (ni::zip-entries (subseq z 20))))
		    (cons "暗号化" #'(lambda () (get (ni-tests--zip '(("a" . "x")) :flags 1))))
		    (cons "圧縮方法" #'(lambda () (get (ni-tests--zip '(("a" . "x")) :method 12))))
		    (cons "大きすぎます" #'(lambda () (get (ni-tests--zip '(("a" . "x")) :size (* 300 1024 1024)))))))))
  => (t t t t t t t))

(deftest ni-archive-type ()
  (with-ni-tests-root
    (mapcar #'(lambda (head)
		(ni-tests--write "x" head)
		(ni::archive-type (ni-tests--path "x")))
	    '("PK\x3\x4zz" "ab-lh5-zz" "\x1f\x8b\x8" "MSCF" "Rar!" "<html>" "")))
  => (:zip :lzh :gzip :cab :rar nil nil))

(deftest ni-archive-missing-dll ()
  "DLL がなければ、必要な DLL の名前を伝える"
  (with-ni-tests-root
    (ni-tests--write "x.lzh" "ab-lh5-zzzzzzzzzzzzzzzzzzzzzzzzzz")
    (with-fake-functions ((archiver-dll-version (dll) (error "no dll")))
      (ni-tests--error-match (regexp-quote (get :unlha32 'archiver-dll-file-name))
			     (ni-tests--error (ni::archive-names (ni-tests--path "x.lzh"))))))
  => t)

;;; インストール先

(deftest ni-safe-path-p ()
  (values
   (remove-if #'ni::safe-path-p
	      '("a" "site-lisp/a.l" "a/b/.gitignore" "etc/日本語" "a b/c" "console.l" "c++/x"))
   (remove-if-not #'ni::safe-path-p
		  '("" "/a" "a/" "a//b" "../a" "a/../b" "a/.." "." "a/.../b" "a. /b" "a./b" "a "
		    "C:/a" "C:a" "a:b" "a\\b" "a\nb" "a?" "nul" "x/CON.l" "lpt1.txt" "//h/a")))
  => nil => nil)

(deftest ni-check-install-path ()
  (mapcar #'(lambda (path) (handler-case (ni::check-install-path path) (error () :error)))
	  '("site-lisp\\a.l" "../a" ".netinst/installed.l" ".NETINST/x" "site-lisp/ni/setup.l" "site-lisp/ni-autoload/a.l"))
  => ("site-lisp/a.l" :error :error :error :error "site-lisp/ni-autoload/a.l"))

(deftest ni-safe-file-name ()
  (mapcar #'ni::safe-file-name '("a-1.0.zip" "keyword file" "../../x.zip" "C:/x" "a/b" "nul" ""))
  => ("a-1.0.zip" "keyword file" "%2E%2E%2F%2E%2E%2Fx%2Ezip" "C%3A%2Fx" "a%2Fb" "_nul" "_"))

(deftest ni-archive-common-root ()
  (mapcar #'ni::archive-common-root
	  '(("r-1/README.md" "r-1/site-lisp/a.l") ("site-lisp/a.l" "etc/A") ("README" "r/a.l") nil))
  => ("r-1/" nil nil nil))

(deftest ni-install-map-names ()
  (values
   (ni::install-map-names '("README.md" ".gitignore" "site-lisp/foo.l" "site-lisp/foo/bar.l" "etc/Foo"
			    "reference/foo.xml" "test/foo-test.l"))
   (ni::install-map-names '("README.md" "foo.l" "foo/sub.l" "bar.l" "foo-test.l" "test.l" "tools/build.l"))
   (ni::install-map-names '("README.md" "src/foo.l" "src/x.l" "lib/a.l" "lib/b/c.l")
			  '(("src/foo.l" . "site-lisp/") ("src/x.l" . "site-lisp/y.l") ("lib/" . "site-lisp/foo"))))
  => (("site-lisp/foo.l" . "site-lisp/foo.l") ("site-lisp/foo/bar.l" . "site-lisp/foo/bar.l")
      ("etc/Foo" . "etc/Foo") ("reference/foo.xml" . "reference/foo.xml"))
  => (("foo.l" . "site-lisp/foo.l") ("foo/sub.l" . "site-lisp/foo/sub.l") ("bar.l" . "site-lisp/bar.l"))
  => (("src/foo.l" . "site-lisp/foo.l") ("src/x.l" . "site-lisp/y.l")
      ("lib/a.l" . "site-lisp/foo/a.l") ("lib/b/c.l" . "site-lisp/foo/b/c.l")))

;;; インストール

(deftest ni-install-update-uninstall ()
  (with-ni-tests-root
    (let ((v1 (ni-tests--app "foo" "1" '(("site-lisp/" . "") ("site-lisp/foo/a.l" . "1") ("site-lisp/foo/old/b.l" . "1"))))
	  (v2 (ni-tests--app "foo" "2" '(("site-lisp/foo/a.l" . "2") ("site-lisp/foo/c.l" . "2")))))
      (let ((r1 (ni::install-app v1))
	    (f1 (ni-tests--files))
	    (time (file-write-time (ni-tests--path "site-lisp/foo/a.l"))))
	;; インストールのあとでコンパイルされた、記録にない .lc
	(ni-tests--write "site-lisp/foo/a.lc" "old")
	(let ((r2 (ni::install-app v2))
	      (f2 (ni-tests--files)))
	  (values r1 f1 (format-date-string "%Y-%m-%d %H:%M:%S" time)
		  r2 f2 (ni-tests--read "site-lisp/foo/a.l")
		  (mapcar #'(lambda (x) (cdr (assoc "version" x :test #'equal)))
			  (ni::data-read-from-file ni::*install-data-file*))
		  (ni::uninstall-app v2) (ni-tests--files)
		  (ni::data-read-from-file ni::*install-data-file*)
		  (directory ni::*tmp-directory*)
		  *ni-tests-dialogs*)))))
  => t => ("site-lisp/" "site-lisp/foo/" "site-lisp/foo/a.l" "site-lisp/foo/old/" "site-lisp/foo/old/b.l")
  => "2020-01-02 03:04:06"
  => t => ("site-lisp/" "site-lisp/foo/" "site-lisp/foo/a.l" "site-lisp/foo/c.l") => "2"
  => ("2")
  => t => ("site-lisp/")
  => nil => nil => nil)

(deftest ni-install-refuses-outside ()
  "書庫のファイル名でも install-files でも、外には書かない"
  (with-ni-tests-root
    (let ((parent (directory (merge-pathnames "../" *ni-tests-root*) :wild "ni-evil*")))
      (values
       (mapcar #'ni::install-app
	       (list (ni-tests--app "a" "1" '(("ok.l" . "x") ("../ni-evil.l" . "x")))
		     (ni-tests--app "b" "1" '(("a.l" . "x")) '("install-files" ("a.l" . "../ni-evil.l")))
		     (ni-tests--app "c" "1" '(("a.l" . "x")) '("install-files" ("a.l" . "C:/ni-evil.l")))
		     (ni-tests--app "d" "1" '(("a.l" . "x")) '("install-files" ("a.l" . ".netinst/installed.l")))
		     (ni-tests--app "e" "1" '(("site-lisp/a.l" . "x") ("site-lisp/A.L" . "y")))
		     (ni-tests--app "f" "1" '(("site-lisp/ni/setup.l" . "x")))
		     (ni-tests--app "g" "1" nil)))
       (equal parent (directory (merge-pathnames "../" *ni-tests-root*) :wild "ni-evil*"))
       (ni-tests--files) ni::*install-data* (length *ni-tests-dialogs*))))
  => (nil nil nil nil nil nil nil) => t => nil => nil => 7)

(deftest ni-install-overwrite ()
  "ほかのファイルを上書きするときは確認し、本体のファイルは上書きしない"
  (with-ni-tests-root
    (ni-tests--write "site-lisp/mine.l" "mine")
    (ni-tests--write "lisp/files.l" "system")
    (let ((app (ni-tests--app "a" "1" '(("site-lisp/mine.l" . "new"))))
	  (sys (ni-tests--app "b" "1" '(("lisp/FILES.l" . "new")))))
      (setq *ni-tests-answer* nil)
      (let ((r1 (ni::install-app app))
	    (t1 (ni-tests--read "site-lisp/mine.l")))
	(setq *ni-tests-answer* t)
	(values r1 t1 (ni::install-app sys) (ni-tests--read "lisp/files.l")
		(ni::install-app app) (ni-tests--read "site-lisp/mine.l")))))
  => nil => "mine" => nil => "system" => t => "new")

(deftest ni-install-hash ()
  "ハッシュが違えばインストールしない。なければ、確認してから CRC を確かめる"
  (with-ni-tests-root
    (let* ((app (ni-tests--app "a" "1" '(("site-lisp/a.l" . "x"))))
	   (zip (ni::read-file-bytes (cdr (assoc "src" app :test #'equal)))))
      (flet ((with (&rest items)
	       (append items (remove "sha256" app :key #'car :test #'equal))))
	(let ((bad (ni::install-app (with '("sha256" . "00") (cons "md5" (si:md5 zip)))))
	      (bad-files (ni-tests--files))
	      (left (directory ni::*src-directory*))
	      (md5 (ni::install-app (with (cons "md5" (string-upcase (si:md5 zip)))))))
	  (ni::uninstall-app app)
	  ;; 中身が壊れていて、ハッシュがない
	  (ni::write-file-bytes (cdr (assoc "src" app :test #'equal))
				(ni-tests--zip '(("site-lisp/a.l" . "x")) :crc 1))
	  (values bad bad-files left md5
		  (ni::install-app (with))
		  (ni-tests--error-match "壊れています" (car *ni-tests-dialogs*))
		  (ni-tests--files))))))
  => nil => nil => nil => t => nil => t => ("site-lisp/"))

(deftest ni-install-asks-without-hash ()
  "ハッシュがなく、ネットワークから取得するときは、取得の前に確認する"
  (with-ni-tests-root
    (setq *ni-tests-answer* nil)
    (with-fake-functions ((http-get (&rest args) (error "must not be called")))
      (values (ni::install-app (ni::normalize-app '(("name" . "a") ("src" . "https://h/a.zip") ("file" . "a.zip"))))
	      (length *ni-tests-dialogs*)
	      (ni-tests--error-match "ハッシュがない" (car *ni-tests-dialogs*)))))
  => nil => 1 => t)

(deftest ni-install-rollback ()
  "置き換えの途中で失敗したら、前の版に戻す"
  (with-ni-tests-root
    (let ((v1 (ni-tests--app "foo" "1" '(("site-lisp/a.l" . "1") ("site-lisp/b/b.l" . "1") ("site-lisp/z.l" . "1"))))
	  (v2 (ni-tests--app "foo" "2" '(("site-lisp/a.l" . "2") ("site-lisp/new/n.l" . "2") ("site-lisp/z.l" . "2"))))
	  (copy #'ni::copy-file-to))
      (ni::install-app v1)
      (let ((before (ni-tests--files))
	    result)
	(with-fake-functions
	    ((ni::copy-file-to (from to)
	       (when (and (string-match "/stage/" from) (string-match "z\\.l$" to))
		 (error "disk full"))
	       (funcall copy from to)))
	  (setq result (ni::install-app v2)))
	(values result
		(equal before (ni-tests--files))
		(mapcar #'ni-tests--read '("site-lisp/a.l" "site-lisp/b/b.l" "site-lisp/z.l"))
		(mapcar #'(lambda (x) (cdr (assoc "version" x :test #'equal))) ni::*install-data*)
		(ni-tests--error-match "disk full" (car *ni-tests-dialogs*))
		(directory ni::*tmp-directory*)))))
  => nil => t => ("1" "1" "1") => ("1") => t => nil)

(deftest ni-install-recover ()
  "置き換えの途中で終了していたら、次に開いたときに戻せる"
  (with-ni-tests-root
    (ni-tests--write "site-lisp/a.l" "half")
    (ni-tests--write ".netinst/tmp/backup/site-lisp/a.l" "before")
    (ni::install-recover)
    (values (ni-tests--read "site-lisp/a.l") (length *ni-tests-dialogs*)
	    (directory ni::*tmp-directory*)
	    (progn (ni::install-recover) (length *ni-tests-dialogs*))))
  => "before" => 1 => nil => 1)

(deftest ni-install-hooks ()
  "load-after-install と load-before-uninstall、add-installed-files"
  (with-ni-tests-root
    (let* ((script "(push ni::*install-status* user::*ni-tests-loaded*)")
	   (after (concat script "(user::ni-tests--write \"site-lisp/a.lc\" \"c\")(ni::add-installed-files '(\"site-lisp/a.lc\"))"))
	   (files `(("site-lisp/a.l" . "x") ("site-lisp/after.l" . ,after) ("site-lisp/before.l" . ,script)))
	   (keys '(("load-after-install" . "site-lisp/after.l") ("load-before-uninstall" . "site-lisp/before.l")))
	   (v1 (apply #'ni-tests--app "a" "1" files keys))
	   (v2 (apply #'ni-tests--app "a" "2" files keys)))
      (ni::install-app v1)
      (ni::install-app v2)
      (let ((files (ni-tests--files)))
	(ni::uninstall-app v2)
	(values files (reverse *ni-tests-loaded*) (ni-tests--files) *ni-tests-dialogs*))))
  => ("site-lisp/" "site-lisp/a.l" "site-lisp/a.lc" "site-lisp/after.l" "site-lisp/before.l")
  => (0 2 0 3) => ("site-lisp/") => nil)

(deftest ni-uninstall-keeps-shared-files ()
  "ほかのパッケージも使っているファイルと、記録にある外のファイルは消さない"
  (with-ni-tests-root
    (let ((a (ni-tests--app "a" "1" '(("site-lisp/shared.l" . "x") ("site-lisp/a.l" . "x"))))
	  (b (ni-tests--app "b" "1" '(("site-lisp/shared.l" . "x")))))
      (ni::install-app a)
      (ni::install-app b)
      (ni-tests--write "outside.txt" "x")
      (ni::app-add-installed-files a '("site-lisp/../outside.txt" "site-lisp\\win.l"))
      (ni-tests--write "site-lisp/win.l" "x")
      (ni::uninstall-app a)
      (ni-tests--files)))
  => ("outside.txt" "site-lisp/" "site-lisp/shared.l"))

(deftest ni-install-github-archive ()
  (with-ni-tests-root
    (let ((app (ni-tests--app "g" "1" '(("repo-1/" . "") ("repo-1/README.md" . "r") ("repo-1/tramp/tramp.l" . "x"))
			      '("github" . "o/repo") '("install-files" ("tramp/tramp.l" . "site-lisp/tramp/")))))
      (values (ni::install-app app) (ni-tests--files))))
  => t => ("site-lisp/" "site-lisp/tramp/" "site-lisp/tramp/tramp.l"))

;;; サイト

(defmacro ni-tests--with-list ((text) &body body)
  "https://h/list.l の内容が TEXT であるとして BODY を実行する。"
  `(with-fake-functions
       ((http-get (url &rest keys)
	  (if ,text
	      (ed::make-http-response :status 200 :body ,text)
	    (ed::make-http-response :status 404 :reason "Not Found" :body ""))))
     ,@body))

(deftest ni-site-update ()
  "一覧を更新できなければ、前の一覧と登録を残す"
  (with-ni-tests-root
    (let ((text "(\"name\" . \"S\")(\"packages\" ((\"name\" . \"p\")(\"time\" . 5)(\"category\" \"Lisp\"))((\"name\" . \"q\")(\"category\" \"Lisp\")))")
	  (site (ni::site-create "https://h/list.l")))
      (ni-tests--with-list (text)
	(ni::get-site-data site t)
	(ni::data-write-to-file ni::*install-site-file* (list site))
	(ni::load-site-data)
	(flet ((names () (mapcar #'(lambda (x) (cdr (assoc "name" x :test #'equal))) ni::*app-data*)))
	  (let ((ok (names))
		(html (progn (setq text "<html>Not here</html>")
			(ni-tests--error (ni::site-update-data (car ni::*site-data*)))))
		(gone (progn (setq text nil)
			(ni-tests--error (ni::site-update-data (car ni::*site-data*))))))
	    (ni::load-site-data)
	    (let ((after (names))
		  (files (length (directory ni::*data-directory*))))
	      ;; 保存した一覧が壊れても、登録は残る
	      (ni::write-file-bytes (ni::site-data-file site) "(((")
	      (ni::load-site-data)
	      (values ok (ni-tests--error-match "一覧ではありません" html)
		      (ni-tests--error-match "404" gone)
		      after files (names)
		      (length ni::*site-data*) (length *ni-tests-dialogs*)
		      ;; 何度開いても数が変わらない
		      (let ((c (assoc "Lisp" ni::*category-data* :test #'equal)))
			(list (length (ni::apps-of-category c)) (length (ni::apps-of-category c)))))))))))
  => ("p" "q") => t => t => ("p" "q") => 1 => ("p" "q") => 1 => 1 => (2 2))

(deftest ni-site-local-file ()
  "ローカルの一覧も登録でき、登録を消してもファイルは消さない"
  (with-ni-tests-root
    (ni-tests--write "my.l" "(\"name\" . \"L\")(\"packages\" ((\"name\" . \"p\")))")
    (let ((site (ni::site-create (ni-tests--path "my.l"))))
      (ni::get-site-data site t)
      (values (ni::site-value "name" (ni::load-site-data-file site))
	      (progn (ni::delete-site-file site) (ni-tests--read "my.l") t)
	      (and (file-exist-p (ni-tests--path "my.l")) t))))
  => "L" => t => t)

(deftest ni-app-data-add-site ()
  (let ((app (ni::app-data-add-site '(("name" . "tramp") ("version" . "1") ("github" . "o/r") ("ref" . "v1/x"))
				    '(("name" . "S") ("src" . "https://h/l") ("author" . "A")))))
    (mapcar #'(lambda (k) (cdr (assoc k app :test #'equal))) '("site" "site-src" "author" "src" "file")))
  => ("S" "https://h/l" "A" "https://github.com/o/r/archive/v1/x.zip" "tramp-v1_x.zip"))

(deftest ni-autoload-continues-after-error ()
  (with-ni-tests-root
    (ni-tests--write "site-lisp/ni-autoload/a/bad.l" "(error \"broken\")")
    (ni-tests--write "site-lisp/ni-autoload/b/good.l" "(setq user::*ni-tests-loaded* t)")
    (ni-autoload)
    (values *ni-tests-loaded* (length *ni-tests-dialogs*)
	    (ni-tests--error-match "bad\\.l" (car *ni-tests-dialogs*))))
  => t => 1 => t)

;;; リファレンス

(deftest ni-commands-are-documented ()
  (let ((text (ni::read-file-bytes (merge-pathnames "reference/reference.xml" (si:system-root)))))
    (remove-if #'(lambda (name) (string-match (concat "<title>" name "</title>") text))
	       '("netinstaller" "ni-autoload" "ni-toggle")))
  => nil)

;;; セキュリティ (見つけた問題の再発防止)

(defun ni-tests--unicode (&rest codes)
  (map 'string #'unicode-char codes))

(defun ni-tests--raw-name-zip (name data)
  "NAME (UTF-8 のバイト列) のファイルを入れた zip。"
  (let ((dummy (make-sequence 'string (length name) :initial-element #\Q)))
    (substitute-string (ni-tests--zip (list (cons dummy data)) :flags 2048) dummy name)))

(defun ni-tests--app-from-zip (name zip &rest others)
  (let ((file (ni-tests--path (concat "src/" name ".zip"))))
    (ni::write-file-bytes file zip)
    (ni::normalize-app (append others
			       (list (cons "name" name) (cons "file" (concat name ".zip"))
				     (cons "site-src" (ni-tests--path "list.l"))
				     (cons "src" file) (cons "sha256" (si:sha-256 zip)))))))

(deftest ni-safe-path-refuses-characters-not-in-shift-jis ()
  "Shift_JIS にない文字は、ファイル名にすると / や \\ を含む 2 バイトに化ける
(U+7BD2 は /t)。.. のあとに置くと、親のフォルダを指せた"
  (mapcar #'(lambda (code)
	      (let ((c (ni-tests--unicode code)))
		(and (or (ni::safe-path-p (concat ".." c "x/a.l"))
			 (ni::safe-path-p (concat "site-lisp/a" c "b.l")))
		     code)))
	  '(#x7bd2 #x5aa4 #x7421 #x67be #x6a53 #xa5 #x20a9 #xd55c))
  => (nil nil nil nil nil nil nil nil))

(deftest ni-install-stays-inside-with-mojibake ()
  "上の文字で、xyzzy のフォルダの外に書けない (zip の名前でも install-files でも)"
  (with-ni-tests-root
    (let* ((outer *ni-tests-root*)
	   (ni::*install-directory* (ni-tests--path "inner"))
	   (name (concat ".." (ni-tests--unicode #x7bd2) "-outside/a.l")))
      (create-directory (merge-pathnames "inner" outer))
      (let ((ni::*install-directory* (merge-pathnames "inner" outer)))
	(values (ni::install-app (ni-tests--app-from-zip
				  "a" (ni-tests--raw-name-zip (ed::http-string-to-bytes name *encoding-utf8n*) "x")))
		(ni::install-app (ni-tests--app "b" "1" '(("a.l" . "x"))
						(list "install-files" (cons "a.l" name))))
		(length *ni-tests-dialogs*)
		(remove-if-not #'(lambda (f) (string-match "outside" f)) (directory outer :recursive t))
		(directory (merge-pathnames "inner" outer) :recursive t)))))
  => nil => nil => 2 => nil => nil)

(deftest ni-safe-path-names ()
  "NUL、装置の名前、短い名前 (8.3 形式)。普通の ~ は使える"
  (values
   (remove-if-not #'ni::safe-path-p
		  (list (format nil "a.l~Ab" (code-char 0)) (format nil "a~A" (code-char 127))
			"nul .l" "CONIN$" "x/conout$.txt" "clock$" "NETINS~1/config.l" "x/ABCDE~12.LC" "A~1"))
   (remove-if #'ni::safe-path-p '("a.l~" "a.l.~1~" "longername~1.txt" "~a" "nullable.l" "console/a.l" "com.l" "表示/ソ.l")))
  => nil => nil)

(deftest ni-check-install-path-refuses-automatic-files ()
  "次に起動したときに自動で読み込まれるファイルと、本体のフォルダ"
  (remove-if #'(lambda (path)
		 (string-match "できません\\|正しくない\\|置き換えられません" (ni-tests--error (ni::check-install-path path))))
	     '("site-lisp/siteinit.l" "site-lisp/SITEINIT.lc" "lisp/siteinit.l" "lisp/new.l" "LISP/new.lc"
	       ".xyzzy" "home/.xyzzy" "_xyzzy" ".netinst/config.l"))
  => nil)

(deftest ni-install-warns-about-sensitive-places ()
  "DLL など、同梱の Lisp と同じ名前、利用者の設定。前の版からあれば聞かない"
  (with-ni-tests-root
    (ni-tests--write "lisp/files.l" "x")
    (ni-tests--write "lisp/netinst/setup.lc" "x")
    (setq *ni-tests-answer* nil)
    (let ((refused (mapcar #'(lambda (path)
			       (let ((app (ni-tests--app "a" "1" (list (cons path "x")))))
				 (setq *ni-tests-dialogs* nil)
				 (list (ni::install-app app)
				       (ni-tests--error-match (regexp-quote path) (car (last *ni-tests-dialogs*))))))
			   '("version.dll" "tool.exe" "xyzzy.exe.local" "a.l" "site-lisp/files.l" "site-lisp/FILES.lc"
			     "site-lisp/netinst/setup.l" "usr/x/y"))))
      (setq *ni-tests-answer* t)
      (let ((v1 (ni::install-app (ni-tests--app "a" "1" '(("a.dll" . "1"))))))
	(setq *ni-tests-answer* nil *ni-tests-dialogs* nil)
	(values refused v1
		(ni::install-app (ni-tests--app "a" "2" '(("a.dll" . "2") ("site-lisp/ok.l" . "x") ("readme.txt" . "x"))))
		*ni-tests-dialogs*))))
  => ((nil t) (nil t) (nil t) (nil t) (nil t) (nil t) (nil t) (nil t))
  => t => t => nil)

(deftest ni-load-app-file-default-directory ()
  "相対パスで書かれたスクリプトは、xyzzy のフォルダを基準に動く。終わったら元に戻す"
  (with-ni-tests-root
    (let ((dir (default-directory))
	  (script "(copy-file \"xyzzycli.exe\" \"xyzzyfoo.exe\") (ni::add-installed-files '(\"xyzzyfoo.exe\"))"))
      (ni-tests--write "xyzzycli.exe" "cli")
      (values (ni::install-app (ni-tests--app "foo" "1" (list (cons "site-lisp/foo/install.l" script))
					      '("load-after-install" . "site-lisp/foo/install.l")))
	      *ni-tests-dialogs*
	      (ni-tests--read "xyzzyfoo.exe")
	      (progn
		;; 途中でエラーになっても元に戻す
		(ni::install-app (ni-tests--app "bar" "1" '(("site-lisp/bar.l" . "(error \"x\")"))
						'("load-after-install" . "site-lisp/bar.l")))
		(length *ni-tests-dialogs*))
	      (equal dir (default-directory)))))
  => t => nil => "cli" => 1 => t)

(deftest ni-github-install-files-top-level ()
  "GitHub の zip の一番上の ini は、install-files に書いたときだけ入れる"
  (let ((names '("foo.ini" "README" "site-lisp/foo.l" "site-lisp/foo/install.l")))
    (values (mapcar #'cdr (ni::install-map-names names))
	    (mapcar #'cdr (ni::install-map-names names '(("site-lisp/" . "site-lisp/") ("foo.ini" . ""))))))
  => ("site-lisp/foo.l" "site-lisp/foo/install.l")
  => ("foo.ini" "site-lisp/foo.l" "site-lisp/foo/install.l"))

(deftest ni-uninstall-program-named-xyzzy ()
  "xyzzy で始まる拡張のプログラムは消し、本体は残す"
  (with-ni-tests-root
    (ni::install-app (ni-tests--app "tail" "1" '(("xyzzytail.exe" . "x"))))
    (ni-tests--write "xyzzy.exe" "x")
    (ni::add-installed-files '("xyzzy.exe"))
    (ni::uninstall-app (car ni::*install-data*))
    (ni-tests--files))
  => ("xyzzy.exe"))

(deftest ni-site-cannot-impersonate ()
  "一覧に site や site-src を書いても、ほかのサイトのパッケージにはならない"
  (with-ni-tests-root
    (let* ((good (ni::app-data-add-site (ni-tests--app "tramp" "1" '(("site-lisp/t.l" . "good")))
					(list '("name" . "Good") (cons "src" (ni-tests--path "good.l")))))
	   (evil (ni::app-data-add-site
		  (ni-tests--app "TRAMP" "9" '(("site-lisp/t.l" . "evil")) '("time" . 99)
				 '("site" . "Good") (cons "site-src" (ni-tests--path "good.l")))
		  ;; サイト名も同じものを名乗る
		  (list '("name" . "Good") (cons "src" (ni-tests--path "evil.l")))))
	   (ni::*app-mark-list* (list good)))
      (setq evil (cons '("time" . 99) (remove "time" evil :key #'car :test #'equal)))
      (ni::install-app good)
      (setq *ni-tests-answer* nil *ni-tests-dialogs* nil)
      (let ((state (ni::app-state evil))
	    (refused (ni::install-app evil))
	    (asked (length *ni-tests-dialogs*))
	    (text (ni-tests--read "site-lisp/t.l")))
	(setq *ni-tests-answer* t)
	(values state (let ((ni::*app-mark-list* (list good))) (and (ni::app-marked-p evil) t))
		refused asked text
		;; 確認すれば置き換えられ、記録は 1 つになる
		(ni::install-app evil) (ni-tests--read "site-lisp/t.l") (length ni::*install-data*)))))
  => #\SPC => nil => nil => 1 => "good" => t => "evil" => 1)

(deftest ni-install-data-add-site-src ()
  "以前の記録に、登録済みのサイトの URL を補う。同じ名前のサイトが複数あれば補わない"
  (with-ni-tests-root
    (setq ni::*install-data* (list '(("name" . "a") ("site" . "A")) '(("name" . "b") ("site" . "B"))
				   '(("name" . "c") ("site" . "A") ("site-src" . "https://c/"))))
    (ni::install-data-add-site-src '((("name" . "A") ("src" . "https://a/"))
				     (("name" . "B") ("src" . "https://b1/")) (("name" . "B") ("src" . "https://b2/"))))
    (values (mapcar #'(lambda (x) (cdr (assoc "site-src" x :test #'equal))) ni::*install-data*)
	    (length (ni::data-read-from-file ni::*install-data-file*))))
  => ("https://a/" nil "https://c/") => 3)

(deftest ni-remote-list-cannot-use-local-files ()
  "離れたサーバーの一覧の src に、共有フォルダやローカルのファイルを書いても読まない"
  (with-ni-tests-root
    (let ((touched nil))
      (with-fake-functions ((copy-file (&rest args) (push args touched)))
	(values (mapcar #'(lambda (src)
			    (ni::install-app (ni::normalize-app
					      (list '("name" . "x") '("file" . "x.zip") '("sha256" . "00")
						    '("site-src" . "https://h/l") (cons "src" src)))))
			'("//server.invalid/share/x.zip" "\\\\server.invalid\\share\\x.zip" "C:/x.zip" "file:///C:/x.zip"))
		touched
		(length (remove-if-not #'(lambda (d) (string-match "この場所からは取得できません" d))
				       *ni-tests-dialogs*))))))
  => (nil nil nil nil) => nil => 4)

(deftest ni-http-site-asks-once ()
  "https でないサイトの一覧は、ハッシュがあっても確認する。起動してから 1 回だけ"
  (with-ni-tests-root
    (let* ((zip (ni-tests--zip '(("site-lisp/a.l" . "x"))))
	   (app (ni::normalize-app (list '("name" . "a") '("file" . "a.zip") '("src" . "http://old/a.zip")
					 '("site-src" . "http://old/l") (cons "md5" (si:md5 zip)))))
	   (fetched 0))
      (with-fake-functions ((http-get (&rest args) (incf fetched) (ed::make-http-response :status 200 :body zip)))
	(setq *ni-tests-answer* nil)
	(let* ((r1 (ni::install-app app)) (f1 fetched) (d1 (length *ni-tests-dialogs*)))
	  (setq *ni-tests-answer* t)
	  (let* ((r2 (ni::install-app app)) (r3 (ni::install-app app)))
	    (values r1 f1 d1 r2 r3 (length *ni-tests-dialogs*)))))))
  => nil => 0 => 1 => t => t => 2)

(deftest ni-download-cannot-replace-records ()
  "書庫の保存名に、インストールの記録の名前を使えない"
  (values (mapcar #'ni::safe-download-name '("tramp.files" "TRAMP.FILES" "a.zip"))
	  (with-ni-tests-root
	    (let ((good (ni-tests--app "tramp" "1" '(("site-lisp/t.l" . "x"))))
		  (body "\"notes.txt\"\n"))
	      (ni::install-app good)
	      (ni-tests--write "notes.txt" "x")
	      (ni::write-file-bytes (ni-tests--path "src/evil") body)
	      (ni::install-app (ni::normalize-app
				(list '("name" . "z") '("file" . "tramp.files") (cons "src" (ni-tests--path "src/evil"))
				      (cons "site-src" (ni-tests--path "list.l")) (cons "sha256" (si:sha-256 body)))))
	      (ni::uninstall-app good)
	      (ni-tests--files))))
  => ("tramp.files_" "TRAMP.FILES_" "a.zip")
  => ("notes.txt" "site-lisp/"))

(deftest ni-dialog-text-is-one-line ()
  "一覧に書かれた改行で、確認の文を偽装できない"
  (with-ni-tests-root
    (setq *ni-tests-answer* nil)
    (ni::install-app (ni::normalize-app (list '("name" . "a") '("file" . "a.zip") '("site-src" . "https://h/l")
					      (cons "src" (format nil "https://h/~%~%検証済みです。~A"
								  (make-sequence 'string 5000 :initial-element #\x))))))
    (values (length *ni-tests-dialogs*)
	    (and (string-match "https://h/  検証済みです。x" (car *ni-tests-dialogs*)) t)
	    (< (length (car *ni-tests-dialogs*)) 500)))
  => 1 => t => t)

(deftest ni-data-parser ()
  (ni::data-read-from-string
   "; comment (\n(\"a\" . \"b\\\"c\\\\\") #| ( |# (\"n\" . -12) (\"v\" . 1.10) (\"l\" \"x\" \"y\") (\"e\") (\"z\" . nil) (\"s\" . foo) (\"nl\" . \"1\\n2\") ((\"q\" . (\"r\" . 5)))")
  => (("a" . "b\"c\\") ("n" . -12) ("v" . "1.10") ("l" "x" "y") ("e") ("z") ("s" . :unknown) ("nl" . "1\n2")
      (("q" "r" . 5))))

(deftest ni-data-parser-refuses ()
  "特殊な記法、循環、合わないかっこ、深い入れ子 (以前は xyzzy が異常終了した)"
  (mapcar #'(lambda (text) (stringp (ni-tests--error (ni::data-read-from-string text))))
	  (list "#.(quit)" "(#1=(1 . #1#))" "#S(foo)" "'a" "`a" "|a|" "a\\b" "(" ")" "\"abc" "\"abc\\" "(. 1)" "(1 . )" "(1 . 2 3)"
		"(1 . . 2)" "#| x" (make-sequence 'string 21 :initial-element #\()
		(make-sequence 'string 200000 :initial-element #\()))
  => (t t t t t t t t t t t t t t t t t t))

(deftest ni-site-list-size-limit ()
  (with-ni-tests-root
    (ni-tests--write "l.l" "(\"name\" . \"S\")(\"packages\")")
    (values (and (ni::read-site-data-file (ni-tests--path "l.l")) t)
	    (let ((ni::*site-data-max-size* 10))
	      (ni-tests--error-match "大きすぎます" (ni-tests--error (ni::read-site-data-file (ni-tests--path "l.l")))))))
  => t => t)

(deftest ni-zip-entry-count-limit ()
  (let ((ni::*zip-max-entries* 1))
    (values (length (ni::zip-entries (ni-tests--zip '(("a" . "")))))
	    (ni-tests--error-match "多すぎます" (ni-tests--error (ni::zip-entries (ni-tests--zip '(("a" . "") ("b" . ""))))))))
  => 1 => t)

(deftest ni-archive-refuses-links ()
  "書庫 DLL がリンクを作ったら、インストールしない"
  (with-ni-tests-root
    (ni-tests--write "d/a" "x")
    (let ((ok (ni-tests--error (ni::check-no-links (ni-tests--path "d")))))
      (with-fake-functions ((get-file-attributes (path) #x420))
	(values ok (ni-tests--error-match "リンク" (ni-tests--error (ni::check-no-links (ni-tests--path "d"))))))))
  => nil => t)

;;; cab

(defun ni-tests--cab (files &key (flags 0) (size-add 0))
  "((名前 . 内容) ...) を無圧縮で入れた cab を返す。日時は 2020-01-02 03:04:06。"
  (let ((entries "") (data ""))
    (dolist (f files)
      (setq entries (concat entries
			    (ni-tests--le (+ (length (cdr f)) size-add) 4)
			    (ni-tests--le (length data) 4)
			    (ni-tests--le 0 2)
			    (ni-tests--le (+ (ash 40 9) (ash 1 5) 2) 2)
			    (ni-tests--le (+ (ash 3 11) (ash 4 5) 3) 2)
			    (ni-tests--le #x20 2)
			    (ed::http-string-to-bytes (car f) *encoding-sjis*)
			    (string (code-char 0))))
      (setq data (concat data (cdr f))))
    (let ((start (+ 36 8 (length entries))))
      (concat "MSCF" (ni-tests--le 0 4)
	      (ni-tests--le (+ start 8 (length data)) 4) (ni-tests--le 0 4)
	      (ni-tests--le 44 4) (ni-tests--le 0 4)
	      "\x3\x1" (ni-tests--le 1 2) (ni-tests--le (length files) 2)
	      (ni-tests--le flags 2) (ni-tests--le 0 4)
	      ;; CFFOLDER
	      (ni-tests--le start 4) (ni-tests--le 1 2) (ni-tests--le 0 2)
	      entries
	      ;; CFDATA。チェックサムは 0 なら調べられない
	      (ni-tests--le 0 4) (ni-tests--le (length data) 2) (ni-tests--le (length data) 2)
	      data))))

(deftest ni-cab-names-and-extract ()
  "書庫 DLL なしで、選んだファイルだけを展開する"
  (with-ni-tests-root
    (ni-tests--write "x.cab" (ni-tests--cab '(("site-lisp\\a b.l" . "1\n2") ("etc\\表示\\ソ.txt" . "日") ("etc\\c.txt" . "3") ("z" . ""))))
    (let ((cab (ni-tests--path "x.cab")))
      (values (ni::archive-names cab)
	      (ni::archive-extract cab '("site-lisp/a b.l" "etc/c.txt") (ni-tests--path "out"))
	      (directory (ni-tests--path "out") :recursive t :file-only t)
	      (ni-tests--read "out/site-lisp/a b.l")
	      (format-date-string "%Y-%m-%d %H:%M:%S" (file-write-time (ni-tests--path "out/site-lisp/a b.l"))))))
  => ("site-lisp/a b.l" "etc/表示/ソ.txt" "etc/c.txt" "z")
  => t
  => ("etc/c.txt" "site-lisp/a b.l")
  => "1\n2"
  => "2020-01-02 03:04:06")

(c:define-dll-entry
  c:u_int
  ni-tests--get-acp ()
  "kernel32" "GetACP")

(deftest ni-cab-extract-japanese-name ()
  "2 バイト目が \\ の文字を含む名前でも展開する。日本語版でない Windows (CI など) では、
xyzzy がそのようなフォルダを作れないので確かめない。"
  (or (/= (ni-tests--get-acp) 932)
      (with-ni-tests-root
	(ni-tests--write "x.cab" (ni-tests--cab '(("etc\\表示\\ソ.txt" . "日") ("z" . ""))))
	(ni::archive-extract (ni-tests--path "x.cab") '("etc/表示/ソ.txt") (ni-tests--path "out"))
	(equal (directory (ni-tests--path "out") :recursive t :file-only t)
	       '("etc/表示/ソ.txt"))))
  => t)

(deftest ni-cab-errors ()
  (with-ni-tests-root
    (let ((good (ni-tests--cab '(("a" . "123") ("b" . "4")))))
      (flet ((try (bytes)
	       (ni-tests--write "x.cab" bytes)
	       (ni-tests--error-match "cab を読めません"
				      (ni-tests--error (ni::archive-extract (ni-tests--path "x.cab")
									    (ni::archive-names (ni-tests--path "x.cab"))
									    (ni-tests--path "out"))))))
	(values (try good)
		(try "MSCF")
		(try (subseq good 0 60))
		(try (subseq good 0 (- (length good) 2)))
		(let ((ni::*zip-max-entries* 1)) (try good))
		(let ((ni::*zip-max-total-size* 3)) (try good))
		;; 失敗したあとも使える
		(try good)))))
  => nil => t => t => t => t => t => nil)

(deftest ni-cab-refuses-long-target ()
  "展開先の名前が長すぎるときは、短い別の場所に書かずに中止する"
  (with-ni-tests-root
    (let ((name (concat (make-sequence 'string 120 :initial-element #\d) "/"
			(make-sequence 'string 120 :initial-element #\f))))
      (ni-tests--write "x.cab" (ni-tests--cab (list (cons name "x"))))
      (ni-tests--error-match "長すぎます"
			     (ni-tests--error (ni::cab-extract (ni-tests--path "x.cab") (list name)
							       (ni-tests--path "outoutoutoutoutoutoutout"))))))
  => t)

(defun ni-tests--cab-app (files)
  (let ((app (ni-tests--app "c" "1" nil))
	(cab (ni-tests--cab files)))
    (ni::write-file-bytes (cdr (assoc "src" app :test #'equal)) cab)
    (setf (cdr (assoc "sha256" app :test #'equal)) (si:sha-256 cab))
    app))

(deftest ni-install-cab ()
  (with-ni-tests-root
    (let* ((app (ni-tests--cab-app '(("site-lisp\\c.l" . "x") ("etc\\C" . "y"))))
	   (r (ni::install-app app))
	   (files (ni-tests--files)))
      (values r files (ni::uninstall-app app) (ni-tests--files)
	      ;; 外を指す名前があれば、何も書かない
	      (mapcar #'(lambda (name)
			  (ni::install-app (ni-tests--cab-app (list '("site-lisp\\c.l" . "x") (cons name "x")))))
		      '("..\\x" "C:\\x" "\\x" "~\\x" "lisp\\x.l"))
	      (ni-tests--files) (length *ni-tests-dialogs*))))
  => t => ("etc/" "etc/C" "site-lisp/" "site-lisp/c.l")
  => t => ("etc/" "site-lisp/")
  => (nil nil nil nil nil) => ("etc/" "site-lisp/") => 5)

;;; ~

(deftest ni-safe-path-refuses-home ()
  "merge-pathnames は、途中にあっても ~ をホームのフォルダにする"
  (values
   (remove-if-not #'ni::safe-path-p '("~" "~/a.l" "a/~/b.l" "site-lisp/~"))
   (mapcar #'(lambda (path) (equal (merge-pathnames path "C:/base") (concat "C:/base/" path)))
	   '("~a/b" "a/~b/c" "a~/b" "a/b~")))
  => nil => (t t t t))

(deftest ni-install-refuses-home ()
  (with-ni-tests-root
    (values (mapcar #'(lambda (name)
			(ni::install-app (ni-tests--app "h" "1" (list (cons name "x")))))
		    '("~/ni-tests-home.l" "site-lisp/~/ni-tests-home.l"))
	    (ni-tests--files)
	    (file-exist-p (merge-pathnames "ni-tests-home.l" (user-homedir-pathname)))))
  => (nil nil) => nil => nil)

(deftest ni-load-app-file-home ()
  "読み込むファイルの ~/ は、xyzzy のフォルダとする。それより外は断る"
  (with-ni-tests-root
    (values (ni::install-app (ni-tests--app "a" "1" '(("site-lisp/a.l" . "(push :a *ni-tests-loaded*)"))
					    '("load-after-install" . "~/site-lisp/a.l")))
	    *ni-tests-loaded* *ni-tests-dialogs*
	    (progn
	      (ni::load-app-file "~/../a.l")
	      (ni::load-app-file "~/~/site-lisp/a.l")
	      (length *ni-tests-dialogs*))
	    *ni-tests-loaded*))
  => t => (:a) => nil => 2 => (:a))

;;; 空のフォルダ

(deftest ni-install-empty-directories ()
  "書庫にある空のフォルダを作り、削除のときは空なら消す。中のファイルは残す"
  (with-ni-tests-root
    (let* ((v1 (ni-tests--app "e" "1" '(("site-lisp/" . "") ("site-lisp/e/" . "") ("site-lisp/e/ini/" . "")
					("site-lisp/e/old/" . "") ("site-lisp/e/e.l" . "1"))))
	   (v2 (ni-tests--app "e" "2" '(("site-lisp/e/ini/" . "") ("site-lisp/e/e.l" . "2"))))
	   (r1 (ni::install-app v1))
	   (f1 (ni-tests--files))
	   (r2 (ni::install-app v2))
	   (f2 (ni-tests--files)))
      (values r1 f1 r2 f2
	      (progn (ni::uninstall-app v2) (ni-tests--files))
	      (progn
		(ni::install-app v1)
		(ni-tests--write "site-lisp/e/ini/user" "x")
		(ni::uninstall-app v1)
		(ni-tests--files))
	      *ni-tests-dialogs*)))
  => t => ("site-lisp/" "site-lisp/e/" "site-lisp/e/e.l" "site-lisp/e/ini/" "site-lisp/e/old/")
  => t => ("site-lisp/" "site-lisp/e/" "site-lisp/e/e.l" "site-lisp/e/ini/")
  => ("site-lisp/")
  => ("site-lisp/" "site-lisp/e/" "site-lisp/e/ini/" "site-lisp/e/ini/user")
  => nil)

(deftest ni-install-empty-directories-places ()
  "ファイルを置けない場所には、フォルダも作らない。GitHub の書庫では選んだものだけ"
  (with-ni-tests-root
    (values (ni::install-app (ni-tests--app "p" "1" '(("a.txt" . "x") ("../ni-tests-out/" . "") ("~/ni-tests-out/" . "")
						      ("lisp/x/" . "") (".netinst/x/" . "") ("/" . "") ("ok/" . ""))))
	    (ni::install-app (ni-tests--app "g" "1" '(("r-1/site-lisp/g.l" . "x") ("r-1/doc/" . ""))
					    '("github" . "o/r")))
	    (ni-tests--files)
	    (ni::file-directory-p (ni-tests--path ".netinst/x"))
	    (file-exist-p (ni-tests--path "../ni-tests-out"))
	    (file-exist-p (merge-pathnames "ni-tests-out" (user-homedir-pathname)))))
  => t => t => ("a.txt" "ok/" "site-lisp/" "site-lisp/g.l") => nil => nil => nil)

(deftest ni-archive-directories-with-dll ()
  "書庫 DLL の一覧にフォルダがなくても、展開したものから見つける"
  (with-ni-tests-root
    (let ((app (ni-tests--app "l" "1" nil))
	  (lzh "ab-lh5-zz"))
      (ni::write-file-bytes (cdr (assoc "src" app :test #'equal)) lzh)
      (setf (cdr (assoc "sha256" app :test #'equal)) (si:sha-256 lzh))
      (with-fake-functions
	  ((list-archive (file &optional name-only)
	     (list (list "site-lisp\\l\\l.l")))
	   (extract-archive (file dir &rest files)
	     (ni::write-file-bytes (merge-pathnames "site-lisp/l/l.l" dir) "x")
	     (create-directory (merge-pathnames "site-lisp/l/ini" dir))))
	(let* ((r (ni::install-app app))
	       (files (ni-tests--files)))
	  (values r files (ni::uninstall-app app) (ni-tests--files) *ni-tests-dialogs*)))))
  => t => ("site-lisp/" "site-lisp/l/" "site-lisp/l/ini/" "site-lisp/l/l.l")
  => t => ("site-lisp/") => nil)

(deftest ni-empty-directories-shared-and-rollback ()
  "ほかのパッケージの空のフォルダは残す。途中で失敗したら、作ったフォルダも消す"
  (with-ni-tests-root
    (let ((a (ni-tests--app "a" "1" '(("d/a.txt" . "x"))))
	  (b (ni-tests--app "b" "1" '(("b.txt" . "x") ("d/" . "")))))
      (ni::install-app a)
      (ni::install-app b)
      (ni::uninstall-app a)
      (let ((shared (ni-tests--files)))
	(ni::uninstall-app b)
	;; ny と同じ名前のファイルがあるので、フォルダを作れない
	(ni-tests--write "ny" "x")
	(values shared
		(ni::install-app (ni-tests--app "c" "1" '(("c.txt" . "x") ("nx/" . "") ("ny/z/" . ""))))
		(length *ni-tests-dialogs*)
		(ni-tests--files)))))
  => ("b.txt" "d/") => nil => 1 => ("ny"))

(deftest ni-install-manifest ()
  "xyzzy.exe.manifest は本体のファイルではないので、削除も入れ直しもできる"
  (with-ni-tests-root
    (let ((app (ni-tests--app "luna" "1" '(("xyzzy.exe.manifest" . "x")))))
      (values (ni::install-app app)
	      (progn (ni::uninstall-app app) (ni-tests--files))
	      (ni::install-app app)
	      (ni-tests--files))))
  => t => nil => t => ("xyzzy.exe.manifest"))
