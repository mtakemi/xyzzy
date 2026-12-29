@echo off
setlocal
cd /d %~dp0

rem Usage: run-tests.bat [-batch] [TESTS...]
rem
rem Example:
rem  Run all tests
rem  run-tests.bat
rem
rem  Run lisp-tests.l only
rem  run-tests.bat unittest/lisp-tests.l
rem
rem  Run lisp-tests.l and editor-tests.l only
rem  run-tests.bat unittest/lisp-tests.l unittest/editor-tests.l
rem
rem  -batch: Exit xyzzy after the tests and print the results to stdout (for CI).
rem          Exit code 0: all passed, 1: some failed, 2: error while running tests
rem  run-tests.bat -batch
rem  run-tests.bat -batch unittest/lisp-tests.l

set TESTDIR=%~dp0unittest
set XYZZYHOME=%TESTDIR%\..
set XYZZYINIFILE=
set XYZZYCONFIGPATH=
rem Tests start other xyzzy processes: do not replace the jump list of the user.
set XYZZY_NO_JUMP_LIST=1

if /i not "%~1"=="-batch" goto interactive

shift
set ARGS=
:collect_args
if "%~1"=="" goto run_batch
set ARGS=%ARGS% %1
shift
goto collect_args

:run_batch
set "XYZZY_TEST_REPORT=%TEMP%\xyzzy-test-report-%RANDOM%%RANDOM%.txt"
rem Do not stop at dialogs: write their messages to this file instead.
set "XYZZY_DIALOG_LOG=%XYZZY_TEST_REPORT%.dialog"
if exist "%XYZZY_TEST_REPORT%" del "%XYZZY_TEST_REPORT%"
"%XYZZYHOME%\xyzzy.exe" -q -trace -l "%TESTDIR%\run-tests-helper.l" --batch %ARGS%
set RESULT=%ERRORLEVEL%
if exist "%XYZZY_DIALOG_LOG%" type "%XYZZY_DIALOG_LOG%"
if exist "%XYZZY_DIALOG_LOG%" del "%XYZZY_DIALOG_LOG%"
if not exist "%XYZZY_TEST_REPORT%" goto no_report
type "%XYZZY_TEST_REPORT%"
del "%XYZZY_TEST_REPORT%"
exit /b %RESULT%

:no_report
echo Test report not found: xyzzy exited before finishing the tests. 1>&2
if "%RESULT%"=="0" set RESULT=2
exit /b %RESULT%

:interactive
"%XYZZYHOME%\xyzzy.exe" -q -trace -l "%TESTDIR%\run-tests-helper.l" %*
