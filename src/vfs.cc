#include "stdafx.h"
#include "ed.h"
#include "dyn-handle.h"
#include "vwin32.h"
#include "path-escape.h"

// ---- char のパスと UTF-16 の変換 (形式は vfs.h を参照) ----

char *
path_w2s (char *b, const Char *s, size_t l)
{
  for (const Char *const se = s + l; s < se; s++)
    {
      Char c = *s;
      if (SBCP (c))
        *b++ = char (c);
      else if (s + 1 < se && char_pair_p (c, s[1]))
        {
          ucs4_t wc = char_pair_to_ucs4 (c, s[1]);
          if (wc < 0x10000)
            b = path_put_utf16 (b, WCHAR (wc));
          else
            b = path_put_escape (path_put_escape (b, c), s[1]);
          s++;
        }
      else if (code_charset (c) == ccs_cp932)
        {
          u_char d[2] = {u_char (c >> 8), u_char (c)};
          if (SJISP (d[0]) && d[1] && path_escape_value (d) < 0)
            {
              *b++ = char (d[0]);
              *b++ = char (d[1]);
            }
          else
            *b++ = '?';
        }
      else
        {
          ucs2_t wc = i2w (c);
          if (wc == ucs2_t (-1))
            b = c >= CCS_UTF16_SURROGATE_HIGH_MIN && c <= CCS_UTF16_SURROGATE_LOW_MAX
                  ? path_put_escape (b, c) : (*b = '?', b + 1);
          else
            b = path_put_utf16 (b, wc);
        }
    }
  *b = 0;
  return b;
}

Char *
path_s2w (Char *b, const char *string)
{
  const u_char *s = reinterpret_cast <const u_char *> (string);
  while (*s)
    {
      int wc = path_escaped_code (s);
      if (wc >= 0)
        {
          s += 4;
          Char c = w2i (ucs2_t (wc));
          // ASCII になると、別の名前やパスの区切りになってしまう
          if (c == Char (-1) || c < 0x80)
            {
              *b++ = utf16_ucs2_to_undef_pair_high (ucs2_t (wc));
              *b++ = utf16_ucs2_to_undef_pair_low (ucs2_t (wc));
            }
          else
            *b++ = c;
        }
      else if (SJISP (*s) && s[1])
        {
          *b++ = (*s << 8) | s[1];
          s += 2;
        }
      else
        *b++ = *s++;
    }
  return b;
}

int
path_to_utf16 (WCHAR *b, const char *string)
{
  WCHAR *const b0 = b;
  const u_char *s = reinterpret_cast <const u_char *> (string);
  while (*s)
    if (*s < 0x80)
      *b++ = *s++;
    else
      {
        int wc = path_escaped_code (s);
        if (wc >= 0)
          {
            *b++ = WCHAR (wc);
            s += 4;
          }
        else
          {
            int n = SJISP (*s) && s[1] ? 2 : 1;
            if (!MultiByteToWideChar (932, 0, reinterpret_cast <const char *> (s), n, b, 1))
              *b = '?';
            b++;
            s += n;
          }
      }
  *b = 0;
  return b - b0;
}

int
path_from_utf16 (char *b, size_t size, const WCHAR *w)
{
  char *const b0 = b, *const be = b + size;
  for (; *w; w++)
    {
      char c[4];
      size_t n = path_put_utf16 (c, *w) - c;
      if (b + n >= be)
        {
          if (size)
            *b0 = 0;
          return 0;
        }
      memcpy (b, c, n);
      b += n;
    }
  *b = 0;
  return b - b0;
}

int
path_escaped_p (const char *string)
{
  for (const u_char *s = reinterpret_cast <const u_char *> (string); *s;)
    {
      if (path_escaped_code (s) >= 0)
        return 1;
      s += SJISP (*s) && s[1] ? 2 : 1;
    }
  return 0;
}

WCHAR *
wide_path::alloc (size_t l)
{
  return l <= _countof (wp_buf) ? wp_buf : static_cast <WCHAR *> (xmalloc (l * sizeof (WCHAR)));
}

void
wide_path::release ()
{
  if (wp_path != wp_buf && wp_path)
    xfree (wp_path);
}

