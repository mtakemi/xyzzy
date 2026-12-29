#ifndef _path_escape_h_
# define _path_escape_h_

// Shift_JIS で表せない文字を char のパスに入れるときの形式 (説明は vfs.h)。
// xyzzy.exe と xyzzycli.exe が使う。

/// <summary>
/// S から始まる 2 バイトが表す 8bit の値を返す。形式に合わなければ -1。
/// </summary>
static inline int
path_escape_value (const unsigned char *s)
{
  int i;
  switch (*s)
    {
    case 0x85: i = 0; break;
    case 0x86: i = 1; break;
    case 0xeb: i = 2; break;
    case 0xec: i = 3; break;
    default: return -1;
    }
  return s[1] >= 0x80 && s[1] <= 0xbf ? (i << 6) | (s[1] & 0x3f) : -1;
}

/// <summary>
/// S から始まる 4 バイトが表す UTF-16 のコードを返す。形式に合わなければ -1。
/// </summary>
static inline int
path_escaped_code (const unsigned char *s)
{
  int h = path_escape_value (s);
  if (h < 0)
    return -1;
  int l = path_escape_value (s + 2);
  return l < 0 ? -1 : (h << 8) | l;
}

static inline char *
path_put_escape (char *b, wchar_t wc)
{
  static const unsigned char lead[] = {0x85, 0x86, 0xeb, 0xec};
  int h = wc >> 8, l = wc & 255;
  *b++ = char (lead[h >> 6]);
  *b++ = char (0x80 | (h & 0x3f));
  *b++ = char (lead[l >> 6]);
  *b++ = char (0x80 | (l & 0x3f));
  return b;
}

/// <summary>
/// UTF-16 のコード 1 つを char のパスにする (最大 4 バイト)。終端の位置を返す。
/// </summary>
static inline char *
path_put_utf16 (char *b, wchar_t wc)
{
  if (wc < 0x80)
    {
      *b++ = char (wc);
      return b;
    }
  // 似た文字への置き換えはしない。別のファイルの名前になるので
  char c[4];
  BOOL used = 0;
  int n = WideCharToMultiByte (932, WC_NO_BEST_FIT_CHARS, &wc, 1, c, sizeof c, 0, &used);
  const unsigned char *u = reinterpret_cast <const unsigned char *> (c);
  if (!used && (n == 1 ? *u >= 0x80 : n == 2 && path_escape_value (u) < 0))
    {
      for (int i = 0; i < n; i++)
        *b++ = c[i];
      return b;
    }
  return path_put_escape (b, wc);
}

#endif
