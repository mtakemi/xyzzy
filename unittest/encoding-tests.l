;;; -*- mode: lisp; package: user; Encoding: utf-8 -*-
;;;
;;; 文字エンコーディングの変換 (convert-encoding-from-internal /
;;; convert-encoding-to-internal) と全角・半角変換のテスト。
;;; 文字コードの判別 (detect-char-encoding) やファイルを開くときの判別は
;;; editor-tests.l / system-tests.l にある。
;;;
;;; convert-encoding-from-internal が返す文字列は、2 バイトが 1 文字に
;;; まとめられていることがあるので、encoding-tests--bytes でバイト列に
;;; 展開してから比較する。

(defun encoding-tests--bytes (string)
  "STRING をバイト値のリストに展開する。"
  (let ((r nil))
    (dotimes (i (length string) (nreverse r))
      (let ((c (char-code (char string i))))
        (if (> c 255)
            (progn
              (push (ash c -8) r)
              (push (logand c 255) r))
          (push c r))))))

(defun encoding-tests--string (bytes)
  "バイト値のリスト BYTES を、convert-encoding-to-internal に渡せる文字列にする。"
  (map 'string #'code-char bytes))

(defun encoding-tests--encode (encoding string)
  (encoding-tests--bytes (convert-encoding-from-internal encoding string)))

(defun encoding-tests--decode (encoding bytes)
  (convert-encoding-to-internal encoding (encoding-tests--string bytes)))


;;; 内部コード -> 各エンコーディング

