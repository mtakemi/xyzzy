// コマンドラインの文字を失わないように、wchar_t で扱う
#include <windows.h>
#include <malloc.h>

typedef unsigned long u_long;

static wchar_t *
skip_token (wchar_t *p)
{
  if (*p == '"')
    {
      for (p++; *p && *p != '"'; p++)
        ;
      if (*p == '"')
        p++;
    }
  else
    {
      for (; *p && *p != ' ' && *p != '\t'; p++)
        ;
    }
  return p;
}

static wchar_t *
skip_white (wchar_t *p)
{
  for (; *p == ' ' || *p == '\t'; p++)
    ;
  return p;
}

static wchar_t *
split (wchar_t *&beg)
{
  wchar_t *p = skip_token (beg);
  if (*beg == '"')
    {
      beg++;
      if (p > beg && p[-1] == '"')
        p[-1] = 0;
    }
  else if (*p)
    *p++ = 0;
  return skip_white (p);
}

static wchar_t *
split (wchar_t *&beg, int &l)
{
  wchar_t *p = skip_token (beg);
  if (*beg == '"')
    {
      beg++;
      l = p - beg;
      if (p > beg && p[-1] == '"')
        l--;
    }
  else
    l = p - beg;
  return skip_white (p);
}

static u_long
parse_long (const wchar_t *p)
{
  u_long val = 0;
  for (; *p >= '0' && *p <= '9'; p++)
    val = val * 10 + *p - '0';
  return val;
}

static inline int
char_upcase (int c)
{
  return c >= 'a' && c <= 'Z' ? c - ('a' - 'A') : c;
}

static int
bcasecmp (const wchar_t *b1, const wchar_t *b2, int size)
{
  const wchar_t *p = b1, *const pe = p + size;
  const wchar_t *q = b2;
  int f;
  for (f = 0; p < pe && !(f = char_upcase (*p) - char_upcase (*q)); p++, q++)
    ;
  return f;
}

static void
doprint (const char *fmt, ...)
{
  char buf[1024];
  va_list ap;
  va_start (ap, fmt);
  wvsprintf (buf, fmt, ap);
  va_end (ap);
  DWORD n;
  WriteFile (GetStdHandle (STD_ERROR_HANDLE), buf, lstrlen (buf), &n, 0);
}

static void
syserror (int e, char *buf, int size)
{
  if (!FormatMessage ((FORMAT_MESSAGE_FROM_SYSTEM
                       | FORMAT_MESSAGE_IGNORE_INSERTS
                       | FORMAT_MESSAGE_MAX_WIDTH_MASK),
                      0, e, GetUserDefaultLangID (),
                      buf, size, 0))
    wsprintf (buf, "error %d", e);
}

static int
cmdmatch (const wchar_t *p, const wchar_t *pe, const wchar_t *s)
{
  if (pe - p >= 4 && (!bcasecmp (pe - 4, L".exe", 4)
                      || !bcasecmp (pe - 4, L".com", 4)))
    pe -= 4;
  int l = lstrlenW (s);
  return pe - p >= l && !bcasecmp (pe - l, s, l);
}

static void
set_title (wchar_t *cmd)
{
  int cmdl;
  wchar_t *opt = split (cmd, cmdl);
  if (cmdmatch (cmd, cmd + cmdl, L"cmd")
      || cmdmatch (cmd, cmd + cmdl, L"command"))
    {
      int optl;
      wchar_t *arg = split (opt, optl);
      if (optl == 2 && !bcasecmp (opt, L"/c", 2))
        {
          cmd = arg;
          split (cmd, cmdl);
        }
    }

  wchar_t *title = (wchar_t *)_alloca ((cmdl + 1) * sizeof (wchar_t));
  memcpy (title, cmd, cmdl * sizeof (wchar_t));
  title[cmdl] = 0;
  SetConsoleTitleW (title);
}

int
main (void)
{
  char buf[256];
  wchar_t *myname = skip_white (GetCommandLineW ());
  wchar_t *opt = split (myname);
  WORD show = 0;
  int console_input = 0;
  wchar_t *event;
  if (opt[0] == '-' && opt[1] == 's')
    {
      if (lstrlenW (opt) > 2)
        show = static_cast <WORD> (parse_long (opt + 2));
      event = split (opt);
      console_input = opt[lstrlenW (opt) - 1] == 'c';
    }
  else
    {
      event = opt;
    }
  wchar_t *cmdline = split (event);
  wchar_t *dir = 0;
  int no_events = !lstrcmpW (event, L"--");

  if (no_events)
    {
      dir = cmdline;
      cmdline = split (dir);
    }

  set_title (cmdline);

  PROCESS_INFORMATION pi;
  STARTUPINFOW si = {sizeof si};

  si.dwFlags = STARTF_USESTDHANDLES;
  if (show)
    {
      si.dwFlags |= STARTF_USESHOWWINDOW;
      si.wShowWindow = show;
    }
  si.hStdInput = GetStdHandle (STD_INPUT_HANDLE);
  si.hStdOutput = GetStdHandle (STD_OUTPUT_HANDLE);
  si.hStdError = GetStdHandle (STD_ERROR_HANDLE);

  if (console_input)
    {
      // ファイルやパイプではなくコンソールを標準入力にする。端末のモードを
      // 変えるプログラムのために、書き込みもできるように開く。
      SECURITY_ATTRIBUTES sa = {sizeof sa, 0, 1};
      si.hStdInput = CreateFile ("CONIN$", GENERIC_READ | GENERIC_WRITE,
                                 FILE_SHARE_READ | FILE_SHARE_WRITE, &sa,
                                 OPEN_EXISTING, 0, 0);
      if (si.hStdInput == INVALID_HANDLE_VALUE)
        {
          syserror (GetLastError (), buf, sizeof buf);
          doprint ("%ls: CONIN$: %s\n", myname, buf);
          ExitProcess (2);
        }
    }

  if (!CreateProcessW (0, cmdline, 0, 0, 1, CREATE_NEW_PROCESS_GROUP,
                      0, dir, &si, &pi))
    {
      syserror (GetLastError (), buf, sizeof buf);
      doprint ("%ls: %ls: %s\n", myname, cmdline, buf);
      ExitProcess (2);
    }

  CloseHandle (pi.hThread);

  if (no_events)
    {
      if (WaitForSingleObject (pi.hProcess, INFINITE) == WAIT_FAILED)
        {
          syserror (GetLastError (), buf, sizeof buf);
          doprint ("%ls: %s\n", myname, buf);
          ExitProcess (2);
        }
    }
  else
    {
      HANDLE hevent = HANDLE (UINT_PTR (parse_long (event)));

      HANDLE objects[2];
      objects[0] = hevent;
      objects[1] = pi.hProcess;
      while (1)
        {
          DWORD r = WaitForMultipleObjects (2, objects, 0, INFINITE);
          if (r == WAIT_FAILED)
            {
              syserror (GetLastError (), buf, sizeof buf);
              doprint ("%ls: %s\n", myname, buf);
              ExitProcess (2);
            }
          if (r == WAIT_OBJECT_0 + 1)
            break;

          GenerateConsoleCtrlEvent (CTRL_BREAK_EVENT, pi.dwProcessId);
          if (WaitForSingleObject (pi.hProcess, 3000) == WAIT_TIMEOUT)
            GenerateConsoleCtrlEvent (CTRL_C_EVENT, pi.dwProcessId);
          ResetEvent (hevent);
        }
    }

  DWORD code;
  GetExitCodeProcess (pi.hProcess, &code);
  ExitProcess (code);
}
