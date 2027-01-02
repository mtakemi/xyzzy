#ifndef _vfs_h_
#define _vfs_h_

#include "cdecl.h"

// char のパスの表し方
//
// xyzzy はパスを Shift_JIS の char の文字列で扱うが、Shift_JIS にない文字は、1 つの
// UTF-16 のコードを、CP932 で未定義の 2 バイト文字 2 つ (4 バイト) で表す。先頭のバイトは
// 85, 86, eb, ec、2 バイト目は 80-bf なので、2 バイト文字を考慮しているコードはそのまま
// 動き、パスの区切りや拡張子と間違えることもない。Shift_JIS で表せるパスは今までと同じ。
//
// WINFS の関数は、これを UTF-16 に戻して Unicode 版の API を呼ぶ。260 文字を超えるパスに
// は \\?\ を付ける。ほかの API や DLL には、WINFS::ansi_path を通して渡す。

/// <summary>
/// 内部の文字列をパスに変換する。B には L * 4 + 1 バイトが必要。終端の位置を返す。
/// </summary>
char *path_w2s (char *b, const Char *s, size_t l);
/// <summary>
/// パスを内部の文字列に変換する。B には strlen (S) 文字が必要。終端の位置を返す。
/// </summary>
Char *path_s2w (Char *b, const char *s);
/// <summary>
/// パスを UTF-16 に変換する。B には strlen (S) + 1 文字が必要。文字数を返す。
/// </summary>
int path_to_utf16 (WCHAR *b, const char *s);
/// <summary>
/// UTF-16 の文字列をパスに変換する。SIZE に入りきらなければ 0 を返し、B は空にする。
/// </summary>
int path_from_utf16 (char *b, size_t size, const WCHAR *w);
/// <summary>
/// パスに Shift_JIS で表せない文字が含まれていれば真。
/// </summary>
int path_escaped_p (const char *s);

/// <summary>
/// char のパスを、Unicode 版の API に渡せるようにする。長ければ \\?\ を付ける。
/// </summary>
class wide_path
{
  WCHAR *wp_path;
  WCHAR wp_buf[300];
  WCHAR *alloc (size_t);
  void release ();
  wide_path (const wide_path &);
  void operator = (const wide_path &);
public:
  enum {LONG_PATH = 240};
  explicit wide_path (const char *path, int long_path = LONG_PATH);
  ~wide_path () {release ();}
  operator const WCHAR * () const {return wp_path;}
  WCHAR *str () {return wp_path;}
};

/// <summary>
/// WIN32_FIND_DATA と同じだが、cFileName は char のパスの形式で、長い名前も入る。
/// </summary>
struct winfs_find_data
{
  DWORD dwFileAttributes;
  FILETIME ftCreationTime;
  FILETIME ftLastAccessTime;
  FILETIME ftLastWriteTime;
  DWORD nFileSizeHigh;
  DWORD nFileSizeLow;
  DWORD dwReparseTag;  // FILE_ATTRIBUTE_REPARSE_POINT がなければ 0
  char cFileName[MAX_PATH * 4 + 4];
  char cAlternateFileName[14 * 4 + 4];
};

class WINFS
{
protected:
  typedef BOOL (WINAPI *GETDISKFREESPACEEX)(LPCWSTR, PULARGE_INTEGER,
                                            PULARGE_INTEGER, PULARGE_INTEGER);
  static const GETDISKFREESPACEEX GetDiskFreeSpaceEx;

  static DWORD WINAPI internal_GetFullPathName (LPCSTR lpFileName, DWORD nBufferLength,
                                                LPSTR lpBuffer, LPSTR *lpFilePart);
  static DWORD WINAPI internal_GetFileAttributes (LPCSTR lpFileName);
public:
  static char wfs_share_cache[MAX_PATH * 2];

  static void clear_share_cache () {*wfs_share_cache = 0;}