wide_path::wide_path (const char *path, int long_path)
     : wp_path (0)
{
  if (!path)
    return;
  wp_path = alloc (strlen (path) + 1);
  int l = path_to_utf16 (wp_path, path);
  for (WCHAR *p = wp_path; *p; p++)
    if (*p == '/')
      *p = '\\';
  if (l < long_path
      || !wcsncmp (wp_path, L"\\\\?\\", 4) || !wcsncmp (wp_path, L"\\\\.\\", 4))
    return;

  // \\?\ を付けると . や .. が使えなくなるので、絶対パスにしてから付ける
  DWORD size = ::GetFullPathNameW (wp_path, 0, 0, 0);
  if (!size)
    return;
  const int prefix = 8;                     // \\?\UNC\ の長さ
  WCHAR *full = static_cast <WCHAR *> (xmalloc ((size + prefix) * sizeof (WCHAR)));
  DWORD n = ::GetFullPathNameW (wp_path, size, full + prefix, 0);
  WCHAR *p = full + prefix;
  if (!n || n >= size || !wcsncmp (p, L"\\\\?\\", 4) || !wcsncmp (p, L"\\\\.\\", 4))
    {
      xfree (full);
      return;
    }
  if (p[0] == '\\' && p[1] == '\\')
    {
      p -= 6;
      memcpy (p, L"\\\\?\\UNC\\", 8 * sizeof (WCHAR));
    }
  else
    {
      p -= 4;
      memcpy (p, L"\\\\?\\", 4 * sizeof (WCHAR));
    }
  memmove (full, p, (wcslen (p) + 1) * sizeof (WCHAR));
  release ();
  wp_path = full;
}

// UTF-16 で返す API の結果を、ANSI 版と同じ約束 (足りなければ必要な大きさを返す) で返す
static DWORD
store_path (const WCHAR *w, LPSTR buf, DWORD size)
{
  int l = path_from_utf16 (buf, size, w);
  return l || !*w ? l : DWORD (wcslen (w) * 4 + 1);
}

// ---- WINFS ----

class NetPassDlg
{
  HWND hwnd;
public:
  char username[256];
  char passwd[256];
  const char *remote;

private:
  static INT_PTR CALLBACK netpass_dlgproc (HWND, UINT, WPARAM, LPARAM);
  BOOL dlgproc (UINT, WPARAM, LPARAM);
  void do_command (int, int);
  void init_dialog ();

public:
  NetPassDlg (const char *);
  int do_modal ();
};

NetPassDlg::NetPassDlg (const char *r)
     : remote (r)
{
  *username = 0;
  *passwd = 0;
}

void
NetPassDlg::do_command (int id, int code)
{
  switch (id)
    {
    case IDOK:
      GetDlgItemText (hwnd, IDC_USERNAME, username, sizeof username);
      GetDlgItemText (hwnd, IDC_PASSWD, passwd, sizeof passwd);
      /* fall thru... */
    case IDCANCEL:
      EndDialog (hwnd, id);
      break;
    }
}

void
NetPassDlg::init_dialog ()
{
  center_window (hwnd);
  set_window_icon (hwnd);
  SetDlgItemText (hwnd, IDC_SHARE_NAME, remote);
}

BOOL
NetPassDlg::dlgproc (UINT msg, WPARAM wparam, LPARAM lparam)
{
  switch (msg)
    {
    case WM_INITDIALOG:
      init_dialog ();
      return 1;

    case WM_COMMAND:
      do_command (LOWORD (wparam), HIWORD (wparam));
      return 1;

    default:
      return 0;
    }
}

INT_PTR CALLBACK
NetPassDlg::netpass_dlgproc (HWND hwnd, UINT msg, WPARAM wparam, LPARAM lparam)
{
  NetPassDlg *p;
  if (msg == WM_INITDIALOG)
    {
      p = (NetPassDlg *)lparam;
      SetWindowLongPtr (hwnd, DWLP_USER, lparam);
      p->hwnd = hwnd;
    }
  else
    {
      p = (NetPassDlg *)GetWindowLongPtr (hwnd, DWLP_USER);
      if (!p)
        return 0;
    }
  return p->dlgproc (msg, wparam, lparam);
}

int
NetPassDlg::do_modal ()
{
  return DialogBoxParam (app.hinst, MAKEINTRESOURCE (IDD_NETPASSWD),
                         get_active_window (), netpass_dlgproc, LPARAM (this)) == IDOK;
}

#define WINFS_CALL1(TYPE, FAILED, PATH, FN) \
  WINFS_CALL (TYPE, FAILED, askpass (PATH), FN)
#define WINFS_CALL2(TYPE, FAILED, PATH1, PATH2, FN) \
  WINFS_CALL (TYPE, FAILED, askpass (PATH1, PATH2), FN)
#define WINFS_CALL(TYPE, FAILED, ASKPASS, FN) \
  { TYPE r = ::FN; \
    if (r == (FAILED) && ASKPASS) \
      r = ::FN; \
    return r; }

#define WINFS_MAPSL(PATH) \
  { char *__path = (char *)alloca (strlen (PATH) + 1); \
    strcpy (__path, (PATH)); \
    map_sl_to_backsl (__path); \
    (PATH) = __path; }

static const char *
skip_share (const char *path, int noshare_ok)
{
  const char *p = path;
  if ((*p != '/' && *p != '\\')
      || (p[1] != '/' && p[1] != '\\'))
    return 0;
  p = find_slash (p + 2);
  if (p)
    {
      const char *e = find_slash (p + 1);
      return e ? e : p + strlen (p);
    }
  return noshare_ok ? path + strlen (path) : 0;
}

