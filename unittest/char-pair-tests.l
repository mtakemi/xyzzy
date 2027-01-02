;;; -*- Mode: Lisp; Package: user; Encoding: utf-8 -*-
;;;
;;; This file is part of xyzzy.
;;;
;;; 絵文字など、内部では 2 文字分になる文字を、カーソルの移動や削除で分けないことのテスト。
;;; Lisp の関数の位置の数え方は 0.2.2.235 と同じなので、😀 は 2 と数える。

(defmacro char-pair-tests--keys ((text start) &body keys)
  "TEXT の START にカーソルを置いて KEYS を実行し、位置とバッファの内容を返す。"
  `(save-window-excursion
     (let ((buffer (create-new-buffer "*char-pair*")))
       (unwind-protect
	   (progn
	     (set-buffer buffer)
	     (insert ,text)
	     (goto-char ,start)
	     (dolist (c (list ,@keys))
	       (define-key (local-keymap) #\F20 c)
	       (command-execute (string #\F20)))
	     (list (point) (buffer-substring (point-min) (point-max))))
	 (delete-buffer buffer)))))

(deftest split-character-p-1 ()
  (with-temp-buffer
    (insert "a😀b")
    (mapcar #'(lambda (p) (si:split-character-p p)) '(0 1 2 3 4)))
  => (nil nil t nil nil))

;; タイ文字は内部の文字がないので、2 文字分になる
(deftest split-character-p-undef ()
  (with-temp-buffer
    (insert (convert-encoding-to-internal
	     *encoding-utf8n* (map 'string #'code-char '(#xe0 #xb8 #x81))))
    (list (buffer-size) (si:split-character-p 1)))
  => (2 t))

;; 位置の数え方は変えない
(deftest char-pair-forward-char-unit ()
  (with-temp-buffer
    (insert "a😀b")
    (goto-char 0)
    (forward-char 2)
    (point))
  => 2)

(deftest char-pair-forward ()
  (char-pair-tests--keys ("a😀b" 1) 'forward-char)
  => (3 "a😀b"))

(deftest char-pair-backward ()
  (char-pair-tests--keys ("a😀b" 3) 'backward-char)
  => (1 "a😀b"))

(deftest char-pair-next-line ()
  (char-pair-tests--keys ("abcd\nx😀b\n" 2) 'next-line)
  => (8 "abcd\nx😀b\n"))

(deftest char-pair-delete-char ()
  (char-pair-tests--keys ("a😀b" 1) 'delete-char-or-selection)
  => (1 "ab"))

(deftest char-pair-delete-backward ()
  (char-pair-tests--keys ("a😀b" 3) 'delete-backward-char-or-selection)
  => (1 "ab"))

(deftest char-pair-delete-untabify ()
  (char-pair-tests--keys ("a😀b" 3) 'backward-delete-char-untabify-or-selection)
  => (1 "ab"))

(deftest char-pair-delete-normal ()
  (char-pair-tests--keys ("あb" 1) 'delete-backward-char)
  => (0 "b"))

(deftest char-pair-transpose ()
  (char-pair-tests--keys ("a😀b" 3) 'transpose-chars)
  => (4 "ab😀"))

(deftest char-pair-selection ()
  (char-pair-tests--keys ("a😀b" 1) 'selection-forward-char 'delete-selection)
  => (1 "ab"))

(deftest char-pair-kill-word ()
  (char-pair-tests--keys ("a 😀😀 b" 2) 'kill-word)
  => (2 "a  b"))

(deftest char-pair-overwrite ()
  (with-temp-buffer
    (insert "a😀b")
    (goto-char 1)
    (overwrite-char #\x)
    (list (point) (buffer-substring 0 (buffer-size))))
  => (2 "ax b"))

;; 折り返しでも分けない
(deftest char-pair-fold ()
  (with-temp-buffer
    (insert "abcdefghi😀xyz\n")
    (set-buffer-fold-width 10)
    (goto-char 0)
    (forward-virtual-line 1)
    (point))
  => 9)

(deftest char-pair-fold-long ()
  (with-temp-buffer
    (insert "a")
    (dotimes (i 5000) (insert "😀"))
    (set-buffer-fold-width 10)
    (goto-char 0)
    (let ((bad 0) (n 0))
      (while (forward-virtual-line 1)
	(incf n)
	(when (si:split-character-p) (incf bad)))
      (list n bad)))
  => (1000 0))

;;; ☠️ などは、☠ と見えない文字 (異体字セレクタ、U+FE0F) を続けたもの。前の文字と
;;; 合わせて 1 文字として扱う。U+FE0F は内部では 2 文字分なので、☠️ は 3 文字分、⚠️ は
;;; 4 文字分になる。下の文字列の ☠ などの後ろには、すべて U+FE0F が入っている。

(deftest variation-selector-split-character-p ()
  (with-temp-buffer
    (insert "a☠️b⚠️")
    (list (buffer-size)
	  (mapcar #'(lambda (p) (si:split-character-p p)) '(0 1 2 3 4 5 6 7 8 9))))
  => (9 (nil nil t t nil nil t t t nil)))

;; 行頭、空白の後ろ、異体字セレクタの後ろでは、前の文字とまとめない
(deftest variation-selector-alone ()
  (let ((vs (subseq "☠️" 1)))
    (with-temp-buffer
      (insert vs "\n" vs " " vs "☠" vs vs)
      (let (r)
	(dotimes (i (buffer-size))
	  (when (si:split-character-p i) (push i r)))
	(list (buffer-size) (nreverse r)))))
  => (13 (1 4 7 9 10 12)))

(deftest variation-selector-forward ()
  (char-pair-tests--keys ("a☠️b" 1) 'forward-char)
  => (4 "a☠️b"))

(deftest variation-selector-forward-pair ()
  (char-pair-tests--keys ("a⚠️b" 1) 'forward-char)
  => (5 "a⚠️b"))

(deftest variation-selector-backward ()
  (char-pair-tests--keys ("a☠️b" 4) 'backward-char)
  => (1 "a☠️b"))

(deftest variation-selector-backward-pair ()
  (char-pair-tests--keys ("a⚠️b" 5) 'backward-char)
  => (1 "a⚠️b"))

(deftest variation-selector-next-line ()
  (char-pair-tests--keys ("abcdef\nx☠️b\n" 3) 'next-line)
  => (11 "abcdef\nx☠️b\n"))

(deftest variation-selector-delete-char ()
  (char-pair-tests--keys ("a☠️b" 1) 'delete-char-or-selection)
  => (1 "ab"))

(deftest variation-selector-delete-backward ()
  (list (char-pair-tests--keys ("a☠️b" 4) 'delete-backward-char-or-selection)
	(char-pair-tests--keys ("a⚠️b" 5) 'delete-backward-char-or-selection)
	(char-pair-tests--keys ("a☠️☠️" 7) 'delete-backward-char-or-selection)
	(char-pair-tests--keys ("a☠️b" 4) 'backward-delete-char-untabify-or-selection))
  => ((1 "ab") (1 "ab") (4 "a☠️") (1 "ab")))

(deftest variation-selector-transpose ()
  (char-pair-tests--keys ("a☠️b" 4) 'transpose-chars)
  => (5 "ab☠️"))

(deftest variation-selector-selection ()
  (char-pair-tests--keys ("a☠️b" 1) 'selection-forward-char 'delete-selection)
  => (1 "ab"))

;; 上書きでは、後ろの文字の位置が変わらないように空白で埋める
(deftest variation-selector-overwrite ()
  (flet ((test (c)
	   (with-temp-buffer
	     (insert "a☠️b")
	     (goto-char 1)
	     (overwrite-char c)
	     (list (point) (buffer-substring 0 (buffer-size))))))
    (list (test #\x) (test #\あ)))
  => ((2 "ax   b") (2 "aあ  b")))

(deftest variation-selector-fold ()
  (with-temp-buffer
    (insert "abcdefg☠️xyz\n")
    (set-buffer-fold-width 10)
    (goto-char 0)
    (forward-virtual-line 1)
    (point))
  => 7)

;; ブロックの境目をまたぐ長さでも分けない
(deftest variation-selector-fold-long ()
  (with-temp-buffer
    (insert "a")
    (dotimes (i 5000) (insert "☠️"))
    (set-buffer-fold-width 10)
    (goto-char 0)
    (let ((bad 0) (n 0))
      (while (forward-virtual-line 1)
	(incf n)
	(when (si:split-character-p) (incf bad)))
      (list n bad)))
  => (2499 0))
