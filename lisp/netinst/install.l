;;; -*- Mode: Lisp; Package: EDITOR; Encoding: utf-8 -*-
;;;
;;; This file is part of xyzzy.
;;;
;;; NetInstaller for xyzzy (https://github.com/torihat/ni) をもとにしている。
;;; 著作権とライセンスは LEGAL.md を参照。
;;;
; netinst/install.l
;
; by HATTORI Masashi
;
; インストールは、取得、ハッシュの照合、保存先の確認、作業フォルダへの展開を
; すべて済ませてから、ファイルを置き換える。置き換えの途中で失敗したら元に戻す。

(eval-when (:compile-toplevel :load-toplevel :execute)
  (require "netinst/defs")
  (require "netinst/macro"))
(require "netinst/lib")
(require "netinst/log")
(require "netinst/http")
(require "netinst/archive")
(require "netinst/apps")

(provide "netinst/install")

(in-package "netinst")

(defun install-path (file)
  (merge-pathnames file *install-directory*))

;;; 保存先の確認

(defun safe-path-p (path)
  "PATH (区切りは /) が、下のフォルダのファイルを指す相対パスなら t を返す。
書庫や一覧に書かれた名前で、意図した場所の外に書かないために使う。"
  (and (stringp path)
       ;; 空の名前と、/ で始まるか終わるもの (絶対パスとフォルダ)
       (string/= path "")
       (not (string-match "^/\\|//\\|/$" path))
       ;; : はドライブ名と代替データストリーム
       (not (find #\\ path))
       (not (string-match "[\x1-\x1f:*?\"<>|]" path))
       (every #'(lambda (name)
		  ;; Windows は末尾のピリオドと空白を除くので、. .. ... も含む
		  (and (not (string-match "[. ]$" name))
		       (not (string-matchp "^\\(con\\|prn\\|aux\\|nul\\|com[0-9]\\|lpt[0-9]\\)\\(\\.\\|$\\)" name))))
	      (split-string path "/" t))))

(defun check-install-path (path)
  "インストール先 PATH を確かめて返す。正しくなければエラーにする。"
  (let ((path (map-backslash-to-slash path)))
    (unless (safe-path-p path)
      (ni-error "インストール先が正しくないので、中止しました: ~A" path))
    (when (string-matchp "^\\.netinst/" path)
      (ni-error "NetInstaller のデータは置き換えられません: ~A" path))
    (when (string-matchp "^site-lisp/ni/" path)
      (ni-error "NetInstaller は xyzzy に同梱しているので、インストールできません: ~A" path))
    path))

(defun system-file-p (path)
  "xyzzy 本体のファイル (上書きすると起動しなくなることがある) なら t を返す。"
  (and (or (string-matchp "^lisp/" path)
	   (string-matchp "^xyzzy[^/]*$" path))
       (file-exist-p (install-path path))))

(defun safe-file-name (name)
  "NAME を、*src-directory* などに置くファイルの名前にする。使えない文字は %XX にする。"
  (let ((name (if (and (safe-path-p name)
		       (not (find #\/ name)))
		  name
		(si:www-url-encode name nil "-_A-Za-z0-9"))))
    ;; 空の名前と、nul などの Windows の予約名
    (if (safe-path-p name) name (concat "_" name))))

(defun app-src-file (app)
  (merge-pathnames (safe-file-name (or (app-file app) (app-name app)))
		   *src-directory*))

;;; インストール済みのパッケージの記録

(defun load-install-data ()
  (unless *install-data*
    (when (file-exist-p *install-data-file*)
      (setq *install-data*
	    (delete nil (mapcar #'normalize-app
				(data-read-from-file *install-data-file*)))))))

(defun save-install-data ()
  (data-write-to-file *install-data-file* *install-data*))

(defun app-file-installed (app)
  (merge-pathnames (concat (safe-file-name (app-name app)) ".files")
		   *src-directory*))

(defun read-installed-files (app)
  (let ((file (app-file-installed app)))
    (when (file-exist-p file)
      (remove-if-not #'stringp (data-read-from-file file)))))

(defun write-installed-files (app files)
  (data-write-to-file (app-file-installed app) files))

(defun installed-paths (app)
  "APP のファイルのうち、フォルダと、正しくないものを除いたリストを返す。"
  (let (result)
    (dolist (file (read-installed-files app) (nreverse result))
      (let ((path (map-backslash-to-slash file)))
	(when (and (safe-path-p path)
		   (not (file-directory-p (install-path path))))
	  (push path result))))))

(defun other-installed-paths (app)
  "APP 以外のインストール済みのパッケージのファイルのリストを返す。"
  (let (result)
    (dolist (x *install-data* result)
      ;; 名前が同じなら、同じ記録を使っている
      (unless (equal (app-name x) (app-name app))
	(setq result (nconc (installed-paths x) result))))))

(defun path-member (path list)
  (member path list :test #'string-equal))

(defun modify-installed-site-name (old new)
  (let ((old-name (site-name old))
	(new-name (site-name new))
	(updated nil))
    (dolist (app *install-data*)
      (when (equal old-name (app-site app))
	(setf (app-site app) new-name)
	(setq updated t)))
    (when updated
      (save-install-data))))

(defun add-installed-files (files)
  "load-after-install で読み込まれたファイルが、作ったファイルを記録するために呼ぶ。"
  (app-add-installed-files *app-current* files))

(defun app-add-installed-files (app files)
  (let ((olds (read-installed-files app)))
    (dolist (file files)
      (unless (member file olds :test #'equalp)
	(setq olds (append olds (list file)))))
    (write-installed-files app olds)))

(defun delete-installed-file (app)
  (delete-file (app-file-installed app) :if-does-not-exist :skip))

(defun install-register (app files)
  (log-output "register ~A ~A" (app-name app) (app-version app))
  (write-installed-files app files)
  (setq *install-data* (cons app (remove-if #'(lambda (x) (app-equal-p x app))
					    *install-data*)))
  (save-install-data))

(defun install-unregister (app)
  (log-output "unregister ~A ~A" (app-name app) (app-version app))
  (delete-installed-file app)
  (setq *install-data* (remove-if #'(lambda (x) (app-equal-p x app))
				  *install-data*))
  (save-install-data))

;;; パッケージの Lisp の読み込み

(defun load-app-file (file)
  (when (and (stringp file)
	     (string/= file ""))
    (let ((path (map-backslash-to-slash file)))
      (if (safe-path-p path)
	  (when (file-exist-p (install-path path))
	    (handler-case
		(load (install-path path))
	      (error (c)
		(ni-msgbox "~A を読み込めませんでした。~%~%~A"
			   path (si:*condition-string c)))
	      (quit (c)
		(ni-msgbox "~A の読み込みを中断しました。" path))))
	(ni-msgbox "読み込むファイルの指定が正しくありません: ~A" path)))))

(defun load-after-install (app)
  (load-app-file (app-load-after-install app)))

(defun load-before-uninstall (app)
  (load-app-file (app-load-before-uninstall app)))

;;; 書庫のファイルとインストール先の対応
;;;
;;; ふつうの書庫は、(si:system-root) に展開する形になっている。GitHub などの
;;; リポジトリの zip は、先頭に repo-ref/ というフォルダがあり、README なども含む
;;; ので、インストールするファイルを選ぶ。
;;;
;;;   ("github" . "owner/repo")   src と file を補い、先頭のフォルダを外す
;;;   ("ref" . "v1.0.0")          タグ、ブランチ、コミット。省略すれば既定のブランチ
;;;   ("archive-root" . "dir/")   外す先頭のフォルダ
;;;   ("install-files" ("foo.l" . "site-lisp/") ("foo/" . "site-lisp/foo/"))
;;;                               インストールするファイルとインストール先
;;;
;;; github か archive-root があり install-files がなければ、次のファイルをインストール
;;; する。
;;;   site-lisp/ があるとき: site-lisp/ etc/ reference/ の下
;;;   ないとき: etc/ reference/ の下と、一番上の *.l (テスト用を除く) と、それと同じ
;;;             名前のフォルダの下を、site-lisp/ へ

(defun app-archive-mapped-p (app)
  (or (app-github app)
      (app-archive-root app)
      (app-install-files app)))

(defun archive-common-root (names)
  "NAMES がすべて同じフォルダの下にあれば、そのフォルダの名前 (末尾は /) を返す。"
  (let (root)
    (dolist (name names root)
      (unless (string-match "^[^/]+/" name)
	(return nil))
      (let ((top (subseq name 0 (match-end 0))))
	(cond ((null root)
	       (setq root top))
	      ((string/= root top)
	       (return nil)))))))

(defun install-strip-root (names root)
  "((書庫での名前 . ROOT を外した名前) ...) を返す。ROOT の下にないものは除く。"
  (let ((size (length root))
	result)
    (dolist (name names (nreverse result))
      (when (and (> (length name) size)
		 (or (null root)
		     (string= root (subseq name 0 size))))
	(push (cons name (subseq name size)) result)))))

(defun add-last-slash (path)
  (if (or (string= path "") (string-match "/$" path))
      path
    (concat path "/")))

(defun install-map-explicit (name spec)
  (dolist (s spec nil)
    (let ((from (car s))
	  (to (cdr s)))
      (cond ((string-match "/$" from)
	     (when (and (> (length name) (length from))
			(string= from (subseq name 0 (length from))))
	       (return (concat (add-last-slash to) (subseq name (length from))))))
	    ((string= name from)
	     (return (if (or (string= to "") (string-match "/$" to))
			 (concat to (file-namestring name))
		       to)))))))

(defun install-map-names (names &optional spec)
  "NAMES から ((名前 . インストール先) ...) を返す。インストールしないものは除く。"
  (let ((site-lisp-p (find-if #'(lambda (x) (string-match "^site-lisp/" x)) names))
	(bases nil)
	(result nil))
    (dolist (name names)
      (when (string-match "^\\([^/]+\\)\\.lc?$" name)
	(push (match-string 1) bases)))
    (dolist (name names (nreverse result))
      (let ((dest (cond (spec
			 (install-map-explicit name spec))
			((string-match "^\\(etc\\|reference\\)/" name)
			 name)
			(site-lisp-p
			 (and (string-match "^site-lisp/" name)
			      name))
			((string-match "^[^/]+\\.lc?$" name)
			 (unless (string-matchp "\\(^\\|[-_]\\)tests?\\.lc?$" name)
			   (concat "site-lisp/" name)))
			((and (string-match "^\\([^/]+\\)/" name)
			      (member (match-string 1) bases :test #'string=))
			 (concat "site-lisp/" name)))))
	(when dest
	  (push (cons name dest) result))))))

(defun install-map (app)
  "APP の書庫から ((書庫での名前 . インストール先) ...) を返す。インストール先に
正しくないものや重複があれば、エラーにする。"
  (let* ((names (archive-names (app-src-file app)))
	 (map (if (app-archive-mapped-p app)
		  (let* ((root (cond ((app-archive-root app)
				      (add-last-slash (app-archive-root app)))
				     ((app-github app)
				      (archive-common-root names))))
			 (pairs (install-strip-root names root)))
		    (mapcar #'(lambda (x)
				(cons (car (rassoc (car x) pairs :test #'string=))
				      (cdr x)))
			    (install-map-names (mapcar #'cdr pairs)
					       (app-install-files app))))
		(mapcar #'(lambda (name) (cons name name)) names)))
	 (seen (make-hash-table :test #'equalp)))
    (unless map
      (ni-error "インストールするファイルがありません: ~A" (app-src-file app)))
    (mapcar #'(lambda (x)
		;; 展開するときの名前にもなるので、書庫での名前も確かめる
		(unless (safe-path-p (car x))
		  (ni-error "書庫に正しくないファイル名があるので、中止しました: ~A" (car x)))
		(let ((path (check-install-path (cdr x))))
		  (when (gethash path seen)
		    (ni-error "インストール先が重複しています: ~A" path))
		  (setf (gethash path seen) t)
		  (cons (car x) path)))
	    map)))

;;; ファイルの置き換え

(defun stage-directory ()
  (merge-pathnames "stage" *tmp-directory*))

(defun backup-directory ()
  (merge-pathnames "backup" *tmp-directory*))

(defun copy-file-to (from to)
  (ensure-directory (directory-namestring to))
  (copy-file from to :if-exists :overwrite))

(defun parent-directory (path)
  "相対パス PATH の親のフォルダを、末尾の / を除いて返す。なければ nil。
directory-namestring は絶対パスにするので使わない。"
  (let ((pos (position #\/ path :from-end t)))
    (and pos (subseq path 0 pos))))

(defun prune-directories (paths)
  "PATHS のファイルを消して空になったフォルダを削除する。"
  (dolist (path paths)
    (let ((dir (parent-directory path)))
      (while (and dir
		  (not (member dir
			       '("lisp" "etc" "reference" "site-lisp" "site-lisp/ni-autoload")
			       :test #'string-equal)))
	;; 空でなければエラーになる
	(unless (ignore-errors (delete-directory (install-path dir)))
	  (return))
	(setq dir (parent-directory dir))))))

(defun install-replace-files (map stage olds)
  "OLDS のファイルを消し、STAGE に展開した MAP のファイルを置く。途中で失敗したら
元に戻す。"
  (let ((backup (backup-directory))
	(news (mapcar #'cdr map))
	(removes nil)
	(changed nil)
	(done nil))
    (dolist (path olds)
      (unless (path-member path news)
	(push path removes)))
    ;; 新しい .l の横に古い .lc が残ると、古いほうが読み込まれることがある
    (dolist (path news)
      (when (string-matchp "\\.l$" path)
	(let ((lc (concat path "c")))
	  (unless (or (path-member lc news)
		      (path-member lc removes))
	    (push lc removes)))))
    (setq removes (remove-if-not #'(lambda (path) (file-exist-p (install-path path)))
				 removes))
    (delete-tree backup)
    (ensure-directory backup)
    (unwind-protect
	(progn
	  (dolist (path (append removes news))
	    (when (file-exist-p (install-path path))
	      (copy-file-to (install-path path) (merge-pathnames path backup))))
	  (dolist (path removes)
	    (push path changed)
	    (log-output "delete ~A" path)
	    (delete-file (install-path path)))
	  (dolist (x map)
	    (push (cdr x) changed)
	    (log-output "install ~A" (cdr x))
	    (copy-file-to (merge-pathnames (car x) stage) (install-path (cdr x))))
	  (setq done t))
      (unless done
	(install-rollback changed backup))
      (delete-tree backup))
    (prune-directories removes)))

(defun install-rollback (changed backup)
  (log-output "restoring files")
  (let (failed)
    (dolist (path changed)
      (let ((saved (merge-pathnames path backup)))
	(handler-case
	    (if (file-exist-p saved)
		(copy-file-to saved (install-path path))
	      (delete-file (install-path path) :if-does-not-exist :skip))
	  (error (c)
	    (push path failed)))))
    (prune-directories changed)
    (when failed
      (ni-msgbox "次のファイルを元に戻せませんでした。~%~%~{ ~A~%~}" failed))))

(defun install-recover ()
  "置き換えの途中で xyzzy が終了していたら、元に戻すか確認する。"
  (let ((backup (backup-directory)))
    (when (file-directory-p backup)
      (let ((files (directory backup :recursive t :file-only t)))
	(when (and files
		   (yes-or-no-p "前回のインストールが途中で終わっています。~%次のファイルを元に戻しますか？~%~%~{ ~A~%~}" files))
	  (dolist (file files)
	    (copy-file-to (merge-pathnames file backup) (install-path file))))))
    (delete-tree backup)
    (delete-tree (stage-directory))))

(defun install-overwrite-check (map olds)
  "このパッケージのものではないファイルを上書きしてよいか確認する。"
  (let (exists)
    (dolist (x map)
      (let ((path (cdr x)))
	(when (and (file-exist-p (install-path path))
		   (not (path-member path olds)))
	  (when (system-file-p path)
	    (ni-error "xyzzy 本体のファイルは置き換えられません: ~A" path))
	  (push path exists))))
    (or (null exists)
	(yes-or-no-p "以下のファイルが上書きされます。~%xyzzy に同梱のファイルを古いもので上書きしないように、確かめてください。~%続行しますか？~%~%~{ ~A~%~}"
		     (nreverse exists)))))

(defun install-app-do (app &optional check-crc)
  "取得済みの APP をインストールする。成功すれば t、しなければ nil とメッセージを返す。"
  (let ((cur (app-installed-p app))
	(stage (stage-directory)))
    (log-output "going to install ~A" (app-name app))
    (handler-case
	(unwind-protect
	    (let* ((map (install-map app))
		   (olds (and cur (installed-paths cur)))
		   (others (other-installed-paths app)))
	      (unless (install-overwrite-check map olds)
		(return-from install-app-do (values nil "中止されました。")))
	      (delete-tree stage)
	      (ensure-directory stage)
	      (archive-extract (app-src-file app) (mapcar #'car map) stage check-crc)
	      (when cur
		(let ((*install-status* *install-status-update*))
		  (declare (special *install-status*))
		  (load-before-uninstall cur)))
	      (install-replace-files map stage
				     (remove-if #'(lambda (path) (path-member path others))
						olds))
	      (install-register app (mapcar #'cdr map)))
	  (delete-tree stage))
      (error (c)
	(return-from install-app-do (values nil (si:*condition-string c))))
      (quit (c)
	(return-from install-app-do (values nil "中断しました。"))))
    (setq *app-current* app)
    (load-after-install app)
    (log-output "install ~A completed." (app-name app))
    t))

(defun uninstall-app (app)
  (let* ((cur (or (app-installed-p app) app))
	 (others (other-installed-paths cur))
	 (failed nil))
    (let ((*install-status* *install-status-uninstall*))
      (declare (special *install-status*))
      (load-before-uninstall cur))
    ;; load-before-uninstall が add-installed-files を呼ぶことがあるので、あとで読む
    (let ((files (remove-if #'(lambda (path)
				(or (path-member path others)
				    (system-file-p path)))
			    (installed-paths cur))))
      (log-output "deleting installed files of ~A" (app-name cur))
      (dolist (path files)
	(handler-case
	    (progn
	      (delete-file (install-path path) :if-does-not-exist :skip)
	      (log-output "delete ~A" path))
	  (error (c)
	    (push path failed))))
      (prune-directories files))
    (install-unregister cur)
    (when failed
      (ni-msgbox "次のファイルを削除できませんでした。~%xyzzy を終了してから削除してください。~%~%~{ ~A~%~}"
		 failed))
    t))

;;; 取得

(defun app-hash (app)
  "APP のハッシュを、値と、ファイルから計算する関数の多値で返す。なければ nil。"
  (flet ((value (x) (and (stringp x) (string-match "[^ \t]" x) (string-trim " \t" x))))
    (cond ((value (app-sha256 app))
	   (values (value (app-sha256 app)) #'sha256sum))
	  ((value (app-md5 app))
	   (values (value (app-md5 app)) #'md5sum)))))

(defun app-hash-match-p (app)
  "取得したファイルのハッシュが、一覧に書かれたものと一致すれば t を返す。"
  (multiple-value-bind (hash func)
      (app-hash app)
    (let ((file (app-src-file app)))
      (and hash
	   (file-exist-p file)
	   (string-equal hash (funcall func file))))))

(defun install-app-fetch (app)
  "APP の書庫を取得し、ハッシュを確かめる。インストールしてよければ t を返す。"
  (let ((src (map-backslash-to-slash (or (app-src app) "")))
	(file (app-src-file app))
	(hash (app-hash app)))
    ;; すでに取得したものを使う
    (when (app-hash-match-p app)
      (return-from install-app-fetch t))
    (unless (or hash
		(url-local-p src)
		(yes-or-no-p "~A の一覧にはハッシュがないので、取得したファイルが改ざんされていないか確かめられません。~%~%~A~%~%続行しますか？"
			     (app-name app) src))
      (return-from install-app-fetch nil))
    (log-output "going to fetch ~A" src)
    (cond ((url-http-p src)
	   (http-get-to-file src file t))
	  ((url-local-p src)
	   (unless (path-equal src file)
	     (ensure-directory (directory-namestring file))
	     (copy-file src file :if-exists :overwrite)))
	  (t
	   (ni-error "取得できません: ~A" src)))
    (when (and hash
	       (not (app-hash-match-p app)))
      (unless (path-equal src file)
	(delete-file file :if-does-not-exist :skip))
      (ni-error "ハッシュが一致しないので、中止しました。~%ファイルが壊れているか、改ざんされているか、一覧が古いおそれがあります。~%~%~A"
		src))
    t))

(defun install-app (app)
  (handler-case
      (unless (install-app-fetch app)
	(return-from install-app nil))
    (error (c)
      (log-output "fetch ~A failed" (app-name app))
      (ni-msgbox "~A を取得できませんでした。~%~%~A"
		 (app-name app) (si:*condition-string c))
      (return-from install-app nil)))
  (multiple-value-bind (res msg)
      (install-app-do app (null (app-hash app)))
    (if res
	(progn
	  (app-notice-show app)
	  t)
      (progn
	(when msg
	  (ni-msgbox "~A をインストールできませんでした。~%~%~A" (app-name app) msg))
	(log-output "install ~A not completed: ~A" (app-name app) msg)
	nil))))
