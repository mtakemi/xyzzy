@echo off
rem
rem Collects the xyzzy binaries into _dist/ and creates xyzzy.zip.
rem Run build.bat and bytecompile.bat beforehand.
rem

setlocal
cd /d %~dp0 || exit /b 1

if "%1"=="" (
  set VERSION=dev
) else (
  set VERSION=%1
)

set APPNAME=xyzzy
set BASEDIR=%~dp0
set DISTROOT=%BASEDIR%\_dist
set DISTDIR=%DISTROOT%\%APPNAME%
set DIST_ARCHIVE=%DISTROOT%\%APPNAME%-%VERSION%.zip

set SEVENZIP=7za
where 7za >nul 2>&1 || set SEVENZIP=7z
where %SEVENZIP% >nul 2>&1 || (echo 7za.exe or 7z.exe not found in PATH 1>&2 & exit /b 1)

cd %BASEDIR% || exit /b 1
rd /S /Q %DISTDIR% 2> nul
del /Q %DIST_ARCHIVE% 2> nul

mkdir %DISTROOT% 2> nul
mkdir %DISTDIR%
mkdir %DISTDIR%\lisp
mkdir %DISTDIR%\etc
mkdir %DISTDIR%\docs
mkdir %DISTDIR%\reference
mkdir %DISTDIR%\site-lisp

xcopy /F /G /H /R /K /Y *.exe %DISTDIR% || exit /b 1
xcopy /F /G /H /R /K /Y LICENSE %DISTDIR% || exit /b 1
xcopy /F /G /H /R /K /Y LICENSE %DISTDIR%\docs\ || exit /b 1
xcopy /F /G /H /R /K /Y LEGAL.md %DISTDIR%\docs\ || exit /b 1
xcopy /F /G /H /R /K /Y /S /E lisp %DISTDIR%\lisp\ || exit /b 1
xcopy /F /G /H /R /K /Y /S /E etc %DISTDIR%\etc\ || exit /b 1
xcopy /F /G /H /R /K /Y /S /E docs %DISTDIR%\docs\ || exit /b 1
xcopy /F /G /H /R /K /Y /S /E reference %DISTDIR%\reference\ || exit /b 1

cd %DISTROOT% || exit /b 1
%SEVENZIP% a %DIST_ARCHIVE% %DISTDIR% || exit /b 1
