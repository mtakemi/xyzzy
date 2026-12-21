@echo off
setlocal
cd /d %~dp0

echo Byte compile...
rem Delete startup.lc, which sometimes fails with "Cannot create a file
rem when that file already exists".
del /S /Q lisp\startup.lc >nul 2>&1
rem Some .lc files (those using foreign.l) differ between the x86 and x64
rem builds, so delete all .lc files and recompile them so that no stale
rem .lc file is loaded.
del /S /Q lisp\*.lc >nul 2>&1

del /S /Q xyzzy.wxp >nul 2>&1
set XYZZYHOME=%~dp0
set XYZZYINIFILE=
set XYZZYCONFIGPATH=
"%~dp0xyzzy.exe" -q -trace -load misc/makelc.l -e "(makelc:makelc-and-exit t)"
if not %ERRORLEVEL%==0 goto error
del /S /Q xyzzy.wxp 2> nul
goto :eof

:error
echo Byte compile error!
exit /b 1
