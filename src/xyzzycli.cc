#include <windows.h>
#include <malloc.h>
#include "xyzzycli.h"
#include "listen.h"
#include "path-escape.h"
#include "sudohelp.h"

#define PACK_VERSION(MAJ, MIN) MAKELONG ((MIN), (MAJ))

#ifndef SPI_GETFOREGROUNDLOCKTIMEOUT
#define SPI_GETFOREGROUNDLOCKTIMEOUT 0x2000
#define SPI_SETFOREGROUNDLOCKTIMEOUT 0x2001
#endif

void
ForceSetForegroundWindow (HWND hwnd)
{
  // Windows 98/2000 以降 (サポート対象の Windows 10 以降では常に真) は
  // フォアグラウンドロックの解除方法が異なる。
  DWORD timeout;
  if (SystemParametersInfo (SPI_GETFOREGROUNDLOCKTIMEOUT, 0, &timeout, 0))
    {
      SystemParametersInfo (SPI_SETFOREGROUNDLOCKTIMEOUT, 0, 0, 0);
      SetForegroundWindow (hwnd);
      SystemParametersInfo (SPI_SETFOREGROUNDLOCKTIMEOUT, 0, (void *)(UINT_PTR)timeout, 0);
    }
  else
    SetForegroundWindow (hwnd);
}

static int
error (int id)
{
  char buf[256];
  LoadString (GetModuleHandle (0), id, buf, sizeof buf);
  MessageBox (0, buf, 0, MB_SYSTEMMODAL	| MB_ICONHAND);
  return 2;
}

static char *
stpcpy (char *d, const char *s)
{
  while (*d++ = *s++)
    ;
  return d - 1;
}

static char *
store (char *d, const char *s)
{
  *d++ = '"';
  while (*s)
    {
      if (IsDBCSLeadByte (*s) && s[1])
        {
          *d++ = *s++;
          *d++ = *s++;
        }
      else if (*s == '\\' || *s == '"')
        {
          *d++ = '\\';
          *d++ = *s++;
        }
      else
        *d++ = *s++;
    }
  *d++ = '"';
  return d;
}

class xyzzysrv
{
  HANDLE m_hmap;
  void *m_base;
public:
  xyzzysrv () : m_hmap (0), m_base (0) {}
  ~xyzzysrv ()
    {
      if (m_base)
        UnmapViewOfFile (m_base);
      if (m_hmap)
        CloseHandle (m_hmap);
    }
  int alloc (int size)
    {
      size += sizeof (xyzzysrv_param);
      m_hmap = CreateFileMapping (HANDLE (-1), 0, PAGE_READWRITE, 0, size, 0);
      if (!m_hmap)
        return 0;
      m_base = MapViewOfFile (m_hmap, FILE_MAP_WRITE, 0, 0, 0);
      if (!m_base)
        return 0;
      param ()->size = size;
      param ()->pid = 0;
      param ()->hevent = 0;
      param ()->hwnd = 0;
      param ()->kill_ok = 0;
      return 1;
    }
  xyzzysrv_param *param () const {return (xyzzysrv_param *)m_base;}
  char *data () const {return param ()->data;}
  HANDLE handle () const {return m_hmap;}
};

/// <summary>
/// W を char のパス (vfs.h) に変換して返す。xyzzy は受け取った式を、この形式として読む。
/// </summary>
static char *
to_path (const wchar_t *w)
{
  char *const b0 = static_cast <char *> (malloc (wcslen (w) * 4 + 1));
  if (!b0)
    ExitProcess (2);
  char *b = b0;
  while (*w)
    b = path_put_utf16 (b, *w++);
  *b = 0;
  return b0;
}

static int
create_sexp (xyzzysrv &sv, int ac, char **av)
{
  wchar_t wcurdir[MAX_PATH + 1];
  if (!GetCurrentDirectoryW (_countof (wcurdir), wcurdir))
    *wcurdir = 0;
  char *const curdir = to_path (wcurdir);
  int l = 256 + lstrlen (curdir) * 2;
  for (int i = 0; i < ac; i++)
    l += lstrlen (av[i]) * 2 + 3;

  if (!sv.alloc (l))
    return 0;

  char *d = stpcpy (sv.data (), "(ed::*xyzzycli-helper ");

  d = store (d, curdir);
  *d++ = ' ';
  *d++ = '\'';
  *d++ = '(';
  for (int i = 0; i < ac; i++)
    d = store (d, av[i]);
  *d++ = ')';
  *d++ = ')';
  *d = 0;
  return 1;
}

