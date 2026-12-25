@echo off
setlocal

REM Updates src/zlib (zlib.lib for x86 / x64 Release / Debug, zlib.h and zconf.h).
REM Uses curl.exe and tar.exe of Windows (10 and later), not those of Git in PATH.
REM The downloaded file is used only after its SHA-256 is verified.

set ZLIBVER=1.4
set ZLIBSHA256=02dd159783677a749c04adbdd02b55b8a2bcc7e054f51b76b549199a916ad584
set ZLIBURL=https://zlib.net/fossils/zlib-%ZLIBVER%.tar.gz
set MISCDIR=%~dp0
set ZLIBDIST=%~dp0..\src\zlib
set WORK=%TEMP%\xyzzy-zlib-%RANDOM%%RANDOM%

mkdir "%WORK%" || exit /b 1
"%SystemRoot%\System32\curl.exe" -fsSL -o "%WORK%\zlib.tar.gz" %ZLIBURL% || goto error

set HASH=
for /f "skip=1 delims=" %%h in ('certutil -hashfile "%WORK%\zlib.tar.gz" SHA256') do if not defined HASH set "HASH=%%h"
set "HASH=%HASH: =%"
if /i not "%HASH%"=="%ZLIBSHA256%" goto hash_error

"%SystemRoot%\System32\tar.exe" -xzf "%WORK%\zlib.tar.gz" -C "%WORK%" || goto error

call :build x86 -MT Release || goto error
call :build x86 -MTd Debug || goto error
call :build amd64 -MT x64\Release || goto error
call :build amd64 -MTd x64\Debug || goto error

copy /y "%WORK%\zlib-%ZLIBVER%\zconf.h" "%ZLIBDIST%" >nul || goto error
copy /y "%WORK%\zlib-%ZLIBVER%\zlib.h" "%ZLIBDIST%" >nul || goto error

rd /s /q "%WORK%"
echo zlib %ZLIBVER% updated.
exit /b 0

REM :build ARCH CRT-OPTION OUTPUT-DIR
:build
setlocal
call "%MISCDIR%vsenv.bat" %1 || exit /b 1
cd /d "%WORK%\zlib-%ZLIBVER%" || exit /b 1
nmake /nologo -f win32\Makefile.msc clean >nul 2>&1
nmake /nologo -f win32\Makefile.msc LOC=%2 zlib.lib || exit /b 1
if not exist "%ZLIBDIST%\%3" mkdir "%ZLIBDIST%\%3"
copy /y zlib.lib "%ZLIBDIST%\%3" >nul || exit /b 1
copy /y zlib.pdb "%ZLIBDIST%\%3" >nul || exit /b 1
echo built %3
endlocal
exit /b 0

:hash_error
echo SHA-256 mismatch: %HASH% (expected %ZLIBSHA256%) 1>&2
:error
echo zlib update failed. Work directory: %WORK% 1>&2
exit /b 1
