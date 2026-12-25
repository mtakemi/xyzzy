;;; -*- mode: lisp; package: user; Encoding: utf-8 -*-
;;;
;;; 正規表現 (string-match, scan-buffer, substitute-string など) のテスト。

;;; string-match と一致位置

(deftest regex-string-match-position ()
  (progn
    (string-match "b+" "abbbc")
    (values (match-beginning 0) (match-end 0) (match-string 0)))
  => 1
  => 4
  => "bbb")

(deftest regex-string-match-fail ()
  (string-match "z" "abc")
  => nil)

(deftest regex-string-match-start ()
  "第 3 引数で検索を始める位置を指定できる"
  (values (string-match "b" "abcb" 2)
          (string-match "a" "abc" 1))
  => 3
  => nil)

(deftest regex-groups ()
  (progn
    (string-match "\\(a\\)\\(b*\\)\\(c\\)" "xabbc")
    (values (match-string 1) (match-string 2) (match-string 3) (match-beginning 2)))
  => "a"
  => "bb"
  => "c"
  => 2)

(deftest regex-unmatched-group ()
  "一致しなかったグループの位置は nil"
  (progn
    (string-match "\\(a\\)\\|\\(b\\)" "b")
    (values (match-beginning 1) (match-beginning 2)))
  => nil
  => 0)

(deftest regex-shy-group ()
  "\\(?: \\) は番号を付けないグループ"
  (progn
    (string-match "\\(?:ab\\)+\\(c\\)" "ababc")
    (values (match-string 0) (match-string 1)))
  => "ababc"
  => "c")

(deftest regex-back-reference ()
  (progn
    (string-match "\\(ab\\)\\1" "xababy")
    (match-string 0))
  => "abab")

(deftest regex-alternation ()
  (progn
    (string-match "foo\\|bar" "xxbar")
    (match-string 0))
  => "bar")

(deftest regex-anchors ()
  (values (string-match "^abc$" "abc")
          (string-match "^abc$" "xabc")
          (string-match "\\`abc\\'" "abc")
          (string-match "\\`abc" "xabc"))
  => 0
  => nil
  => 0
  => nil)

(deftest regex-case-sensitivity ()
  "string-match は大文字小文字を区別し、string-matchp は区別しない"
  (values (string-match "ABC" "xabc")
          (string-matchp "ABC" "xabc"))
  => nil
  => 1)

(deftest regex-character-class ()
  (values (string-match "[0-9]+" "abc123def")
          (string-match "[^a-z]" "abc123"))
  => 3
  => 3)

(deftest regex-interval ()
  (progn
    (string-match "a\\{2,3\\}" "xaaaa")
    (values (match-beginning 0) (match-string 0)))
  => 1
  => "aaa")

(deftest regex-non-greedy ()
  (values (progn (string-match "a*?" "aaa") (match-end 0))
          (progn (string-match "a+?" "aaa") (match-end 0)))
  => 0
  => 1)

(deftest regex-dot-does-not-match-newline ()
  (string-match "a.c" (format nil "a~%c"))
  => nil)

(deftest regex-word-boundary ()
  (values (progn (string-match "\\<foo\\>" "afoo foo") (match-beginning 0))
          (progn (string-match "\\bfoo" "afoo foo") (match-beginning 0)))
  => 5
  => 5)

(deftest regex-empty-match ()
  (progn
    (string-match "x*" "")
    (values (match-beginning 0) (match-end 0)))
  => 0
  => 0)

(deftest regex-japanese ()
  "全角文字も 1 文字として扱われる"
  (values (progn (string-match "日本+" "これは日本本語")
                 (list (match-beginning 0) (match-string 0)))
          (progn (string-match "[ぁ-ん]+" "漢字ひらがなカタカナ")
                 (match-string 0)))
  => (3 "日本本")
  => "ひらがな")

(deftest regex-unbalanced-paren-error ()
  (string-match "\\(" "a(b")
  !! simple-error)


;;; regexp-quote / compile-regexp

