@echo off
rem
rem Checks out the xyzzy source into _dist/, makes a clean build and creates
rem xyzzy-(VERSION).zip and xyzzy-src-(VERSION).zip.
rem

setlocal
cd /d %~dp0

if "%1"=="" goto usage

set VERSION=%1
if "%~2"=="" (set PLATFORM=x64) else (set PLATFORM=%~2)
if /i "%PLATFORM%"=="Win32" (set ARCHSUFFIX=-x86) else (set ARCHSUFFIX=)

rem Check the archiver before creating the tag.
where 7za >nul 2>&1 || (echo 7za.exe not found in PATH 1>&2 & exit /b 1)

set TAG=v%VERSION%
set APPNAME=xyzzy

set BASEDIR=%~dp0
set GIT_REPO=%BASEDIR%
set DISTROOT=%BASEDIR%\_dist
set DISTDIR=%BASEDIR%\_dist\%APPNAME%
set SRCDIR=%BASEDIR%\_dist\%APPNAME%-src-%VERSION%
set DIST_ARCHIVE=%DISTROOT%\%APPNAME%-%VERSION%%ARCHSUFFIX%.zip
set SRC_ARCHIVE=%DISTROOT%\%APPNAME%-src-%VERSION%.zip

call git tag %TAG% -a -m "%APPNAME% %VERSION% released!" || exit /b 1
call git tag

cd %BASEDIR%
rd /S /Q %DISTROOT% 2> nul

mkdir %DISTROOT%
mkdir %SRCDIR%
mkdir %DISTDIR%
mkdir %DISTDIR%\lisp
mkdir %DISTDIR%\etc
mkdir %DISTDIR%\docs
mkdir %DISTDIR%\reference
mkdir %DISTDIR%\site-lisp

cd %SRCDIR% || exit /b 1
call git clone -c core.autocrlf=false %GIT_REPO% %SRCDIR% || exit /b 1
call git checkout %TAG% || exit /b 1
rd /S /Q .git 2> nul
7za a %SRC_ARCHIVE% %SRCDIR% || exit /b 1
call "%SRCDIR%\build.bat" Release Build normal %PLATFORM% "/p:GenerateDebugInformation=false" || exit /b 1
call "%SRCDIR%\bytecompile.bat" || exit /b 1

xcopy /F /G /H /R /K /Y *.exe %DISTDIR% || exit /b 1
xcopy /F /G /H /R /K /Y LICENSE %DISTDIR% || exit /b 1
xcopy /F /G /H /R /K /Y LICENSE %DISTDIR%\docs\ || exit /b 1
xcopy /F /G /H /R /K /Y LEGAL.md %DISTDIR%\docs\ || exit /b 1
xcopy /F /G /H /R /K /Y /S /E lisp %DISTDIR%\lisp\ || exit /b 1
xcopy /F /G /H /R /K /Y /S /E etc %DISTDIR%\etc\ || exit /b 1
xcopy /F /G /H /R /K /Y /S /E docs %DISTDIR%\docs\ || exit /b 1
xcopy /F /G /H /R /K /Y /S /E reference %DISTDIR%\reference\ || exit /b 1

cd %DISTROOT%
7za a %DIST_ARCHIVE% %DISTDIR% || exit /b 1
goto :eof

:usage
echo Usage: %0 VERSION [x64^|Win32]
echo   x64 (default) or Win32 (32bit, deprecated; archive is xyzzy-VERSION-x86.zip)
goto :eof