(deftest encoding-encode-sjis ()
  (encoding-tests--encode *encoding-sjis* "あa表")
  => (#x82 #xa0 #x61 #x95 #x5c))

(deftest encoding-encode-euc-jp ()
  "半角カナは SS2 (0x8e) 付きの 2 バイトになる"
  (encoding-tests--encode *encoding-euc-jp* "あaｱ")
  => (#xa4 #xa2 #x61 #x8e #xb1))

(deftest encoding-encode-jis ()
  "ISO-2022-JP は ESC $ B で JIS X 0208 に、ESC ( B で ASCII に戻る"
  (encoding-tests--encode *encoding-jis* "あa")
  => (#x1b #x24 #x42 #x24 #x22 #x1b #x28 #x42 #x61))

(deftest encoding-encode-utf8n ()
  "utf8n は BOM を付けない"
  (encoding-tests--encode *encoding-utf8n* "あaｱ")
  => (#xe3 #x81 #x82 #x61 #xef #xbd #xb1))

(deftest encoding-encode-utf8-bom ()
  "utf8 は先頭に BOM (EF BB BF) を付ける"
  (encoding-tests--encode *encoding-utf8* "あa")
  => (#xef #xbb #xbf #xe3 #x81 #x82 #x61))

(deftest encoding-encode-utf16 ()
  (values (encoding-tests--encode *encoding-utf16le* "あa")
          (encoding-tests--encode *encoding-utf16be* "あa")
          (encoding-tests--encode *encoding-utf16le-bom* "あa")
          (encoding-tests--encode *encoding-utf16be-bom* "あa"))
  => (#x42 #x30 #x61 #x00)
  => (#x30 #x42 #x00 #x61)
  => (#xff #xfe #x42 #x30 #x61 #x00)
  => (#xfe #xff #x30 #x42 #x00 #x61))

(deftest encoding-encode-utf16-surrogate-pair ()
  "BMP 外の文字はサロゲートペアになる"
  (encoding-tests--encode *encoding-utf16le* (string (unicode-char #x1f600)))
  => (#x3d #xd8 #x00 #xde))

(deftest encoding-encode-nec-special-char ()
  "NEC 特殊文字 (丸数字) は SJIS では 87 40、UTF-8 では U+2460"
  (values (encoding-tests--encode *encoding-sjis* "①")
          (encoding-tests--encode *encoding-utf8n* "①"))
  => (#x87 #x40)
  => (#xe2 #x91 #xa0))

(deftest encoding-encode-latin1 ()
  (values (encoding-tests--encode *encoding-iso-8859-1* (string (unicode-char #xe9)))
          (encoding-tests--encode *encoding-windows-latin1* (string (unicode-char #x20ac))))
  => (#xe9)
  => (#x80))

(deftest encoding-encode-does-not-convert-eol ()
  "改行コードはそのまま (LF のまま) 変換される"
  (encoding-tests--encode *encoding-utf8n* (format nil "a~%b"))
  => (#x61 #x0a #x62))


;;; 各エンコーディング -> 内部コード

(deftest encoding-decode-sjis-5c ()
  "2 バイト目が 0x5c (バックスラッシュ) の SJIS 文字を正しく読める"
  (encoding-tests--decode *encoding-sjis* '(#x95 #x5c))
  => "表")

(deftest encoding-decode-euc-jp ()
  (encoding-tests--decode *encoding-euc-jp* '(#xa4 #xa2 #x8e #xb1))
  => "あｱ")

(deftest encoding-decode-jis ()
  (encoding-tests--decode *encoding-jis* '(#x1b #x24 #x42 #x24 #x22 #x1b #x28 #x42 #x61))
  => "あa")

(deftest encoding-decode-utf8-strips-bom ()
  "utf8 は先頭の BOM を取り除く"
  (encoding-tests--decode *encoding-utf8* '(#xef #xbb #xbf #x61))
  => "a")

(deftest encoding-decode-utf8-non-bmp ()
  "BMP 外の文字はサロゲートペアの 2 文字になる"
  (map 'list #'char-unicode
       (encoding-tests--decode *encoding-utf8n* '(#xf0 #x9f #x98 #x80)))
  => (#xd83d #xde00))

(deftest encoding-decode-utf8-euro ()
  (char-unicode (char (encoding-tests--decode *encoding-utf8n* '(#xe2 #x82 #xac)) 0))
  => #x20ac)

(deftest encoding-decode-utf16 ()
  (values (encoding-tests--decode *encoding-utf16le* '(#x42 #x30 #x61 #x00))
          (encoding-tests--decode *encoding-utf16be* '(#x30 #x42 #x00 #x61)))
  => "あa"
  => "あa")

(deftest encoding-decode-utf16-detects-byte-order-from-bom ()
  "utf16 は BOM からバイトオーダーを判断する"
  (values (encoding-tests--decode *encoding-utf16* '(#xfe #xff #x30 #x42))
          (encoding-tests--decode *encoding-utf16* '(#xff #xfe #x42 #x30)))
  => "あ"
  => "あ")

(deftest encoding-decode-latin1 ()
  (char-unicode (char (encoding-tests--decode *encoding-iso-8859-1* '(#xe9)) 0))
  => #xe9)


;;; 往復変換

(deftest encoding-round-trip ()
  "日本語を含む文字列は、どのエンコーディングでも往復で元に戻る"
  (let ((s "日本語のテキスト abc ｱｲｳ ①"))
    (mapcar #'(lambda (encoding)
                (string= s (convert-encoding-to-internal
                            encoding
                            (convert-encoding-from-internal encoding s))))
            (list *encoding-sjis* *encoding-euc-jp* *encoding-jis*
                  *encoding-utf8* *encoding-utf8n*
                  *encoding-utf16le* *encoding-utf16be*
                  *encoding-utf16le-bom* *encoding-utf16be-bom*)))
  => (t t t t t t t t t))


;;; エンコーディングの情報

(deftest encoding-info ()
  (values (char-encoding-name *encoding-sjis*)
          (char-encoding-name *encoding-utf8n*)
          (char-encoding-type *encoding-sjis*)
          (char-encoding-type *encoding-euc-jp*)
          (char-encoding-type *encoding-utf8n*)
          (char-encoding-type *encoding-utf16le*))
  => "sjis"
  => "utf8n"
  => :sjis
  => :iso2022
  => :utf8
  => :utf16)

(deftest encoding-char-encoding-p ()
  (values (char-encoding-p *encoding-sjis*)
          (char-encoding-p "sjis"))
  => t
  => nil)


;;; 全角・半角変換

(deftest encoding-map-to-half-width-string ()
  "キーワードで指定した種類だけを変換する"
  (values (map-to-half-width-string "ＡＢＣ１２３")
          (map-to-half-width-string "ＡＢＣ１２３" :ascii t)
          (map-to-half-width-string "アイウ" :katakana t))
  => "ＡＢＣ１２３"
  => "ABC123"
  => "ｱｲｳ")

(deftest encoding-map-to-full-width-string ()
  "半角カナの濁点は直前の文字と合成される"
  (values (map-to-full-width-string "ABC123" :ascii t)
          (map-to-full-width-string "ｱｲｳｶﾞ" :katakana t))
  => "ＡＢＣ１２３"
  => "アイウガ")