static int
try_connect (char *remote, int e)
{
  NETRESOURCE nr;
  nr.dwType = RESOURCETYPE_DISK;
  nr.lpLocalName = 0;
  nr.lpRemoteName = remote;
  nr.lpProvider = 0;

  if (e == ERROR_ACCESS_DENIED
      && WNetAddConnection2 (&nr, 0, 0, 0) == NO_ERROR)
    return 1;

  while (1)
    {
      NetPassDlg d (remote);
      if (!d.do_modal ())
        return 0;

      switch (WNetAddConnection2 (&nr, d.passwd, d.username, 0))
        {
        case NO_ERROR:
          return 1;

        case ERROR_INVALID_PASSWORD:
        case ERROR_LOGON_FAILURE:
        case ERROR_ACCESS_DENIED:
          break;

        default:
          return 0;
        }
    }
}

static int
askpass1 (const char *path, int noshare_ok)
{
  if (!path)
    return 0;

  int e = GetLastError ();
  switch (e)
    {
    default:
      return 0;

    case ERROR_ACCESS_DENIED:
    case ERROR_INVALID_PASSWORD:
    case ERROR_LOGON_FAILURE:
      break;
    }

  const char *root = skip_share (path, noshare_ok);
  if (!root)
    return 0;
  int l = root - path;
  char *remote = (char *)alloca (l + 1);
  memcpy (remote, path, l);
  remote[l] = 0;
  map_sl_to_backsl (remote);
  if (!_stricmp (WINFS::wfs_share_cache, remote))
    return 0;
  if (try_connect (remote, e))
    {
      *WINFS::wfs_share_cache = 0;
      return 1;
    }
  strcpy (WINFS::wfs_share_cache, remote);
  SetLastError (e);
  return 0;
}

static inline int
askpass (const char *path)
{
  return askpass1 (path, 0);
}

static inline int
askpass_noshare (const char *path)
{
  return askpass1 (path, 1);
}

static inline int
askpass (const char *path1, const char *path2)
{
  return askpass1 (path1, 0) || askpass1 (path2, 0);
}

char WINFS::wfs_share_cache[MAX_PATH * 2];

const WINFS::GETDISKFREESPACEEX WINFS::GetDiskFreeSpaceEx =
  (WINFS::GETDISKFREESPACEEX)GetProcAddress (GetModuleHandle ("KERNEL32"),
                                             "GetDiskFreeSpaceExW");

BOOL WINAPI
WINFS::CreateDirectory (LPCSTR lpPathName, LPSECURITY_ATTRIBUTES lpSecurityAttributes)
{
  wide_path w (lpPathName);
  WINFS_CALL1 (BOOL, FALSE, lpPathName, CreateDirectoryW (w, lpSecurityAttributes));
}

HANDLE WINAPI
WINFS::CreateFile (LPCSTR lpFileName, DWORD dwDesiredAccess, DWORD dwShareMode,
                   LPSECURITY_ATTRIBUTES lpSecurityAttributes, DWORD dwCreationDisposition,
                   DWORD dwFlagsAndAttributes, HANDLE hTemplateFile)
{
  wide_path w (lpFileName);
  // CreateFileW は、末尾が \ だと調べずに ERROR_PATH_NOT_FOUND にする。C:/ などを開いたときの
  // エラーが変わらないように、末尾の / は元のまま渡す
  size_t l = wcslen (w);
  if (l && lpFileName[strlen (lpFileName) - 1] == '/' && wcsncmp (w, L"\\\\?\\", 4))
    w.str ()[l - 1] = '/';
  HANDLE r = ::CreateFileW (w, dwDesiredAccess, dwShareMode, lpSecurityAttributes,
                           dwCreationDisposition, dwFlagsAndAttributes, hTemplateFile);
  if (r != INVALID_HANDLE_VALUE)
    return r;
  if (!sysdep.WinNTp () || !(dwFlagsAndAttributes & FILE_FLAG_BACKUP_SEMANTICS))
    {
      int e = GetLastError ();
      if (e == ERROR_ACCESS_DENIED)
        {
          DWORD a = ::GetFileAttributesW (w);
          SetLastError (e);
          if (a != -1 && a & FILE_ATTRIBUTE_DIRECTORY)
            return r;
          // 隠しファイルやシステムファイルは、同じ属性を指定しないと CREATE_ALWAYS で
          // 上書きできない。属性はそのまま残る
          const DWORD hs = FILE_ATTRIBUTE_HIDDEN | FILE_ATTRIBUTE_SYSTEM;
          if (a != -1 && dwCreationDisposition == CREATE_ALWAYS
              && (a & hs) != (dwFlagsAndAttributes & hs))
            {
              r = ::CreateFileW (w, dwDesiredAccess, dwShareMode,
                                lpSecurityAttributes, dwCreationDisposition,
                                dwFlagsAndAttributes | (a & hs), hTemplateFile);
              if (r != INVALID_HANDLE_VALUE)
                return r;
              SetLastError (e);
            }
        }
    }
  if (askpass (lpFileName))
    r = ::CreateFileW (w, dwDesiredAccess, dwShareMode, lpSecurityAttributes,
                      dwCreationDisposition, dwFlagsAndAttributes, hTemplateFile);
  return r;
}

