;;; -*- Mode: Lisp; Package: EDITOR; Encoding: utf-8 -*-
;;;
;;; This file is part of xyzzy.
;;;
;;; ni/setup.l --- .xyzzy の (require "ni/setup") で、同梱の NetInstaller を読み込む
;;;
;;; 本体は lisp/netinst/ にある。以前の NetInstaller が site-lisp/ni/ に残っていると、
;;; 同じ名前のファイルがどちらから読み込まれるか決まらず、新旧が混ざるので、ここには
;;; このファイルだけを置く。

(require "netinst/setup")

(provide "ni/setup")
