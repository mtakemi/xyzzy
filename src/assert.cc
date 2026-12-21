#include "stdafx.h"
#include "cdecl.h"

#ifdef DEBUG

static LONG double_fault = -1;

int
assert_failed (const char *file, int line)
{
  char msg[MAX_PATH * 2];

  wsprintf (msg, "Assertion failed: %s: %d\n", file, line);
  OutputDebugString (msg);

  // 環境変数 XYZZY_ASSERT_LOG が指すファイルに追記して、ダイアログを
  // 出さずに終了する (テストを自動で実行するとき用)。
  char log[MAX_PATH];
  if (GetEnvironmentVariable ("XYZZY_ASSERT_LOG", log, sizeof log))
    {
      HANDLE h = CreateFile (log, FILE_APPEND_DATA, FILE_SHARE_READ, 0,
                             OPEN_ALWAYS, FILE_ATTRIBUTE_NORMAL, 0);
      if (h != INVALID_HANDLE_VALUE)
        {
          DWORD n;
          WriteFile (h, msg, lstrlen (msg), &n, 0);
          CloseHandle (h);
        }
      TerminateProcess (GetCurrentProcess (), 3);
    }

  if (InterlockedIncrement (&double_fault) > 0)
    InterlockedDecrement (&double_fault);
  else
    {
      HWND hwnd = GetActiveWindow ();
      if (hwnd)
        hwnd = GetLastActivePopup (hwnd);

      int r = MessageBox (hwnd, msg, 0,
                          (MB_TASKMODAL | MB_ICONHAND
                           | MB_ABORTRETRYIGNORE | MB_SETFOREGROUND));

      InterlockedDecrement (&double_fault);

      if (r == IDIGNORE)
        return 0;

      if (r == IDABORT)
        abort ();
    }
  DebugBreak ();
  return 0;
}

#endif