BOOL WINAPI
WINFS::DeleteFile (LPCSTR lpFileName)
{
  wide_path w (lpFileName);
  WINFS_CALL1 (BOOL, FALSE, lpFileName, DeleteFileW (w));
}

static void
store_find_data (winfs_find_data &fd, const WIN32_FIND_DATAW &w)
{
  fd.dwFileAttributes = w.dwFileAttributes;
  fd.ftCreationTime = w.ftCreationTime;
  fd.ftLastAccessTime = w.ftLastAccessTime;
  fd.ftLastWriteTime = w.ftLastWriteTime;
  fd.nFileSizeHigh = w.nFileSizeHigh;
  fd.nFileSizeLow = w.nFileSizeLow;
  fd.dwReparseTag = (w.dwFileAttributes & FILE_ATTRIBUTE_REPARSE_POINT
                     ? w.dwReserved0 : 0);
  path_from_utf16 (fd.cFileName, MAX_PATH * 4 + 1, w.cFileName);
  path_from_utf16 (fd.cAlternateFileName, sizeof fd.cAlternateFileName, w.cAlternateFileName);
}

HANDLE WINAPI
WINFS::FindFirstFile (LPCSTR lpFileName, winfs_find_data *fd)
{
  wide_path w (lpFileName);
  WIN32_FIND_DATAW wfd;
  HANDLE h = ::FindFirstFileW (w, &wfd);
  if (h == INVALID_HANDLE_VALUE && askpass (lpFileName))
    h = ::FindFirstFileW (w, &wfd);
  if (h != INVALID_HANDLE_VALUE)
    store_find_data (*fd, wfd);
  return h;
}

BOOL WINAPI
WINFS::FindNextFile (HANDLE hFindFile, winfs_find_data *fd)
{
  WIN32_FIND_DATAW wfd;
  *wfd.cFileName = 0;
  if (!::FindNextFileW (hFindFile, &wfd)
      && (GetLastError () != ERROR_MORE_DATA || !*wfd.cFileName))
    return 0;
  store_find_data (*fd, wfd);
  return 1;
}

static BOOL WINAPI
GetDiskFreeSpaceFAT32 (LPCSTR lpRootPathName, LPDWORD lpSectorsPerCluster,
                       LPDWORD lpBytesPerSector, LPDWORD lpNumberOfFreeClusters,
                       LPDWORD lpTotalNumberOfClusters)
{
  char buf[PATH_MAX + 1];
  if (!lpRootPathName)
    {
      if (!WINFS::GetCurrentDirectory (sizeof buf, buf))
        return 0;
      lpRootPathName = root_path_name (buf, buf);
    }

  dyn_handle hvwin32 (CreateFile ("\\\\.\\vwin32", 0, 0, 0, 0,
                                  FILE_FLAG_DELETE_ON_CLOSE, 0));
  if (!hvwin32.valid ())
    return 0;

  ExtGetDskFreSpcStruc dfs = {0};
  DIOC_REGISTERS regs = {0};
  regs.reg_EAX = 0x7303;
  regs.reg_ECX = sizeof dfs;
  regs.reg_EDX = DWORD (pointer_t (lpRootPathName));
  regs.reg_EDI = DWORD (pointer_t (&dfs));

  DWORD nbytes;
  if (!DeviceIoControl (hvwin32, VWIN32_DIOC_DOS_DRIVEINFO,
                        &regs, sizeof regs, &regs, sizeof regs,
                        &nbytes, 0)
      || regs.reg_Flags & X86_CARRY_FLAG)
    return 0;

  *lpSectorsPerCluster = dfs.SectorsPerCluster;
  *lpBytesPerSector = dfs.BytesPerSector;
  *lpNumberOfFreeClusters = dfs.AvailableClusters;
  *lpTotalNumberOfClusters = dfs.TotalClusters;

  return 1;
}

