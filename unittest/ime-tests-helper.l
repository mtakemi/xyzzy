;;; -*- Mode: Lisp; Package: user; Encoding: utf-8 -*-
;;; ime-tests-helper.l
;;;
;;; ime-tests.l が起動する xyzzy で読み込む関数。
;;;
;;; 変換中の文字列は、フォーカスがないと IME の API (ImmSetCompositionString) では設定でき
;;; ない。IME が文字列を置く領域 (immdev.h の INPUTCONTEXT と COMPOSITIONSTRING) に直接書い
;;; て、IME が送るのと同じメッセージを自分に送る。IME がない環境でも動く。

(require "foreign")

(c:define-dll-entry c:void* ime-tests--get-context (c:void*) "imm32" "ImmGetContext")
(c:define-dll-entry c:int ime-tests--release-context (c:void* c:void*) "imm32" "ImmReleaseContext")
(c:define-dll-entry c:void* ime-tests--lock-imc (c:void*) "imm32" "ImmLockIMC")
(c:define-dll-entry c:int ime-tests--unlock-imc (c:void*) "imm32" "ImmUnlockIMC")
(c:define-dll-entry c:void* ime-tests--create-imcc (c:int) "imm32" "ImmCreateIMCC")
(c:define-dll-entry c:void* ime-tests--destroy-imcc (c:void*) "imm32" "ImmDestroyIMCC")
(c:define-dll-entry c:void* ime-tests--lock-imcc (c:void*) "imm32" "ImmLockIMCC")
(c:define-dll-entry c:int ime-tests--unlock-imcc (c:void*) "imm32" "ImmUnlockIMCC")
(c:define-dll-entry c:int ime-tests--get-font (c:void* c:void*) "imm32" "ImmGetCompositionFontA")
(c:define-dll-entry c:int ime-tests--get-string (c:void* c:int c:void* c:int)
  "imm32" "ImmGetCompositionStringW")
(c:define-dll-entry c:void* ime-tests--send (c:void* c:int c:void* c:void*) "user32" "SendMessageA")
(c:define-dll-entry c:void* ime-tests--move (c:void* c:void* c:size_t) "kernel32" "RtlMoveMemory")

(defconstant *ime-tests-pointer-size* #+win64 8 #-win64 4)
(defconstant *ime-tests-comp-str-offset* #+win64 288 #-win64 280) ; INPUTCONTEXT の hCompStr

(defun ime-tests--composition (himc units)
  "変換中の文字列を UTF-16 の UNITS にしてメッセージを送り、IME に渡ったフォントの名前と高さを返す。"
  (let* ((n (length units))
	 (size (+ 100 (* 2 (1+ n))))
	 (comp (si:make-chunk nil size))
	 (imcc (ime-tests--create-imcc size))
	 (new (si:make-chunk nil *ime-tests-pointer-size*))
	 (old (si:make-chunk nil *ime-tests-pointer-size*))
	 (font (si:make-chunk nil 60))
	 (slot (+ (ime-tests--lock-imc himc) *ime-tests-comp-str-offset*)))
    (si:clear-chunk comp)
    (si:pack-uint32 comp 0 size)
    (si:pack-uint32 comp 44 n)		; dwCompStrLen (文字数)
    (si:pack-uint32 comp 48 100)	; dwCompStrOffset
    (let ((i 100))
      (dolist (u units)
	(si:pack-uint16 comp i u)
	(incf i 2)))
    (ime-tests--move (ime-tests--lock-imcc imcc) comp size)
    (ime-tests--unlock-imcc imcc)
    #+win64 (si:pack-uint64 new 0 imcc)
    #-win64 (si:pack-uint32 new 0 imcc)
    (ime-tests--move old slot *ime-tests-pointer-size*)
    (unwind-protect
	(progn
	  (ime-tests--move slot new *ime-tests-pointer-size*)
	  (unless (= (ime-tests--get-string himc 8 0 0) (* 2 n))
	    (error "変換中の文字列を設定できません"))
	  (ime-tests--send (get-window-handle) #x10f 0 8) ; WM_IME_COMPOSITION, GCS_COMPSTR
	  (ime-tests--get-font himc font)
	  (list (si:unpack-string font 28) (si:unpack-int32 font 0)))
      (ime-tests--move slot old *ime-tests-pointer-size*)
      (ime-tests--unlock-imc himc)
      (ime-tests--destroy-imcc imcc))))

(defun ime-tests--fonts (strings)
  "変換中の文字列を STRINGS の順に変えたときに、IME に渡るフォントの名前と、高さがすべて同じかどうかを返す。"
  (let* ((hwnd (get-window-handle))
	 (himc (ime-tests--get-context hwnd)))
    (when (zerop himc)
      (error "入力コンテキストがありません"))
    (ime-tests--send hwnd #x51 0 #x411)	; WM_INPUTLANGCHANGE (日本語の入力言語)
    (ime-tests--send hwnd #x10d 0 0)	; WM_IME_STARTCOMPOSITION
    (let ((r (mapcar #'(lambda (s) (ime-tests--composition himc s)) strings)))
      (ime-tests--send hwnd #x10e 0 0)	; WM_IME_ENDCOMPOSITION
      (ime-tests--release-context hwnd himc)
      (list (mapcar #'car r)
	    (every #'(lambda (x) (= (cadr x) (cadar r))) r)))))
