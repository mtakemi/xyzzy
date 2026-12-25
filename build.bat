@echo off
setlocal
cd /d %~dp0

rem Usage: build.bat [CONFIGURATION] [TARGET] [VERBOSITY] [PLATFORM] [MSBUILD-OPTIONS...]
rem
rem   CONFIGURATION: Release (default) or Debug
rem   TARGET:        Build (default), Rebuild or Clean
rem   VERBOSITY:     normal (default), minimal, detailed, ...
rem   PLATFORM:      x64 (default) or Win32 (32bit, deprecated)
rem
rem Example:
rem  build.bat
rem  build.bat Debug
rem  build.bat Release Rebuild
rem  build.bat Release Build normal Win32
rem  build.bat Release Build normal x64 "/p:PlatformToolset=v143"
rem
rem MSBuild options containing "=" must be quoted.

call "%~dp0misc\vsenv.bat" || exit /b 1

if "%~1"=="" (set CONFIGURATION=Release) else (set CONFIGURATION=%~1)
if "%~2"=="" (set TARGET=Build) else (set TARGET=%~2)
if "%~3"=="" (set VERBOSITY=normal) else (set VERBOSITY=%~3)
if "%~4"=="" (set PLATFORM=x64) else (set PLATFORM=%~4)

echo Build xyzzy (%CONFIGURATION% %PLATFORM%)...
msbuild xyzzy.sln /nologo /p:Configuration=%CONFIGURATION% /p:Platform=%PLATFORM% /target:%TARGET% /verbosity:%VERBOSITY% %5 %6 %7 %8 %9 || exit /b 1