BOOL WINAPI
WINFS::GetDiskFreeSpace (LPCSTR lpRootPathName, LPDWORD lpSectorsPerCluster,
                         LPDWORD lpBytesPerSector, LPDWORD lpNumberOfFreeClusters,
                         LPDWORD lpTotalNumberOfClusters)
{
  wide_path w (lpRootPathName);
  BOOL r = ::GetDiskFreeSpaceW (w, lpSectorsPerCluster, lpBytesPerSector,
                               lpNumberOfFreeClusters, lpTotalNumberOfClusters);
  if (!r)
    {
      if (GetLastError () == ERROR_NOT_SUPPORTED)
        {
          *lpSectorsPerCluster = 1;
          *lpBytesPerSector = 4096;
        }
      else
        {
          if (!askpass (lpRootPathName))
            return 0;
          r = ::GetDiskFreeSpaceW (w, lpSectorsPerCluster, lpBytesPerSector,
                                  lpNumberOfFreeClusters, lpTotalNumberOfClusters);
          if (!r)
            return 0;
        }
    }

  if (GetDiskFreeSpaceEx)
    {
      if (!sysdep.WinNTp ()
          && GetDiskFreeSpaceFAT32 (lpRootPathName, lpSectorsPerCluster,
                                    lpBytesPerSector, lpNumberOfFreeClusters,
                                    lpTotalNumberOfClusters))
        return 1;

      uint64_t FreeBytesAvailableToCaller;
      uint64_t TotalNumberOfBytes;
      uint64_t TotalNumberOfFreeBytes;
      if (GetDiskFreeSpaceEx (w,
                              (PULARGE_INTEGER)&FreeBytesAvailableToCaller,
                              (PULARGE_INTEGER)&TotalNumberOfBytes,
                              (PULARGE_INTEGER)&TotalNumberOfFreeBytes))
        {
          DWORD blk = *lpSectorsPerCluster * *lpBytesPerSector;
          if (!blk)
            blk = 512;
          *lpTotalNumberOfClusters = DWORD (TotalNumberOfBytes / blk);
          *lpNumberOfFreeClusters = DWORD (TotalNumberOfFreeBytes / blk);
          r = 1;
        }
    }

  return r;
}

DWORD WINAPI
WINFS::internal_GetFileAttributes (LPCSTR lpFileName)
{
  wide_path w (lpFileName);
  WINFS_CALL1 (DWORD, -1, lpFileName, GetFileAttributesW (w));
}

DWORD WINAPI
WINFS::GetFileAttributes (LPCSTR lpFileName)
{
  DWORD attr = internal_GetFileAttributes (lpFileName);
  if (attr == DWORD (-1) && GetLastError () != ERROR_INVALID_NAME)
    {
      winfs_find_data fd;
      if (get_file_data (lpFileName, fd))
        attr = fd.dwFileAttributes;
    }
  return attr;
}

UINT WINAPI
WINFS::GetTempFileName (LPCSTR lpPathName, LPCSTR lpPrefixString, UINT uUnique, LPSTR lpTempFileName)
{
  wide_path w (lpPathName), wprefix (lpPrefixString);
  // 長いパスには使えないので、同じような名前を自分で作る
  WCHAR name[MAX_PATH];
  if (wcslen (w) < MAX_PATH - 14)
    {
      UINT r = ::GetTempFileNameW (w, wprefix, uUnique, name);
      if (!r && askpass (lpPathName))
        r = ::GetTempFileNameW (w, wprefix, uUnique, name);
      if (r)
        store_path (name, lpTempFileName, PATH_MAX + 1);
      return r;
    }

  if (strlen (lpPathName) + strlen (lpPrefixString) + 10 > PATH_MAX)
    {
      SetLastError (ERROR_FILENAME_EXCED_RANGE);
      return 0;
    }
  char *e = stpcpy (lpTempFileName, lpPathName);
  if (e > lpTempFileName && !dir_separator_p (e[-1]))
    *e++ = '\\';
  UINT u = uUnique ? uUnique & 0xffff : GetTickCount () & 0xffff;
  for (int i = 0; i < 0x10000; i++, u = (u + 1) & 0xffff)
    {
      if (!u)
        continue;
      sprintf (e, "%.3s%X.tmp", lpPrefixString, u);
      if (uUnique)
        return u;
      HANDLE h = CreateFile (lpTempFileName, GENERIC_WRITE, 0, 0, CREATE_NEW,
                             FILE_ATTRIBUTE_NORMAL, 0);
      if (h != INVALID_HANDLE_VALUE)
        {
          CloseHandle (h);
          return u;
        }
      int error = GetLastError ();
      if (error != ERROR_FILE_EXISTS && error != ERROR_ALREADY_EXISTS)
        return 0;
    }
  return 0;
}

BOOL WINAPI
WINFS::GetVolumeInformation (LPCSTR lpRootPathName, LPSTR lpVolumeNameBuffer,
                             DWORD nVolumeNameSize, LPDWORD lpVolumeSerialNumber,
                             LPDWORD lpMaximumComponentLength, LPDWORD lpFileSystemFlags,
                             LPSTR lpFileSystemNameBuffer, DWORD nFileSystemNameSize)
{
  // 名前を使うところはない (Shift_JIS で表せないボリュームの名前もありうる)
  wide_path w (lpRootPathName);
  WCHAR name[MAX_PATH + 1], fsname[MAX_PATH + 1];
  BOOL r = ::GetVolumeInformationW (w, name, _countof (name), lpVolumeSerialNumber,
                                    lpMaximumComponentLength, lpFileSystemFlags,
                                    fsname, _countof (fsname));
  if (!r && askpass (lpRootPathName))
    r = ::GetVolumeInformationW (w, name, _countof (name), lpVolumeSerialNumber,
                                 lpMaximumComponentLength, lpFileSystemFlags,
                                 fsname, _countof (fsname));
  if (r && lpVolumeNameBuffer)
    path_from_utf16 (lpVolumeNameBuffer, nVolumeNameSize, name);
  if (r && lpFileSystemNameBuffer)
    path_from_utf16 (lpFileSystemNameBuffer, nFileSystemNameSize, fsname);
  return r;
}

