#include "stdafx.h"
#include "system.h"
#include "oleconv.h"

lisp
Fsi_uuid_create (lisp keys)
{
  UUID uuid;

  if (find_keyword_bool (Ksequential, keys))
    rpc_error (UuidCreateSequential (&uuid));
  else
    rpc_error (UuidCreate (&uuid));

  safe_rpc_str uuidstr;
  rpc_error (UuidToString (&uuid, &uuidstr));

  multiple_value::count () = 2;
  multiple_value::value (1) = make_list (
    make_integer (int64_t (uuid.Data1)),           // time-low
    make_fixnum (uuid.Data2),                      // time-mid
    make_fixnum (uuid.Data3),                      // time-high-and-version
    make_fixnum (uuid.Data4[0]),                   // clock-seq-and-reserved
    make_fixnum (uuid.Data4[1]),                   // clock-seq-low
    make_list (                                    // node
      make_fixnum (uuid.Data4[2]),
      make_fixnum (uuid.Data4[3]),
      make_fixnum (uuid.Data4[4]),
      make_fixnum (uuid.Data4[5]),
      make_fixnum (uuid.Data4[6]),
      make_fixnum (uuid.Data4[7]),
      0),
    0);

  return uuidstr.make_string ();
}

lisp
Fsi_get_key_state (lisp lvkey)
{
  int vkey = fixnum_value (lvkey);
  int flag = GetKeyState (vkey);

  multiple_value::count () = 2;
  multiple_value::value (1) = boole (flag & 0x01);
  return boole (flag < 0);
}

lisp
Fsi_search_path (lisp lfile, lisp lpath, lisp lext)
{
  check_string (lfile);
  const wchar_t *file = I2W (lfile), *path = 0, *ext = 0;
  if (lpath && lpath != Qnil)
    {
      check_string (lpath);
      path = I2W (lpath);
    }
  if (lext && lext != Qnil)
    {
      check_string (lext);
      ext = I2W (lext);
    }

  DWORD len = SearchPathW (path, file, ext, 0, 0, 0);
  if (!len)
    return Qnil;

  wchar_t *buffer = static_cast <wchar_t *> (alloca (len * sizeof (wchar_t)));
  if (!SearchPathW (path, file, ext, len, buffer, 0))
    return Qnil;

  char *found = static_cast <char *> (alloca (len * 4 + 1));
  path_from_utf16 (found, len * 4 + 1, buffer);
  return make_path (found, 0);
}

lisp
Fadmin_user_p ()
{
  if (IsUserAnAdmin ())
    return Qt;
  else
    return Qnil;
}
