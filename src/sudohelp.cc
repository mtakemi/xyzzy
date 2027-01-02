// 管理者権限が必要なファイルを読み書きする (lisp/sudo.l の /sudo::)。
//
// xyzzy は管理者権限を持たないので、Windows の sudo で xyzzycli.exe をもう 1 つ
// 起動し、パイプでやり取りする。
//
//   xyzzy --- xyzzycli -sudo-connect PATH --- sudo.exe --- xyzzycli -sudo-serve PATH
//             (ふつうの権限)                                (管理者権限)
//
// -sudo-connect は、sudo を起動して、-sudo-serve が終わるまで待つ。sudo.exe は相手を
// 起動するとすぐ終わるので、これがないと xyzzy からは接続が切れたように見える。
// xyzzycli.exe はウィンドウのプログラムなので、コンソールは開かない。sudo は、-D
// (フォルダ) を付けたときだけ、標準入出力のパイプを渡す。
//
// -sudo-serve は、コマンドラインに書かれた PATH だけを読み書きする。ほかのファイルを
// 指定したり、コマンドを実行したりする方法はない。標準入力が閉じられたら終わる。
//
// やり取りは ASCII の行で行う。中身は base64 で、「.」だけの行で終わる。
//
//   起動したとき   READY 1           管理者権限で動いている (0 ならふつうの権限)
//   READ           OK サイズ + 中身
//   WRITE サイズ + 中身               すでにあるファイルを上書きする
//   CREATE サイズ + 中身              新しいファイルを作る。もうあればエラー
//                  OK サイズ
//   QUIT           (終了する)
//   エラー         NG エラーの番号   Windows のエラーコード

#include <windows.h>
#include <stdlib.h>
#include <string.h>
#include "sudohelp.h"

namespace
{

const DWORD MAX_CONTENTS = 256 * 1024 * 1024;

/// <summary>
/// 大きさを変えられるバイト列。メモリが足りなければ、append などが false を返す。
/// </summary>
class bytes
{
  char *b_data;
  size_t b_size;
  size_t b_alloc;

  bytes (const bytes &);
  void operator = (const bytes &);

public:
  bytes () : b_data (0), b_size (0), b_alloc (0) {}
  ~bytes () {free (b_data);}

  char *data () const {return b_data;}
  size_t size () const {return b_size;}
  void clear () {b_size = 0;}

  bool reserve (size_t size)
    {
      if (size <= b_alloc)
        return true;
      size_t n = b_alloc ? b_alloc : 256;
      while (n < size)
        n *= 2;
      char *p = static_cast <char *> (realloc (b_data, n));
      if (!p)
        return false;
      b_data = p;
      b_alloc = n;
      return true;
    }

  bool resize (size_t size)
    {
      if (!reserve (size))
        return false;
      b_size = size;
      return true;
    }

  bool append (char c)
    {
      if (!reserve (b_size + 1))
        return false;
      b_data[b_size++] = c;
      return true;
    }

  bool append (const char *s, size_t size)
    {
      if (!size)
        return true;
      if (!reserve (b_size + size))
        return false;
      memcpy (b_data + b_size, s, size);
      b_size += size;
      return true;
    }
};

class handle
{
  HANDLE h_handle;

  handle (const handle &);
  void operator = (const handle &);

public:
  explicit handle (HANDLE h = 0) : h_handle (h) {}
  ~handle () {close ();}

