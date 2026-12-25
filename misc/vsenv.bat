@echo off
rem Load the Visual Studio developer environment for building xyzzy.
rem
rem Requires Visual Studio 2026 (or Build Tools for Visual Studio 2026)
rem with the "Desktop development with C++" workload (v145 toolset).
rem Another toolset can be selected with /p:PlatformToolset=... (see build.bat).
rem
rem Usage: call misc\vsenv.bat [ARCH]
rem
rem   Without ARCH (for msbuild): does nothing if msbuild.exe is already on
rem   PATH (e.g. when run from a Developer Command Prompt), otherwise loads
rem   the x86 environment.
rem   With ARCH (x86 or amd64, for nmake/cl): always loads that environment.

set "XYZZY_VSARCH=%~1"
if defined XYZZY_VSARCH goto find_vs
set "XYZZY_VSARCH=x86"
where msbuild.exe >nul 2>&1 && exit /b 0

:find_vs
set "XYZZY_VSINSTALLER=%ProgramFiles(x86)%\Microsoft Visual Studio\Installer"
if not exist "%XYZZY_VSINSTALLER%\vswhere.exe" goto no_vswhere

rem VsDevCmd.bat itself runs vswhere.exe from PATH.
set "PATH=%XYZZY_VSINSTALLER%;%PATH%"

set "XYZZY_VSINSTALLPATH="
for /f "usebackq delims=" %%i in (`vswhere.exe -latest -products * -requires Microsoft.VisualStudio.Component.VC.Tools.x86.x64 -property installationPath`) do set "XYZZY_VSINSTALLPATH=%%i"
if not defined XYZZY_VSINSTALLPATH goto no_vs

call "%XYZZY_VSINSTALLPATH%\Common7\Tools\VsDevCmd.bat" -arch=%XYZZY_VSARCH% -no_logo
where msbuild.exe >nul 2>&1 || goto no_msbuild
exit /b 0

:no_vswhere
echo vswhere.exe not found: install Visual Studio 2026 or Build Tools for Visual Studio 2026. 1>&2
exit /b 1

:no_vs
echo Visual Studio with the C++ build tools not found. 1>&2
exit /b 1

:no_msbuild
echo msbuild.exe not found after loading "%XYZZY_VSINSTALLPATH%\Common7\Tools\VsDevCmd.bat". 1>&2
exit /b 1