static HANDLE
dup_handle (HANDLE hsrc, DWORD pid)
{
  HANDLE hproc = OpenProcess (PROCESS_DUP_HANDLE, 0, pid);
  if (!hproc)
    return 0;
  HANDLE hdst;
  if (!DuplicateHandle (hproc, hsrc, GetCurrentProcess (), &hdst,
                        0, 0, DUPLICATE_SAME_ACCESS))
    hdst = 0;
  CloseHandle (hproc);
  return hdst;
}

struct lookup_server
{
  HWND hwnd;
  HANDLE hevent;
};

static BOOL CALLBACK
enum_proc (HWND hwnd, LPARAM param)
{
  lookup_server *ls = (lookup_server *)param;
  HANDLE h = GetProp (hwnd, xyzzysrv_name);
  if (!h)
    return 1;

  DWORD pid = 0;
  GetWindowThreadProcessId (hwnd, &pid);
  if (!pid)
    return 1;

  ls->hevent = dup_handle (h, pid);
  if (!ls->hevent)
    return 1;
  ls->hwnd = hwnd;
  return 0;
}

static HWND
find_server (lookup_server &ls)
{
  ls.hwnd = 0;
  ls.hevent = 0;
  EnumWindows (enum_proc, LPARAM (&ls));
  return ls.hwnd;
}

/// <summary>
/// 起動するプログラムの指定 CMD の、先頭の L バイトの名前のファイルがあるかを返す。
/// CreateProcess と同じように、フォルダがなければ xyzzycli.exe のフォルダなどから
/// 探し、拡張子がなければ .exe を補う。
/// </summary>
static bool
program_exists_p (const char *cmd, int l)
{
  char name[MAX_PATH], path[MAX_PATH], *file;
  if (l >= int (sizeof name))
    return false;
  memcpy (name, cmd, l);
  name[l] = 0;
  DWORD n = SearchPath (0, name, ".exe", sizeof path, path, &file);
  if (!n || n >= sizeof path)
    return false;
  DWORD a = GetFileAttributes (path);
  return a != INVALID_FILE_ATTRIBUTES && !(a & FILE_ATTRIBUTE_DIRECTORY);
}

/// <summary>
/// xyzzycli.ini の path に書かれた CMD のうち、プログラムの名前の長さを返す。引用符で
/// 囲む必要がないか、どこまでが名前か分からないときは 0。空白を含む名前を囲まずに
/// 渡すと、CreateProcess は C:\Program Files\... に対して C:\Program.exe を先に探す。
/// path には、名前に続けてオプションも書ける (xyzzy.exe -q など)。
/// </summary>
static int
program_name_length (const char *cmd)
{
  bool space = false;
  int len = 0;
  for (; cmd[len]; len++)
    {
      if (cmd[len] == '"')
        return 0;
      if (cmd[len] == ' ' || cmd[len] == '\t')
        space = true;
    }
  if (!space)
    return 0;

  if (program_exists_p (cmd, len))
    return len;
  for (int l = len - 1; l > 0; l--)
    if ((cmd[l] == ' ' || cmd[l] == '\t')
        && (cmd[l + 1] == '-' || (l > 4 && !_strnicmp (cmd + l - 4, ".exe", 4)))
        && program_exists_p (cmd, l))
      return l;

  // 絶対パスのファイルがなければ、途中までの名前の別のプログラムを起動せずに失敗させる
  return cmd[1] == ':' || *cmd == '\\' || *cmd == '/' ? len : 0;
}

/// <summary>
/// 引数 S を、起動した側で 1 つの引数に戻るように D に書く。そのまま渡せるものは
/// 変えない。必要な領域は最大で S の長さの 2 倍 + 2。
/// </summary>
static char *
store_arg (char *d, const char *s)
{
  bool quote = !*s;
  for (const char *p = s; *p; p++)
    if (*p == ' ' || *p == '\t' || *p == '"')
      quote = true;
  if (!quote)
    return stpcpy (d, s);

  *d++ = '"';
  int nbacksl = 0;
  while (*s)
    {
      if (IsDBCSLeadByte (*s) && s[1])
        {
          *d++ = *s++;
          nbacksl = 0;
        }
      else if (*s == '\\')
        nbacksl++;
      else
        {
          // " の直前の \ は 2 つずつ書く
          if (*s == '"')
            for (nbacksl++; nbacksl > 0; nbacksl--)
              *d++ = '\\';
          nbacksl = 0;
        }
      *d++ = *s++;
    }
  while (nbacksl-- > 0)
    *d++ = '\\';
  *d++ = '"';
  *d = 0;
  return d;
}

