;;; -*- Mode: Lisp; Package: user; Encoding: utf-8 -*-
;;;
;;; コミットしているビルド済みのファイルが、etc/BINARIES.txt に記録した
;;; SHA-256 と一致することを確かめる (意図せずに上書きされていないか)。

(defvar *binaries-tests-root*
  (merge-pathnames "../" (directory-namestring *load-pathname*))
  "リポジトリのルート (このファイルを読み込んだときに決める)。")

(defun binaries-tests--root ()
  *binaries-tests-root*)

(defun binaries-tests--entries ()
  "etc/BINARIES.txt の ((SHA-256 . パス) ...) を返す。"
  (let ((entries nil))
    (with-open-file (s (merge-pathnames "etc/BINARIES.txt" (binaries-tests--root))
		       :encoding :text)
      (loop
	(let ((line (read-line s nil)))
	  (unless line
	    (return (nreverse entries)))
	  (when (string-match "^\\([0-9a-f]+\\)  \\([^ ]+\\)$" line)
	    (push (cons (match-string 1) (match-string 2)) entries)))))))

(defun binaries-tests--sha-256 (path)
  (with-open-file (s (merge-pathnames path (binaries-tests--root)) :encoding :binary)
    (si:sha-256 s)))

(deftest binaries-recorded ()
  "記録の書式が正しく、コミットしているビルド済みのファイルがすべて載っている"
  (let ((entries (binaries-tests--entries)))
    (values (every #'(lambda (e) (= (length (car e)) 64)) entries)
	    (sort (mapcar #'cdr entries) #'string<)))
  => t
  => ("etc/den8util.dll" "etc/dxflush.dxa" "etc/extract.exe" "etc/gendic.exe" "etc/gendicnm.exe"
      "etc/jdwrap.exe" "etc/libxpi.lib" "etc/libxpi64.lib" "etc/tail-f.exe"
      "src/zlib/Debug/zlib.lib" "src/zlib/Debug/zlib.pdb"
      "src/zlib/Release/zlib.lib" "src/zlib/Release/zlib.pdb"
      "src/zlib/x64/Debug/zlib.lib" "src/zlib/x64/Debug/zlib.pdb"
      "src/zlib/x64/Release/zlib.lib" "src/zlib/x64/Release/zlib.pdb"))

(deftest binaries-sha-256-match ()
  "ファイルの SHA-256 が記録と一致する (一致しないファイルの一覧)"
  (remove-if #'(lambda (e)
		 (equalp (binaries-tests--sha-256 (cdr e)) (car e)))
	     (binaries-tests--entries))
  => nil)

(defun binaries-tests--executable-p (file)
  "FILE が exe や DLL (MZ で始まる) か、静的ライブラリ (!<arch> で始まる) なら t を返す。"
  (with-open-file (s file :encoding :binary)
    (let ((head (make-vector 7 :element-type 'character :fill-pointer 0)))
      (dotimes (i 7)
	(let ((c (read-char s nil)))
	  (when c
	    (vector-push c head))))
      (and (string-match "^\\(MZ\\|!<arch>\\)" head) t))))

(deftest binaries-in-etc-are-recorded ()
  "etc/ にある実行ファイルとライブラリは、拡張子によらず記録されている (載っていないものの一覧)"
  (let ((recorded (mapcar #'cdr (binaries-tests--entries)))
	(etc (merge-pathnames "etc/" (binaries-tests--root))))
    (remove-if #'(lambda (f)
		   (or (member (concat "etc/" f) recorded :test #'string=)
		       (not (binaries-tests--executable-p (merge-pathnames f etc)))))
	       (directory etc :file-only t)))
  => nil)
