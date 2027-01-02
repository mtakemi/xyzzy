;;; -*- Mode: Lisp; Package: user -*-
;;; archiver-tests.l
;;;
;;; The x64 build cannot load 32-bit archiver DLLs, so it uses the names of
;;; the 64-bit ports where they exist (src/arc-if.h ARCHIVER_DLL_NAME and
;;; lisp/defs.l must agree).

(deftest archiver-dll-file-name-for-process ()
  (mapcar #'(lambda (dll) (get dll 'archiver-dll-file-name))
          '(:7-zip :tar32 :unrar32 :unlha32 :unzip32))
  => #+win64 ("7-zip64.dll" "tar64.dll" "unrar64j.dll" "UnLha64x.dll" "UNZIP32.DLL")
     #-win64 ("7-zip32.dll" "tar32.dll" "unrar32.dll" "UNLHA32.DLL" "UNZIP32.DLL"))

(deftest archiver-dll-list-has-file-names ()
  (remove-if #'(lambda (dll) (get dll 'archiver-dll-file-name))
             *archiver-dll-list*)
  => nil)

;;; extract-archive refuses archives whose entry names point outside the
;;; destination directory ("../", absolute paths), because some archiver DLLs
;;; do not check them.  These tests need the DLL; without it they pass
;;; trivially (the DLLs are not part of the repository).

(defvar *archiver-tests-dir* (directory-namestring *load-pathname*))

(defun archiver-tests--data (name)
  (merge-pathnames (concat "data/" name) *archiver-tests-dir*))

(defmacro archiver-tests--with-dest ((dest) &body body)
  `(let* ((top (make-temp-file-name "arct" nil nil t))
          (,dest (merge-pathnames "dest/" top)))
     (create-directory ,dest)
     (unwind-protect
         (progn ,@body)
       (dolist (f (directory top :absolute t :recursive t :file-only t))
         (delete-file f :if-does-not-exist :skip))
       (dolist (d (sort (directory top :absolute t :recursive t :directory-only t)
                        #'> :key #'length))
         (delete-directory d :if-does-not-exist :skip))
       (delete-directory top :if-does-not-exist :skip))))

(defun archiver-tests--refuses-unsafe (archive dll unsafe)
  "Returns T if DLL is unavailable, or if extracting ARCHIVE is refused,
nothing is written outside the destination, and a safe entry can still be
extracted on its own.  File arguments which may select the unsafe entry
(wildcards, or its name without the directory) are refused, too."
  (or (null (ignore-errors (archiver-dll-version dll)))
      (archiver-tests--with-dest (dest)
        (let ((refused (every #'(lambda (files)
                                  (handler-case
                                      (progn
                                        (apply #'extract-archive
                                               (archiver-tests--data archive) dest files)
                                        nil)
                                    (simple-error (c)
                                      ;; the message names the offending entry
                                      (and (string-match "unsafe-" (si:*condition-string c)) t))))
                              `(() ("*") ("*.txt") ("ok/fine.txt" "*.txt")
                                ("unsafe-???.txt") (,unsafe) (,(string-upcase unsafe))
                                (,(concat "../" unsafe))))))
          (and refused
               (null (directory (merge-pathnames "../" dest) :wild "unsafe*"))
               (null (directory dest :recursive t :file-only t))
               (progn
                 (extract-archive (archiver-tests--data archive) dest "ok/fine.txt")
                 (file-exist-p (merge-pathnames "ok/fine.txt" dest))))))))

(deftest archiver-extract-refuses-unsafe-zip ()
  (archiver-tests--refuses-unsafe "unsafe-path.zip" #+win64 :7-zip #-win64 :unzip32 "unsafe-zip.txt")
  => t)

(deftest archiver-extract-refuses-unsafe-tar ()
  (archiver-tests--refuses-unsafe "unsafe-path.tar" :tar32 "unsafe-tar.txt")
  => t)

(deftest archiver-extract-refuses-unsafe-lzh ()
  (archiver-tests--refuses-unsafe "unsafe-path.lzh" :unlha32 "unsafe-lzh.txt")
  => t)