  operator HANDLE () const {return h_handle;}
  HANDLE *operator & () {return &h_handle;}
  bool valid () const {return h_handle && h_handle != INVALID_HANDLE_VALUE;}
  void close ()
    {
      if (valid ())
        CloseHandle (h_handle);
      h_handle = 0;
    }
};

/// <summary>
/// SIZE バイトをすべて書き込む。
/// </summary>
bool
write_all (HANDLE h, const char *data, size_t size)
{
  while (size)
    {
      DWORD n = size > 65536 ? 65536 : static_cast <DWORD> (size);
      DWORD written;
      if (!WriteFile (h, data, n, &written, 0))
        return false;
      if (!written)
        {
          SetLastError (ERROR_WRITE_FAULT);
          return false;
        }
      data += written;
      size -= written;
    }
  return true;
}

bool
read_all (HANDLE h, char *data, size_t size)
{
  while (size)
    {
      DWORD n = size > 65536 ? 65536 : static_cast <DWORD> (size);
      DWORD nread;
      if (!ReadFile (h, data, n, &nread, 0))
        return false;
      if (!nread)
        {
          SetLastError (ERROR_HANDLE_EOF);
          return false;
        }
      data += nread;
      size -= nread;
    }
  return true;
}

/// <summary>
/// 標準入力を 1 文字ずつ取り出す。
/// </summary>
class input
{
  HANDLE i_handle;
  DWORD i_pos;
  DWORD i_size;
  char i_buf[8192];

public:
  explicit input (HANDLE h) : i_handle (h), i_pos (0), i_size (0) {}

  /// <summary>
  /// 次の文字を返す。閉じられていれば -1。
  /// </summary>
  int get ()
    {
      if (i_pos == i_size)
        {
          i_pos = 0;
          if (!ReadFile (i_handle, i_buf, sizeof i_buf, &i_size, 0))
            i_size = 0;
          if (!i_size)
            return -1;
        }
      return static_cast <unsigned char> (i_buf[i_pos++]);
    }