/// <summary>
/// Loads a DLL given by name only from the directory of xyzzy.exe, the
/// system directory, the Windows directory and the directories in PATH,
/// in this order.
/// </summary>
/// <remarks>
/// This is the order that LoadLibrary searches in xyzzy (the current
/// directory is excluded by SetDllDirectory ("") in init_app).  Some DLLs
/// (e.g. 7-zip32.dll / 7-zip64.dll based on 7-Zip 16 or later) call
/// SetDefaultDllDirectories (LOAD_LIBRARY_SEARCH_SYSTEM32) whenever they
/// run a command, and after that LoadLibrary searches only the system
/// directory for the whole process.  This keeps DLLs in the other
/// directories loadable.
/// </remarks>
/// <param name="name">The file name of the DLL, without a directory.</param>
/// <returns>The module handle, or NULL if the DLL is not found.</returns>
static HMODULE
load_library_from_legacy_path (LPCSTR name)
{
  if (!*name || find_slash (name) || strchr (name, ':'))
    return 0;

  char file[PATH_MAX + 1];
  size_t l = strlen (name);
  if (l + 5 > sizeof file)
    return 0;
  strcpy (file, name);
  if (file[l - 1] == '.')
    file[l - 1] = 0;
  else if (!strchr (file, '.'))
    strcat (file, ".dll");

  DWORD pathl = GetEnvironmentVariable ("PATH", 0, 0);
  char *path_env = static_cast <char *> (alloca (pathl + 1));
  if (!pathl || GetEnvironmentVariable ("PATH", path_env, pathl) >= pathl)
    *path_env = 0;

  char exe_dir[PATH_MAX + 1], sys_dir[PATH_MAX + 1], win_dir[PATH_MAX + 1];
  DWORD n = WINFS::GetModuleFileName (0, exe_dir, sizeof exe_dir);
  if (!n || n >= sizeof exe_dir)
    *exe_dir = 0;
  else
    {
      char *sl = jrindex (exe_dir, '\\');
      if (sl)
        *sl = 0;
    }
  n = WINFS::GetSystemDirectory (sys_dir, sizeof sys_dir);
  if (!n || n >= sizeof sys_dir)
    *sys_dir = 0;
  n = WINFS::GetWindowsDirectory (win_dir, sizeof win_dir);
  if (!n || n >= sizeof win_dir)
    *win_dir = 0;

  const char *fixed[] = {exe_dir, sys_dir, win_dir};
  const char *p = path_env;
  for (int i = 0;; i++)
    {
      char dir[PATH_MAX + 1];
      if (i < static_cast <int> (_countof (fixed)))
        {
          if (strlen (fixed[i]) >= sizeof dir)
            continue;
          strcpy (dir, fixed[i]);
        }
      else
        {
          if (!*p)
            break;
          const char *e = strchr (p, ';');
          if (!e)
            e = p + strlen (p);
          const char *b = p;
          p = *e ? e + 1 : e;
          if (*b == '"' && e - b >= 2 && e[-1] == '"')
            {
              b++;
              e--;
            }
          if (e - b >= static_cast <ptrdiff_t> (sizeof dir))
            continue;
          memcpy (dir, b, e - b);
          dir[e - b] = 0;
        }
      if (!*dir)
        continue;

      char full[PATH_MAX * 2 + 2];
      if (strlen (dir) + 1 + strlen (file) >= sizeof full)
        continue;
      strcpy (full, dir);
      const char *last = jrindex (full, '\\');
      if (!last || last[1])
        strcat (full, "\\");
      strcat (full, file);
      DWORD a = GetFileAttributesW (wide_path (full));
      if (a == INVALID_FILE_ATTRIBUTES || a & FILE_ATTRIBUTE_DIRECTORY)
        continue;
      HMODULE h = LoadLibraryExW (wide_path (full), 0, LOAD_WITH_ALTERED_SEARCH_PATH);
      if (h)
        return h;
    }
  return 0;
}

HMODULE WINAPI
WINFS::LoadLibrary (LPCSTR lpLibFileName)
{
  // 260 文字を超えるパスは、そのままではフォルダのある DLL として扱われない
  wide_path w (lpLibFileName);
  HMODULE h = ::LoadLibraryW (w);
  if (!h && askpass (lpLibFileName))
    h = ::LoadLibraryW (w);
  if (!h && GetLastError () == ERROR_MOD_NOT_FOUND)
    {
      h = load_library_from_legacy_path (lpLibFileName);
      if (!h)
        SetLastError (ERROR_MOD_NOT_FOUND);
    }
  return h;
}

