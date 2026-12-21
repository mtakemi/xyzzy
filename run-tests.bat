@echo off
setlocal
cd /d %~dp0

rem Usage: run-tests.bat [-batch] [TESTS...]
rem
rem Example:
rem  すべてのテストを実行
rem  run-tests.bat
rem
rem  lisp-tests.l だけを実行
rem  run-tests.bat unittest/lisp-tests.l
rem
rem  lisp-tests.l と editor-tests.l だけを実行
rem  run-tests.bat unittest/lisp-tests.l unittest/editor-tests.l
rem
rem  -batch: テスト終了後に xyzzy を終了し、結果を標準出力に表示する (CI 用)
rem          終了コード 0: すべて成功, 1: 失敗あり, 2: テスト実行中のエラー
rem  run-tests.bat -batch
rem  run-tests.bat -batch unittest/lisp-tests.l

set TESTDIR=%~dp0unittest
set XYZZYHOME=%TESTDIR%\..
set XYZZYINIFILE=
set XYZZYCONFIGPATH=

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
if exist "%XYZZY_TEST_REPORT%" del "%XYZZY_TEST_REPORT%"
"%XYZZYHOME%\xyzzy.exe" -q -trace -l "%TESTDIR%\run-tests-helper.l" --batch %ARGS%
set RESULT=%ERRORLEVEL%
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