(deftest regex-regexp-quote ()
  (values (regexp-quote "a.b*c[d]^$\\")
          (string-match (regexp-quote "a.b") "axb a.b"))
  => "a\\.b\\*c\\[d]\\^\\$\\\\"
  => 4)

(deftest regex-compile-regexp ()
  (let ((re (compile-regexp "a+b")))
    (values (regexpp re)
            (string-match re "xaab")))
  => t
  => 1)


;;; substitute-string / string-looking-at

(deftest regex-substitute-string ()
  "置換後の文字列と置換した回数を返す"
  (substitute-string "hello world" "o" "0")
  => "hell0 w0rld"
  => 2)

(deftest regex-substitute-string-group ()
  (substitute-string "2024-12-20" "\\([0-9]+\\)-\\([0-9]+\\)-\\([0-9]+\\)" "\\3/\\2/\\1")
  => "20/12/2024"
  => 1)

(deftest regex-substitute-string-case-fold ()
  (substitute-string "ABC abc" "abc" "x" :case-fold t)
  => "x x"
  => 2)

(deftest regex-string-looking-at ()
  (values (string-looking-at "ab" "abc")
          (string-looking-at "bc" "abc")
          (string-looking-at "bc" "abc" :start 1))
  => 0
  => nil
  => 1)


;;; バッファでの検索と置換

(deftest regex-scan-buffer-forward ()
  (with-temp-buffer
    (insert "foo bar baz")
    (goto-char (point-min))
    (values (scan-buffer "ba." :regexp t) (point) (match-string 0)))
  => t
  => 4
  => "bar")

(deftest regex-scan-buffer-tail ()
  ":tail t なら一致した文字列の後ろに移動する"
  (with-temp-buffer
    (insert "foo bar baz")
    (goto-char (point-min))
    (scan-buffer "ba." :regexp t :tail t)
    (point))
  => 7)

(deftest regex-scan-buffer-reverse ()
  (with-temp-buffer
    (insert "foo bar baz")
    (goto-char (point-max))
    (values (scan-buffer "ba." :regexp t :reverse t) (point) (match-string 0)))
  => t
  => 8
  => "baz")

(deftest regex-scan-buffer-not-found ()
  "見つからなければ nil を返し、ポイントは動かない"
  (with-temp-buffer
    (insert "foo bar baz")
    (goto-char (point-min))
    (values (scan-buffer "qux" :regexp t) (= (point) (point-min))))
  => nil
  => t)

(deftest regex-scan-buffer-case-fold ()
  (with-temp-buffer
    (insert "foo bar baz")
    (goto-char (point-min))
    (values (scan-buffer "BAR" :case-fold t) (point)))
  => t
  => 4)

(deftest regex-scan-buffer-loop ()
  "一致したものをすべて集める"
  (with-temp-buffer
    (insert "a1 b22 c333")
    (goto-char (point-min))
    (let ((r nil))
      (while (scan-buffer "[0-9]+" :regexp t :tail t)
        (push (match-string 0) r))
      (nreverse r)))
  => ("1" "22" "333"))

(deftest regex-replace-match ()
  (with-temp-buffer
    (insert "foo bar")
    (goto-char (point-min))
    (scan-buffer "\\(b\\)ar" :regexp t)
    (replace-match "X\\1Y")
    (buffer-substring (point-min) (point-max)))
  => "foo XbY")

(deftest regex-looking-at ()
  (with-temp-buffer
    (insert "foo bar")
    (goto-char (point-min))
    (values (looking-at "fo+") (match-end 0) (looking-at "bar")))
  => t
  => 3
  => nil)

(deftest string-match-long-string ()
  "32767 文字を超える文字列でも、後ろのほうまで調べられる (Debug 版では異常終了した)"
  (let ((s (concat (make-sequence 'string 70000 :initial-element #\a) "xyz\nend")))
    (list (string-match "xyz" s)
	  (string-match "^end$" s)
	  (string-match "a+x" s 69990)
	  (string-match "nothing" s)
	  (and (string-looking-at "xyz" s :start 70000) t)))
  => (70000 70004 69990 nil t))