static BOOL
move_file (LPCSTR lpExistingFileName, LPCSTR lpNewFileName)
{
  wide_path from (lpExistingFileName), to (lpNewFileName);
  WINFS_CALL2 (BOOL, FALSE, lpExistingFileName, lpNewFileName, MoveFileW (from, to));
}

BOOL WINAPI
WINFS::CopyFile (LPCSTR from, LPCSTR to, BOOL fail_if_exists)
{
  return ::CopyFileW (wide_path (from), wide_path (to), fail_if_exists);
}

BOOL WINAPI
WINFS::MoveFile (LPCSTR lpExistingFileName, LPCSTR lpNewFileName)
{
  for (int retry = 0;; retry++)
    {
      if (move_file (lpExistingFileName, lpNewFileName))
        return 1;
      if (retry >= 3)
        return 0;
      Sleep (50);
    }
}

BOOL WINAPI
WINFS::RemoveDirectory (LPCSTR lpPathName)
{
  wide_path w (lpPathName);
  WINFS_CALL1 (BOOL, FALSE, lpPathName, RemoveDirectoryW (w));
}

BOOL WINAPI
WINFS::SetFileAttributes (LPCSTR lpFileName, DWORD dwFileAttributes)
{
  wide_path w (lpFileName);
  WINFS_CALL1 (BOOL, FALSE, lpFileName, SetFileAttributesW (w, dwFileAttributes));
}

DWORD WINAPI
WINFS::internal_GetFullPathName (LPCSTR lpFileName, DWORD nBufferLength,
                                 LPSTR lpBuffer, LPSTR *lpFilePart)
{
  wide_path w (lpFileName, INT_MAX);
  DWORD size = ::GetFullPathNameW (w, 0, 0, 0);
  if (!size && askpass (lpFileName))
    size = ::GetFullPathNameW (w, 0, 0, 0);
  if (!size)
    return 0;
  WCHAR *full = static_cast <WCHAR *> (alloca (size * sizeof (WCHAR)));
  DWORD n = ::GetFullPathNameW (w, size, full, 0);
  if (!n || n >= size)
    return 0;
  DWORD l = store_path (full, lpBuffer, nBufferLength);
  if (lpFilePart && l < nBufferLength)
    {
      char *sl = jrindex (lpBuffer, '\\');
      *lpFilePart = sl ? (sl[1] ? sl + 1 : 0) : lpBuffer;
    }
  return l;
}

BOOL WINAPI
WINFS::SetCurrentDirectory (LPCSTR lpPathName)
{
  wide_path w (lpPathName, INT_MAX);
  if (wcslen (w) >= MAX_PATH - 2)
    {
      // 長いディレクトリには移れないので、短い名前 (8.3 形式) があれば使う
      wide_path wl (lpPathName);
      WCHAR s[MAX_PATH + 8];
      DWORD l = ::GetShortPathNameW (wl, s, _countof (s));
      if (l && l < _countof (s))
        {
          const WCHAR *p = s;
          if (!wcsncmp (p, L"\\\\?\\", 4) && wcsncmp (p, L"\\\\?\\UNC\\", 8))
            p += 4;
          if (wcslen (p) < MAX_PATH - 2)
            return ::SetCurrentDirectoryW (p);
        }
    }
  WINFS_CALL1 (BOOL, FALSE, lpPathName, SetCurrentDirectoryW (w));
}

DWORD WINAPI
WINFS::GetCurrentDirectory (DWORD size, LPSTR buf)
{
  WCHAR w[MAX_PATH + 1];
  DWORD l = ::GetCurrentDirectoryW (_countof (w), w);
  return l && l < _countof (w) ? store_path (w, buf, size) : 0;
}

DWORD WINAPI
WINFS::GetModuleFileName (HMODULE h, LPSTR buf, DWORD size)
{
  WCHAR *w = static_cast <WCHAR *> (alloca (PATH_MAX * sizeof (WCHAR)));
  DWORD l = ::GetModuleFileNameW (h, w, PATH_MAX);
  return l && l < PATH_MAX ? store_path (w, buf, size) : 0;
}

DWORD WINAPI
WINFS::GetTempPath (DWORD size, LPSTR buf)
{
  WCHAR w[MAX_PATH + 2];
  DWORD l = ::GetTempPathW (_countof (w), w);
  return l && l < _countof (w) ? store_path (w, buf, size) : 0;
}

UINT WINAPI
WINFS::GetWindowsDirectory (LPSTR buf, UINT size)
{
  WCHAR w[MAX_PATH + 1];
  UINT l = ::GetWindowsDirectoryW (w, _countof (w));
  return l && l < _countof (w) ? store_path (w, buf, size) : 0;
}