static int
run_xyzzy (int argc, char **argv, const char *xyzzy)
{
  int l = lstrlen (xyzzy) + 3;
  for (int i = 1; i < argc; l += lstrlen (argv[i]) * 2 + 3, i++)
    ;
  char *const cl = (char *)_alloca (l);
  char *p = cl;
  if (int n = program_name_length (xyzzy))
    {
      *p++ = '"';
      memcpy (p, xyzzy, n);
      p += n;
      *p++ = '"';
      xyzzy += n;
    }
  p = stpcpy (p, xyzzy);
  for (int i = 1; i < argc; i++)
    {
      *p++ = ' ';
      p = store_arg (p, argv[i]);
    }

  PROCESS_INFORMATION pi;
  STARTUPINFO si;
  memset (&si, 0, sizeof si);
  si.cb = sizeof si;
  if (!CreateProcess (0, cl, 0, 0, 0, 0, 0, 0, &si, &pi))
    return 0;
  WaitForInputIdle (pi.hProcess, 60000);
  CloseHandle (pi.hProcess);
  CloseHandle (pi.hThread);
  return 1;
}

static void
wait_term (xyzzysrv &sv)
{
  if (!sv.param ()->hwnd)
    return;

  HANDLE hevent = dup_handle (sv.param ()->hevent, sv.param ()->pid);
  if (hevent)
    {
      WaitForSingleObject (hevent, INFINITE);
      CloseHandle (hevent);
    }
}

static int
skip_args (int argc, char **argv)
{
  int ac;
  for (ac = 1; ac < argc - 1; ac += 2)
    if (lstrcmp (argv[ac], "-image")
        && lstrcmp (argv[ac], "-config")
        && lstrcmp (argv[ac], "-ini"))
      break;
  if (ac < argc && (!lstrcmp (argv[ac], "-q")
                    || !lstrcmp (argv[ac], "-no-init-file")))
    ac++;
  return ac;
}

class synchronize
{
  HANDLE h;
public:
  synchronize (const char *name)
    {
      h = CreateMutex (0, 1, name);
      if (h && GetLastError () == ERROR_ALREADY_EXISTS)
        WaitForSingleObject (h, INFINITE);
    }
  ~synchronize ()
    {
      if (h)
        {
          ReleaseMutex (h);
          CloseHandle (h);
        }
    }
};

static int
xmain (int argc, char **argv, const char *xyzzy, int multi_instance)
{
  MSG msg;
  PostQuitMessage (0);
  GetMessage (&msg, 0, 0, 0);

  int ac = skip_args (argc, argv);

  xyzzysrv sv;
  if (!create_sexp (sv, argc - ac, argv + ac))
    return error (IDS_NO_MEMORY);

  lookup_server ls;
  {
    synchronize sync ("{FDFB3F8E-65AC-11D4-ADA0-0040053444B8}");
    if (multi_instance || !find_server (ls))
      {
        sv.param ()->kill_ok = 1;

        if (!run_xyzzy (ac, argv, xyzzy))
          return error (IDS_CALL_PROCESS);

#define RETRY_MAX 30
        int i;
        for (i = 0; i < RETRY_MAX; i++)
          {
            if (find_server (ls))
              break;
            Sleep (100);
          }
        if (i == RETRY_MAX)
          return error (IDS_CONNECT_FAILED);
      }
  }

  int wait_ok = ls.hevent && WaitForSingleObject (ls.hevent, 60000) == WAIT_OBJECT_0;
  CloseHandle (ls.hevent);
  if (!wait_ok)
    return error (IDS_CONNECT_FAILED);

  ForceSetForegroundWindow (ls.hwnd);

  int r = SendMessage (ls.hwnd, RegisterWindowMessage (xyzzysrv_name),
                       GetCurrentProcessId (), LPARAM (sv.handle ()));
  if (!r)
    return error (IDS_READ_FAILED);
  if (r > 0)
    wait_term (sv);
  return 0;
}

static const char *
skip_white (const char *p)
{
  for (; *p == ' ' || *p == '\t'; p++)
    ;
  return p;
}

#define COPYCHAR(C) (nchars++, (b ? *b++ = (C) : 0))
#define COPYARGV(X) (ac++, (av ? *av++ = (X) : 0))

static int
parse_cmdline1 (const char *p, char *&b0, int &ac, char **&av0, int nchars)
{
  char *b = b0;
  char **av = av0;
  while (1)
    {
      p = skip_white (p);
      if (!*p)
        break;

      COPYARGV (b);

      int dq = 0;
      while (1)
        {
          int nbacksl;
          for (nbacksl = 0; *p == '\\'; nbacksl++, p++)
            ;

          int ignore = 0;
          if (*p == '"')
            {
              if (!(nbacksl & 1))
                {
                  if (dq && p[1] == '"')
                    p++;
                  else
                    ignore = 1;
                  dq = !dq;
                }
              nbacksl >>= 1;
            }

          while (nbacksl-- > 0)
            COPYCHAR ('\\');

          if (!*p || (!dq && (*p == ' ' || *p == '\t')))
            break;

          if (!ignore)
            {
              if (IsDBCSLeadByte (*p) && p[1])
                {
                  COPYCHAR (*p);
                  p++;
                }
              COPYCHAR (*p);
            }
          p++;
        }
      COPYCHAR (0);
    }
  b0 = b;
  av0 = av;
  return nchars;
}