  /// <summary>
  /// 1 行を LINE に入れる (改行は除く)。長すぎるか、閉じられていれば false。
  /// </summary>
  bool get_line (char *line, int size)
    {
      int n = 0;
      while (1)
        {
          int c = get ();
          if (c < 0)
            return false;
          if (c == '\n')
            break;
          if (c == '\r')
            continue;
          if (n == size - 1)
            return false;
          line[n++] = static_cast <char> (c);
        }
      line[n] = 0;
      return true;
    }
};

int
base64_value (int c)
{
  if (c >= 'A' && c <= 'Z')
    return c - 'A';
  if (c >= 'a' && c <= 'z')
    return c - 'a' + 26;
  if (c >= '0' && c <= '9')
    return c - '0' + 52;
  return c == '+' ? 62 : c == '/' ? 63 : -1;
}

/// <summary>
/// 「.」の行までの base64 を読んで、OUT に入れる。中身が SIZE バイトでなければ、
/// 「.」の行まで読んでから ERROR にエラーコードを入れる。途中で閉じられたら false。
/// </summary>
bool
read_contents (input &in, DWORD size, bytes &out, DWORD &error)
{
  error = 0;
  out.clear ();
  if (size > MAX_CONTENTS)
    error = ERROR_FILE_TOO_LARGE;
  else if (!out.reserve (size))
    error = ERROR_NOT_ENOUGH_MEMORY;

  u_long bits = 0;
  int nbits = 0;
  while (1)
    {
      int c = in.get ();
      if (c < 0)
        return false;
      if (c == '.')
        break;
      if (c == '\n' || c == '\r' || c == '=' || error)
        continue;
      int v = base64_value (c);
      if (v < 0)
        {
          error = ERROR_INVALID_DATA;
          continue;
        }
      bits = (bits << 6) | v;
      nbits += 6;
      if (nbits >= 8)
        {
          nbits -= 8;
          if (out.size () >= size)
            error = ERROR_INVALID_DATA;
          else if (!out.append (static_cast <char> (bits >> nbits)))
            error = ERROR_NOT_ENOUGH_MEMORY;
          bits &= (1UL << nbits) - 1;
        }
    }
  while (1)
    {
      int c = in.get ();
      if (c < 0)
        return false;
      if (c == '\n')
        break;
    }
  if (!error && out.size () != size)
    error = ERROR_INVALID_DATA;
  return true;
}

bool
append_base64 (bytes &out, const char *data, size_t size)
{
  static const char chars[] =
    "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/";
  const unsigned char *p = reinterpret_cast <const unsigned char *> (data);
  if (!out.reserve (out.size () + size / 57 * 77 + 80))
    return false;
  for (size_t i = 0; i < size; i += 3)
    {
      size_t rest = size - i;
      u_long v = (p[i] << 16
                  | (rest > 1 ? p[i + 1] << 8 : 0)
                  | (rest > 2 ? p[i + 2] : 0));
      char c[4];
      c[0] = chars[v >> 18];
      c[1] = chars[(v >> 12) & 63];
      c[2] = rest > 1 ? chars[(v >> 6) & 63] : '=';
      c[3] = rest > 2 ? chars[v & 63] : '=';
      if (!out.append (c, 4))
        return false;
      if ((i % 57 == 54 || rest <= 3) && !out.append ('\n'))
        return false;
    }
  return true;
}

bool
reply (HANDLE out, const char *status, DWORD value)
{
  char buf[64];
  int l = wsprintfA (buf, "%s %u\n", status, value);
  return write_all (out, buf, l);
}

/// <summary>
/// ファイルの中身を CONTENTS に読み込む。成功したら 0、失敗したらエラーコードを返す。
/// </summary>
DWORD
load_file (HANDLE h, bytes &contents)
{
  LARGE_INTEGER size, zero = {0};
  if (!GetFileSizeEx (h, &size))
    return GetLastError ();
  if (size.QuadPart > MAX_CONTENTS)
    return ERROR_FILE_TOO_LARGE;
  if (!contents.resize (static_cast <size_t> (size.QuadPart)))
    return ERROR_NOT_ENOUGH_MEMORY;
  if (!SetFilePointerEx (h, zero, 0, FILE_BEGIN)
      || !read_all (h, contents.data (), contents.size ()))
    return GetLastError ();
  return 0;
}

DWORD
set_file_size (HANDLE h, size_t size)
{
  LARGE_INTEGER pos;
  pos.QuadPart = size;
  return (SetFilePointerEx (h, pos, 0, FILE_BEGIN) && SetEndOfFile (h)
          ? 0 : GetLastError ());
}

/// <summary>
/// ファイルの中身を CONTENTS にする。先に大きさを広げて、空きが足りないことは
/// 書き始める前に分かるようにする。
/// </summary>
DWORD
store_file (HANDLE h, size_t old_size, const bytes &contents)
{
  DWORD e;
  if (contents.size () > old_size && (e = set_file_size (h, contents.size ())))
    return e;
  LARGE_INTEGER zero = {0};
  if (!SetFilePointerEx (h, zero, 0, FILE_BEGIN)
      || !write_all (h, contents.data (), contents.size ()))
    return GetLastError ();
  if ((e = set_file_size (h, contents.size ())))
    return e;
  return FlushFileBuffers (h) ? 0 : GetLastError ();
}

/// <summary>
/// PATH を CONTENTS で上書きする。作り直さないので、アクセス権などは変わらない。途中で
/// 失敗したら、元の中身に戻す。
/// </summary>
DWORD
overwrite_file (const wchar_t *path, const bytes &contents)
{
  handle h (CreateFileW (path, GENERIC_READ | GENERIC_WRITE, FILE_SHARE_READ,
                         0, OPEN_EXISTING, 0, 0));
  if (!h.valid ())
    return GetLastError ();
  if (GetFileType (h) != FILE_TYPE_DISK)
    return ERROR_INVALID_NAME;
  bytes old;
  DWORD e = load_file (h, old);
  if (e)
    return e;
  e = store_file (h, old.size (), contents);
  if (e)
    store_file (h, old.size (), old);
  return e;
}

DWORD
create_file (const wchar_t *path, const bytes &contents)
{
  handle h (CreateFileW (path, GENERIC_READ | GENERIC_WRITE, FILE_SHARE_READ,
                         0, CREATE_NEW, FILE_ATTRIBUTE_NORMAL, 0));
  if (!h.valid ())
    return GetLastError ();
  DWORD e = store_file (h, 0, contents);
  if (e)
    {
      h.close ();
      DeleteFileW (path);
    }
  return e;
}

DWORD
read_file (const wchar_t *path, bytes &contents)
{
  handle h (CreateFileW (path, GENERIC_READ,
                         FILE_SHARE_READ | FILE_SHARE_WRITE | FILE_SHARE_DELETE,
                         0, OPEN_EXISTING, FILE_FLAG_SEQUENTIAL_SCAN, 0));
  if (!h.valid ())
    return GetLastError ();
  if (GetFileType (h) != FILE_TYPE_DISK)
    return ERROR_INVALID_NAME;
  return load_file (h, contents);
}

bool
separator_p (wchar_t c)
{
  return c == L'\\' || c == L'/';
}

/// <summary>
/// PATH が、ドライブか共有フォルダから始まる普通のファイルの名前なら true を返す。
/// デバイスと、: を含む名前 (代替データストリーム) は扱わない。
/// </summary>
bool
valid_path_p (const wchar_t *path)
{
  const wchar_t *rest;
  if (((path[0] >= L'A' && path[0] <= L'Z') || (path[0] >= L'a' && path[0] <= L'z'))
      && path[1] == L':' && separator_p (path[2]))
    rest = path + 3;
  else if (separator_p (path[0]) && separator_p (path[1])
           && path[2] && path[2] != L'.' && path[2] != L'?' && !separator_p (path[2]))
    rest = path + 2;
  else
    return false;
  return *rest && !wcspbrk (rest, L":*?\"<>|");
}

bool
elevated_p ()
{
  handle token;
  TOKEN_ELEVATION elevation;
  DWORD size;
  return (OpenProcessToken (GetCurrentProcess (), TOKEN_QUERY, &token)
          && GetTokenInformation (token, TokenElevation,
                                  &elevation, sizeof elevation, &size)
          && elevation.TokenIsElevated);
}

int
serve (const wchar_t *path)
{
  HANDLE out = GetStdHandle (STD_OUTPUT_HANDLE);
  input in (GetStdHandle (STD_INPUT_HANDLE));

  if (!valid_path_p (path))
    {
      reply (out, "NG", ERROR_INVALID_NAME);
      return 2;
    }
  if (!reply (out, "READY", elevated_p ()))
    return 2;

  bytes contents;
  char line[64];
  while (in.get_line (line, sizeof line))
    {
      DWORD e = 0;
      int create = !strncmp (line, "CREATE ", 7);
      if (!strcmp (line, "QUIT"))
        return 0;
      else if (!strcmp (line, "READ"))
        {
          bytes text;
          e = read_file (path, contents);
          if (!e && !append_base64 (text, contents.data (), contents.size ()))
            e = ERROR_NOT_ENOUGH_MEMORY;
          if (!e && !text.append (".\n", 2))
            e = ERROR_NOT_ENOUGH_MEMORY;
          if (!(e ? reply (out, "NG", e)
                : (reply (out, "OK", static_cast <DWORD> (contents.size ()))
                   && write_all (out, text.data (), text.size ()))))
            return 2;
        }
      else if (create || !strncmp (line, "WRITE ", 6))
        {
          DWORD size = strtoul (strchr (line, ' ') + 1, 0, 10);
          if (!read_contents (in, size, contents, e))
            return 2;
          if (!e)
            e = create ? create_file (path, contents) : overwrite_file (path, contents);
          if (!reply (out, e ? "NG" : "OK", e ? e : size))
            return 2;
        }
      else
        {
          // 続きを正しく読めないので、終わる
          reply (out, "NG", ERROR_INVALID_FUNCTION);
          return 2;
        }
    }
  return 0;
}

/// <summary>
/// S を 1 つの引数になるように囲んで、OUT に足す。S に " はない。
/// </summary>
bool
append_argument (bytes &out, const wchar_t *s)
{
  size_t l = wcslen (s);
  size_t backslashes = 0;
  while (backslashes < l && s[l - backslashes - 1] == L'\\')
    backslashes++;
  if (!out.append (reinterpret_cast <const char *> (L"\""), sizeof (wchar_t))
      || !out.append (reinterpret_cast <const char *> (s), l * sizeof (wchar_t)))
    return false;
  // 最後の \ は、" の前では 2 つにする
  while (backslashes--)
    if (!out.append (reinterpret_cast <const char *> (L"\\"), sizeof (wchar_t)))
      return false;
  return out.append (reinterpret_cast <const char *> (L"\" "), 2 * sizeof (wchar_t));
}

int
connect (const wchar_t *path)
{
  if (!valid_path_p (path))
    return 2;

  wchar_t sysdir[MAX_PATH], sudo[MAX_PATH + 32], self[32768];
  UINT l = GetSystemDirectoryW (sysdir, _countof (sysdir));
  if (!l || l >= _countof (sysdir))
    return 2;
  DWORD sl = GetModuleFileNameW (0, self, _countof (self));
  if (!sl || sl >= _countof (self))
    return 2;
  wcscpy_s (sudo, sysdir);
#ifndef _WIN64
  // 32bit 版からは、System32 が SysWOW64 に見える
  BOOL wow64;
  if (IsWow64Process (GetCurrentProcess (), &wow64) && wow64
      && GetWindowsDirectoryW (sudo, MAX_PATH))
    wcscat_s (sudo, L"\\Sysnative");
#endif
  wcscat_s (sudo, L"\\sudo.exe");

  bytes cmdline;
  if (!append_argument (cmdline, sudo)
      || !append_argument (cmdline, L"-D")
      || !append_argument (cmdline, sysdir)
      || !append_argument (cmdline, self)
      || !append_argument (cmdline, L"-sudo-serve")
      || !append_argument (cmdline, path)
      || !cmdline.append (reinterpret_cast <const char *> (L""), sizeof (wchar_t)))
    return 2;

  SECURITY_ATTRIBUTES sa = {sizeof sa, 0, 1};
  handle pipe_r, pipe_w;
  if (!CreatePipe (&pipe_r, &pipe_w, &sa, 0)
      || !SetHandleInformation (pipe_r, HANDLE_FLAG_INHERIT, 0))
    return 2;

  STARTUPINFOW si = {sizeof si};
  si.dwFlags = STARTF_USESTDHANDLES;
  si.hStdInput = GetStdHandle (STD_INPUT_HANDLE);
  si.hStdOutput = pipe_w;
  si.hStdError = pipe_w;
  handle process;
  {
    PROCESS_INFORMATION pi;
    if (!CreateProcessW (sudo, reinterpret_cast <wchar_t *> (cmdline.data ()),
                         0, 0, 1, CREATE_NO_WINDOW, 0, 0, &si, &pi))
      {
        reply (GetStdHandle (STD_OUTPUT_HANDLE), "NG", GetLastError ());
        return 2;
      }
    CloseHandle (pi.hThread);
    *&process = pi.hProcess;
  }
  // 相手だけが書き込めるようにして、相手が終わったことが分かるようにする
  pipe_w.close ();

  HANDLE out = GetStdHandle (STD_OUTPUT_HANDLE);
  char buf[65536];
  DWORD n;
  while (ReadFile (pipe_r, buf, sizeof buf, &n, 0))
    if (n && !write_all (out, buf, n))
      break;

  DWORD code = 2;
  if (WaitForSingleObject (process, 1000) == WAIT_OBJECT_0)
    GetExitCodeProcess (process, &code);
  return static_cast <int> (code);
}

} // namespace

bool
sudo_helper_main (int &code)
{
  int argc;
  wchar_t **argv = CommandLineToArgvW (GetCommandLineW (), &argc);
  if (!argv)
    return false;
  bool result = false;
  if (argc == 3)
    {
      result = true;
      if (!wcscmp (argv[1], L"-sudo-connect"))
        code = connect (argv[2]);
      else if (!wcscmp (argv[1], L"-sudo-serve"))
        code = serve (argv[2]);
      else
        result = false;
    }
  LocalFree (argv);
  return result;
}
