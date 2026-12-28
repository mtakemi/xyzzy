;;; -*- Mode: Lisp; Package: user; Encoding: utf-8 -*-
;;;
;;; This file is part of xyzzy.
;;;
;;; ミニバッファの履歴の検索 (lisp/minibuf.l の minibuffer-search-history) のテスト

(defvar *minibuffer-history-tests-files*
  '("C:/src/main.c" "D:/doc/memo.txt" "/ssh:dev:/home/a/Memo-remote.txt" "C:/src/memory.c"))

(defun minibuffer-history-tests--files (input &optional default)
  "ファイル名の履歴を INPUT で検索した結果を、順に並べて返す。"
  (mapcar #'(lambda (n) (nth n *minibuffer-history-tests-files*))
	  (ed::minibuffer-history-matches input *minibuffer-history-tests-files*
					  '*minibuffer-file-name-history* default)))

(defmacro minibuffer-history-tests--read (keys)
  "今のフォルダが C:/src/ のバッファで、ファイル名の入力に KEYS を打って確定した結果を返す。"
  `(let ((*minibuffer-file-name-history* (copy-list *minibuffer-history-tests-files*))
	 (ed:*minibuffer-enable-add-to-menu* nil)
	 (result nil))
     (declare (special *minibuffer-file-name-history* ed:*minibuffer-enable-add-to-menu*))
     (with-temp-buffer
       (set-default-directory (si:system-root))
       (setf (symbol-function 'minibuffer-history-tests--command)
	     #'(lambda ()
		 (interactive)
		 (setq result (read-file-name "File: "))))
       (let ((map (make-sparse-keymap)))
	 (define-key map #\F20 'minibuffer-history-tests--command)
	 (use-keymap map))
       (command-execute (concat (string #\F20) ,@keys (string #\RET))))
     result))

;; 先頭が一致するものが先、途中が一致するものが後。どちらも新しい順
(deftest minibuffer-history-prefix-first ()
  (minibuffer-history-tests--files "c:/src/mem")
  => ("C:/src/memory.c"))

(deftest minibuffer-history-partial ()
  (minibuffer-history-tests--files "memo")
  => ("D:/doc/memo.txt" "/ssh:dev:/home/a/Memo-remote.txt" "C:/src/memory.c"))

(deftest minibuffer-history-prefix-then-partial ()
  (mapcar #'(lambda (n) (nth n '("xfoo" "foo1" "yfoo" "foo2")))
	  (ed::minibuffer-history-matches "foo" '("xfoo" "foo1" "yfoo" "foo2")
					  '*minibuffer-buffer-name-history*))
  => ("foo1" "foo2" "xfoo" "yfoo"))

(deftest minibuffer-history-remote ()
  (list (minibuffer-history-tests--files "ssh:")
	(minibuffer-history-tests--files "remote")
	(minibuffer-history-tests--files "dev:/home"))
  => (("/ssh:dev:/home/a/Memo-remote.txt")
      ("/ssh:dev:/home/a/Memo-remote.txt")
      ("/ssh:dev:/home/a/Memo-remote.txt")))

(deftest minibuffer-history-backslash ()
  (minibuffer-history-tests--files "c:\\src\\")
  => ("C:/src/main.c" "C:/src/memory.c"))

;; 最初に入っていたディレクトリに続けて入力したら、入力した部分でも探す
(deftest minibuffer-history-default-directory ()
  (minibuffer-history-tests--files "C:/src/memo" "C:/src/")
  => ("C:/src/memory.c" "D:/doc/memo.txt" "/ssh:dev:/home/a/Memo-remote.txt"))

(deftest minibuffer-history-default-directory-remote ()
  (minibuffer-history-tests--files "/ssh:dev:/etc/memo" "/ssh:dev:/etc/")
  => ("D:/doc/memo.txt" "/ssh:dev:/home/a/Memo-remote.txt" "C:/src/memory.c"))

;; ディレクトリを自分で入力したら、その文字列だけで探す
(deftest minibuffer-history-other-directory ()
  (minibuffer-history-tests--files "D:/tmp/memo" "C:/src/")
  => nil)

;; 大文字と小文字の区別は、今までどおり
(deftest minibuffer-history-case ()
  (list (ed::minibuffer-history-matches "foo" '("Foo" "xfoo" "xFoo")
					'*minibuffer-search-string-history*)
	(ed::minibuffer-history-matches "." '("a.b" "ab") '*minibuffer-search-string-history*)
	(ed::minibuffer-history-matches "" '("a" "b") '*minibuffer-search-string-history*))
  => ((1) (0) (0 1)))

(deftest minibuffer-history-next-number ()
  (let ((m '(3 5 1)))
    (list (mapcar #'(lambda (n) (ed::minibuffer-next-history-number 'ed::up n m)) '(-1 3 5 1))
	  (mapcar #'(lambda (n) (ed::minibuffer-next-history-number 'ed::down n m)) '(-1 3 5 1))
	  (ed::minibuffer-next-history-number 'ed::up -1 nil)
	  (ed::minibuffer-next-history-number 'ed::up 4 m)
	  (ed::minibuffer-next-history-number 'ed::down 0 m)))
  => ((3 5 1 nil) (nil -1 3 5) nil 5 -1))

;; 実際のミニバッファで、今のフォルダ名が入ったところに続けて入力する
(deftest minibuffer-history-read-partial ()
  (minibuffer-history-tests--read ("doc/me" (string #\Up)))
  => "D:/doc/memo.txt")

(deftest minibuffer-history-read-remote ()
  (minibuffer-history-tests--read ("remote" (string #\Up)))
  => "/ssh:dev:/home/a/Memo-remote.txt")

;; ↑ で行き過ぎても ↓ で戻れて、最後は入力した文字列に戻る
(deftest minibuffer-history-read-back ()
  (minibuffer-history-tests--read ("memo" (string #\Up) (string #\Up) (string #\Down)))
  => "D:/doc/memo.txt")

(deftest minibuffer-history-read-restore ()
  (equal (minibuffer-history-tests--read ("memo" (string #\Up) (string #\Down)))
	 (merge-pathnames "memo" (si:system-root)))
  => t)

;; 検索しないたどり方 (C-Up) は、入力した文字列に関係なく 1 つずつたどる
(deftest minibuffer-history-read-no-search ()
  (minibuffer-history-tests--read ("zzz" (string #\C-Up) (string #\C-Up)))
  => "D:/doc/memo.txt")

;;; 履歴のインクリメンタルサーチ (C-r と C-s)。最後の RET で確定するので、検索を終える RET も
;;; 入れる。期待値は、Emacs 30.1 に同じ履歴とキーを与えて確かめたもの。

(deftest minibuffer-isearch-backward ()
  (minibuffer-history-tests--read ((string #\C-r) "memo" (string #\RET)))
  => "D:/doc/memo.txt")

(deftest minibuffer-isearch-backward-repeat ()
  (minibuffer-history-tests--read ((string #\C-r) "mem" (string #\C-r) (string #\C-r)
				   (string #\RET)))
  => "C:/src/memory.c")

;; 端で一度止まり、もう一度押すと反対の端から探す
(deftest minibuffer-isearch-backward-wrap ()
  (list (minibuffer-history-tests--read ((string #\C-r) "mem" (string #\C-r) (string #\C-r)
					 (string #\C-r) (string #\RET)))
	(minibuffer-history-tests--read ((string #\C-r) "mem" (string #\C-r) (string #\C-r)
					 (string #\C-r) (string #\C-r) (string #\RET))))
  => ("C:/src/memory.c" "D:/doc/memo.txt"))

;; C-s で始めると、新しいほうには何もないので、もう一度押すと一番古いものから探す
(deftest minibuffer-isearch-forward ()
  (list (equal (minibuffer-history-tests--read ((string #\C-s) "memo-" (string #\RET) "x"))
	       (merge-pathnames "x" (si:system-root)))
	(minibuffer-history-tests--read ((string #\C-s) "mem" (string #\C-s) (string #\RET)))
	(minibuffer-history-tests--read ((string #\C-s) "mem" (string #\C-s) (string #\C-s)
					 (string #\RET))))
  => (t "C:/src/memory.c" "/ssh:dev:/home/a/Memo-remote.txt"))

;; 向きを変える
(deftest minibuffer-isearch-change-direction ()
  (minibuffer-history-tests--read ((string #\C-r) "mem" (string #\C-r) (string #\C-r)
				   (string #\C-s) (string #\RET)))
  => "/ssh:dev:/home/a/Memo-remote.txt")

;; 今の入力に含まれていれば、まずそこで止まる
(deftest minibuffer-isearch-current-input ()
  (list (equal (minibuffer-history-tests--read ("memo-new" (string #\C-r) "memo" (string #\RET)))
	       (merge-pathnames "memo-new" (si:system-root)))
	(minibuffer-history-tests--read ("memo-new" (string #\C-r) "memo" (string #\C-r)
					 (string #\RET))))
  => (t "D:/doc/memo.txt"))

(deftest minibuffer-isearch-remote ()
  (list (minibuffer-history-tests--read ((string #\C-r) "ssh:" (string #\RET)))
	(minibuffer-history-tests--read ((string #\C-r) "remote" (string #\RET))))
  => ("/ssh:dev:/home/a/Memo-remote.txt" "/ssh:dev:/home/a/Memo-remote.txt"))

;; 大文字を含めば区別する。ファイル名では \ と / を区別しない
(deftest minibuffer-isearch-case-and-slash ()
  (list (minibuffer-history-tests--read ((string #\C-r) "Mem" (string #\RET)))
	(minibuffer-history-tests--read ((string #\C-r) "src\\mem" (string #\RET))))
  => ("/ssh:dev:/home/a/Memo-remote.txt" "C:/src/memory.c"))

;; BS で 1 つ前の状態に戻る
(deftest minibuffer-isearch-backspace ()
  (list (minibuffer-history-tests--read ((string #\C-r) "memor" (string #\C-h) (string #\RET)))
	(minibuffer-history-tests--read ((string #\C-r) "mem" (string #\C-r) (string #\C-h)
					 (string #\RET))))
  => ("D:/doc/memo.txt" "D:/doc/memo.txt"))

;; 見つからないときの C-g は、見つかっていたところまで戻る
(deftest minibuffer-isearch-failing-quit ()
  (minibuffer-history-tests--read ((string #\C-r) "memzz" (string #\C-g) "ory" (string #\RET)))
  => "C:/src/memory.c")

(deftest minibuffer-isearch-failing ()
  (list (minibuffer-history-tests--read ((string #\C-r) "memox" (string #\RET)))
	(equal (minibuffer-history-tests--read ("new.txt" (string #\C-r) "zz" (string #\RET)))
	       (merge-pathnames "new.txt" (si:system-root))))
  => ("D:/doc/memo.txt" t))

;; 文字を打たずに続けて押すと、前に探した文字列で探す
(deftest minibuffer-isearch-last-string ()
  (progn
    (minibuffer-history-tests--read ((string #\C-r) "main" (string #\RET)))
    (minibuffer-history-tests--read ((string #\C-r) (string #\C-r) (string #\RET))))
  => "C:/src/main.c")

;; ほかのキーを押すと、検索を終えてからそのキーを実行する
(deftest minibuffer-isearch-other-key ()
  (minibuffer-history-tests--read ((string #\C-r) "main" (string #\C-b) (string #\C-d) "h"))
  => "C:/src/main.h")

;; 検索を終えたところから、履歴をたどれる
(deftest minibuffer-isearch-then-history ()
  (minibuffer-history-tests--read ((string #\C-r) "main" (string #\RET) (string #\C-Up)))
  => "D:/doc/memo.txt")
