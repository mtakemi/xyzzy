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