UINT WINAPI
WINFS::GetSystemDirectory (LPSTR buf, UINT size)
{
  WCHAR w[MAX_PATH + 1];
  UINT l = ::GetSystemDirectoryW (w, _countof (w));
  return l && l < _countof (w) ? store_path (w, buf, size) : 0;
}

DWORD WINAPI
WINFS::GetShortPathName (LPCSTR path, LPSTR buf, DWORD size)
{
  wide_path w (path);
  DWORD l = ::GetShortPathNameW (w, 0, 0);
  if (!l)
    return 0;
  WCHAR *s = static_cast <WCHAR *> (alloca (l * sizeof (WCHAR)));
  DWORD n = ::GetShortPathNameW (w, s, l);
  if (!n || n >= l)
    return 0;
  if (!wcsncmp (s, L"\\\\?\\UNC\\", 8))
    {
      s += 6;
      *s = '\\';
    }
  else if (!wcsncmp (s, L"\\\\?\\", 4))
    s += 4;
  return store_path (s, buf, size);
}

const char *
WINFS::ansi_path (const char *path, char (&buf)[MAX_PATH])
{
  if (!path_escaped_p (path) && strlen (path) < MAX_PATH)
    return path;
  DWORD l = GetShortPathName (path, buf, sizeof buf);
  return l && l < sizeof buf && !path_escaped_p (buf) ? buf : path;
}

UINT WINAPI
WINFS::DragQueryFile (HDROP hdrop, UINT i, LPSTR buf, UINT size)
{
  UINT l = ::DragQueryFileW (hdrop, i, 0, 0);
  if (i == UINT (-1) || !buf)
    return l;
  WCHAR *w = static_cast <WCHAR *> (alloca ((l + 1) * sizeof (WCHAR)));
  *w = 0;
  ::DragQueryFileW (hdrop, i, w, l + 1);
  return store_path (w, buf, size);
}

// 0 で区切り、最後に 0 が 2 つあるパスのリストを変換する
static WCHAR *
wide_path_list (const char *s)
{
  if (!s)
    return 0;
  const char *e = s;
  while (*e)
    e += strlen (e) + 1;
  WCHAR *w = static_cast <WCHAR *> (xmalloc ((e - s + 2) * sizeof (WCHAR))), *b = w;
  for (; *s; s += strlen (s) + 1)
    b += path_to_utf16 (b, s) + 1;
  *b = 0;
  if (b == w)
    b[1] = 0;
  return w;
}

int WINAPI
WINFS::SHFileOperation (LPSHFILEOPSTRUCT fs)
{
  SHFILEOPSTRUCTW w = {0};
  w.hwnd = fs->hwnd;
  w.wFunc = fs->wFunc;
  w.fFlags = fs->fFlags;
  WCHAR *from = wide_path_list (fs->pFrom), *to = wide_path_list (fs->pTo);
  w.pFrom = from;
  w.pTo = to;
  int r = ::SHFileOperationW (&w);
  fs->fAnyOperationsAborted = w.fAnyOperationsAborted;
  xfree (from);
  xfree (to);
  return r;
}

FILE *
WINFS::open_file (LPCSTR path, LPCSTR mode, int share)
{
  WCHAR m[16];
  size_t i;
  for (i = 0; mode[i] && i < _countof (m) - 1; i++)
    m[i] = mode[i];
  m[i] = 0;
  return _wfsopen (wide_path (path), m, share);
}

DWORD WINAPI
WINFS::GetFullPathName (LPCSTR path, DWORD size, LPSTR buf, LPSTR *name)
{
  DWORD l = internal_GetFullPathName (path, size, buf, name);
  if (!l || l >= size)
    return l;
  if (!dir_separator_p (*path) || !dir_separator_p (path[1]))
    return l;
  if (alpha_char_p (*buf & 0xff) && buf[1] == ':'
      && dir_separator_p (buf[2]) && dir_separator_p (buf[3]))
    {
      strcpy (buf, buf + 2);
      l -= 2;
      if (name && *name >= buf + 2)
        *name -= 2;
    }
  return l;
}

DWORD WINAPI
WINFS::WNetOpenEnum (DWORD dwScope, DWORD dwType, DWORD dwUsage,
                     LPNETRESOURCE lpNetResource, LPHANDLE lphEnum)
{
  if (!lpNetResource)
    return ::WNetOpenEnum (dwScope, dwType, dwUsage, lpNetResource, lphEnum);

  DWORD r = ::WNetOpenEnum (dwScope, dwType, dwUsage, lpNetResource, lphEnum);
  if (r != NO_ERROR && askpass_noshare (lpNetResource->lpRemoteName))
    r = ::WNetOpenEnum (dwScope, dwType, dwUsage, lpNetResource, lphEnum);
  return r;
}

int WINAPI
WINFS::get_file_data (const char *path, winfs_find_data &fd)
{
  HANDLE h = FindFirstFile (path, &fd);
  if (h == INVALID_HANDLE_VALUE)
    return 0;
  FindClose (h);
  return 1;
}
