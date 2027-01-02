;;; -*- Mode: Lisp; Package: user; Encoding: utf-8 -*-
;;; ime-tests.l
;;;
;;; 変換中の文字列を表示するフォントのテスト (src/toplev.cc の set_ime_font)。
;;;
;;; フォントは設定ファイルから読ませないと文字セットまで決められないので、別の xyzzy を
;;; 起動して確かめる。

(require "foreign")

(c:define-dll-entry c:int ime-tests--get-acp () "kernel32" "GetACP")

(defun ime-tests--run (face charset strings)
  "日本語のフォントを FACE にした xyzzy で、変換中の文字列 (UTF-16 の数のリスト) を STRINGS の順に
変えたときに、IME に渡るフォントの名前と、高さがすべて同じかどうかを返す。"
  (let ((dir (append-trail-slash (make-temp-file-name "ime" nil nil t))))
    (unwind-protect
	(progn
	  (with-open-file (s (concat dir "xyzzy.ini") :direction :output)
	    (format s "[Font]~%Ascii=18,\"~A\",~D~%Japanese=18,\"~A\",~D~%"
		    face charset face charset))
	  (eval-in-another-xyzzy
	   `(progn
	      (load ,(merge-pathnames "unittest/ime-tests-helper.l" (si:system-root)))
	      (ime-tests--fonts ',strings))
	   :options (format nil "-config \"~A\" -q" (remove-trail-slash dir))))
      (dolist (f (directory dir :absolute t :recursive t :file-only t))
	(delete-file f :if-access-denied :force))
      (delete-directory dir))))

(deftest ime-font-bitmap-font ()
  "ビットマップフォントでは、フォントにない文字が入っている間だけ、文字を補えるフォントを IME に渡す"
  ;; 日本語の Windows でないと、FixedSys に日本語の文字がない
  (let ((japanese (= (ime-tests--get-acp) 932)))
    (ime-tests--run "FixedSys" (if japanese 128 0)
		    `((#x61 #xd83d #xdca6)		; a💦
		      ,(if japanese '(#x3042 #x6c57) '(#x61)) ; あ汗 (元に戻る)
		      (#x2614)				; ☔ (サロゲートペアでない文字)
		      ()				; 空
		      (#xd83d #xdca6)			; 💦
		      (#x61))))				; a
  => (("MS Gothic" "FixedSys" "MS Gothic" "FixedSys" "MS Gothic" "FixedSys") t))

(deftest ime-font-truetype-font ()
  "ビットマップフォントでなければ、絵文字が入っていても設定されたフォントから切り替えない"
  ;; 起動した xyzzy にはフォーカスがなく、切り替えない限りフォントを渡さない
  (let ((r (ime-tests--run "ＭＳ 明朝" 128 '((#x3042) (#x3042 #xd83d #xdca6) (#x3042)))))
    (list (length (car r)) (length (remove-duplicates (car r) :test #'equal)) (cadr r)))
  => (3 1 t))