static int
notepad_parse_cmdline (const char *p, char *&b0, int &ac, char **&av0, int nchars)
{
  char *b = b0;
  char **av = av0;
  p = skip_white (p);
  if (*p == '/' && (p[1] == 'p' || p[1] == 'P')
      && (p[2] == ' ' || p[2] == '\t' || !p[2]))
    {
      COPYARGV ("-p");
      p = skip_white (p + 2);
    }
  if (*p)
    {
      COPYARGV (b);
      do
        {
          if (*p != '"')
            {
              if (IsDBCSLeadByte (*p) && p[1])
                {
                  COPYCHAR (*p);
                  p++;
                }
              COPYCHAR (*p);
            }
          p++;
        }
      while (*p);
      COPYCHAR (0);
    }
  b0 = b;
  av0 = av;
  return nchars;
}

struct config
{
  char xyzzy[MAX_PATH];
  char pre_opt[1024];
  char post_opt[1024];
  int notepad;
  int multi_instance;
};

static int
parse_cmdline (const char *p, char *b, int &ac, char **av, const config &cf)
{
  int nchars = 0;
  ac = -1;

  COPYARGV (b);

  if (*p == '"')
    {
      for (p++; *p && *p != '"'; p++)
        {
          if (IsDBCSLeadByte (*p) && p[1])
            {
              COPYCHAR (*p);
              p++;
            }
          COPYCHAR (*p);
        }
      COPYCHAR (0);
      if (*p == '"')
        p++;
    }
  else
    {
      for (; *p && *p != ' ' && *p != '\t'; p++)
        {
          if (IsDBCSLeadByte (*p) && p[1])
            {
              COPYCHAR (*p);
              p++;
            }
          COPYCHAR (*p);
        }
      COPYCHAR (0);
    }

  if (!cf.notepad)
    {
      nchars = parse_cmdline1 (cf.pre_opt, b, ac, av, nchars);
      nchars = parse_cmdline1 (p, b, ac, av, nchars);
    }
  else
    {
      COPYARGV ("-wait");
      nchars = parse_cmdline1 (cf.pre_opt, b, ac, av, nchars);
      nchars = notepad_parse_cmdline (p, b, ac, av, nchars);
    }
  nchars = parse_cmdline1 (cf.post_opt, b, ac, av, nchars);

  COPYARGV (0);
  return nchars;
#undef COPYCHAR
#undef COPYARGV
}

static char *
basename (char *path)
{
  char *base = 0;
  char *p = path;
  while (*p)
    {
      if (IsDBCSLeadByte (*p) && p[1])
        p += 2;
      else
        {
          if (*p == '\\')
            base = p + 1;
          p++;
        }
    }
  return base ? base : path;
}

static void
read_config (config &cf)
{
  char path[MAX_PATH + 16];
  GetModuleFileName (0, path, MAX_PATH);
  cf.notepad = !lstrcmpi (basename (path), "notepad.exe");
  int l = lstrlen (path);
  if (l > 4 && !lstrcmpi (&path[l - 4], ".exe"))
    lstrcpy (&path[l - 3], "ini");
  else
    lstrcpy (path + l, ".ini");
  GetPrivateProfileString ("xyzzy", "path", "xyzzy.exe",
                           cf.xyzzy, sizeof cf.xyzzy, path);
  if (!cf.notepad)
    cf.notepad = GetPrivateProfileInt ("xyzzy", "compatNotepad", 0, path);
  cf.multi_instance = GetPrivateProfileInt ("xyzzy", "multipleInstances", 0, path);
  GetPrivateProfileString ("xyzzy", "precedingOptions", "",
                           cf.pre_opt, sizeof cf.pre_opt, path);
  GetPrivateProfileString ("xyzzy", "followingOptions", "",
                           cf.post_opt, sizeof cf.post_opt, path);
}

int WINAPI
WinMain (HINSTANCE hinst, HINSTANCE, LPSTR, int cmdshow)
{
  int code;
  if (sudo_helper_main (code))
    ExitProcess (code);

  config cf;
  read_config (cf);

  const char *const cl = to_path (GetCommandLineW ());
  int ac;
  int nchars = parse_cmdline (cl, 0, ac, 0, cf);
  char **av = (char **)_alloca (sizeof *av * (ac + 1) + nchars);
  parse_cmdline (cl, (char *)(av + ac + 1), ac, av, cf);
  ExitProcess (xmain (ac, av, cf.xyzzy, cf.multi_instance));
}