  static BOOL WINAPI CreateDirectory (LPCSTR lpPathName, LPSECURITY_ATTRIBUTES lpSecurityAttributes);
  static HANDLE WINAPI CreateFile (LPCSTR lpFileName, DWORD dwDesiredAccess, DWORD dwShareMode,
                                   LPSECURITY_ATTRIBUTES lpSecurityAttributes, DWORD dwCreationDisposition,
                                   DWORD dwFlagsAndAttributes, HANDLE hTemplateFile);
  static BOOL WINAPI DeleteFile (LPCSTR lpFileName);
  static HANDLE WINAPI FindFirstFile (LPCSTR lpFileName, winfs_find_data *fd);
  static BOOL WINAPI FindNextFile (HANDLE hFindFile, winfs_find_data *fd);
  static BOOL WINAPI GetDiskFreeSpace (LPCSTR lpRootPathName, LPDWORD lpSectorsPerCluster,
                                       LPDWORD lpBytesPerSector, LPDWORD lpNumberOfFreeClusters,
                                       LPDWORD lpTotalNumberOfClusters);
  static BOOL WINAPI CopyFile (LPCSTR from, LPCSTR to, BOOL fail_if_exists);
  static DWORD WINAPI GetCurrentDirectory (DWORD size, LPSTR buf);
  static DWORD WINAPI GetModuleFileName (HMODULE, LPSTR buf, DWORD size);
  static DWORD WINAPI GetTempPath (DWORD size, LPSTR buf);
  static UINT WINAPI GetWindowsDirectory (LPSTR buf, UINT size);
  static UINT WINAPI GetSystemDirectory (LPSTR buf, UINT size);
  static DWORD WINAPI GetShortPathName (LPCSTR path, LPSTR buf, DWORD size);
  static UINT WINAPI DragQueryFile (HDROP, UINT, LPSTR buf, UINT size);
  static int WINAPI SHFileOperation (LPSHFILEOPSTRUCT);
  static FILE *open_file (LPCSTR path, LPCSTR mode, int share);

  /// <summary>
  /// ANSI 版の API しかない DLL などに渡せるパスを返す。Shift_JIS で表せない文字を含むか、
  /// 長いときは、短い名前 (8.3 形式) を BUF に入れて返す。なければ PATH を返す。
  /// </summary>
  static const char *ansi_path (const char *path, char (&buf)[MAX_PATH]);

  static DWORD WINAPI GetFileAttributes (LPCSTR lpFileName);
  static DWORD WINAPI GetFullPathName (LPCSTR lpFileName, DWORD nBufferLength, LPSTR lpBuffer, LPSTR *lpFilePart);
  static UINT WINAPI GetTempFileName (LPCSTR lpPathName, LPCSTR lpPrefixString, UINT uUnique, LPSTR lpTempFileName);
  static BOOL WINAPI GetVolumeInformation (LPCSTR lpRootPathName, LPSTR lpVolumeNameBuffer,
                                           DWORD nVolumeNameSize, LPDWORD lpVolumeSerialNumber,
                                           LPDWORD lpMaximumComponentLength, LPDWORD lpFileSystemFlags,
                                           LPSTR lpFileSystemNameBuffer, DWORD nFileSystemNameSize);
  static HMODULE WINAPI LoadLibrary (LPCSTR lpLibFileName);
  static BOOL WINAPI MoveFile (LPCSTR lpExistingFileName, LPCSTR lpNewFileName);
  static BOOL WINAPI RemoveDirectory (LPCSTR lpPathName);
  static BOOL WINAPI SetCurrentDirectory (LPCSTR lpPathName);
  static BOOL WINAPI SetFileAttributes (LPCSTR lpFileName, DWORD dwFileAttributes);
  static DWORD WINAPI WNetOpenEnum (DWORD dwScope, DWORD dwType, DWORD dwUsage,
                                    LPNETRESOURCE lpNetResource, LPHANDLE lphEnum);

  static int WINAPI get_file_data (const char *, winfs_find_data &);
};

#endif /* _vfs_h_ */
