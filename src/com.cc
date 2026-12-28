#include "stdafx.h"
#include "ed.h"
#include "com.h"
#include "oleconv.h"
#include "sysdep.h"
#include "safe_ptr.h"
#include "jumplist.h"

static void
set_desc (IShellLinkW *sl, lisp ldesc)
{
  ole_error (sl->SetDescription (I2W (ldesc)));
}

static void
set_args (IShellLinkW *sl, lisp largs)
{
  ole_error (sl->SetArguments (I2W (largs)));
}

static void
set_appid (IShellLinkW *sl, lisp lappid)
{
  if (!sysdep.Win6_1p ())
    return;

  char *b = (char *)alloca (xstring_length (lappid) * 2 + 1);
  w2s (b, lappid);

  int l = (strlen (b) + 1);
  wchar_t *w = (wchar_t *)alloca (l * sizeof (wchar_t));
  MultiByteToWideChar (CP_ACP, 0, b, -1, w, l);

  safe_com <IPropertyStore> store;
  ole_error (sl->QueryInterface (IID_PPV_ARGS(&store)));

  PROPVARIANT pv;
  PropVariantClear (&pv);

  pv.vt = VT_LPWSTR;
  pv.pwszVal = w;

  ole_error (store->SetValue (PKEY_AppUserModel_ID, pv));
  ole_error (store->Commit ());
}

lisp
Fcreate_shortcut (lisp lobject, lisp llink, lisp keys)
{
  check_string (lobject);
  check_string (llink);
  lisp ldesc = find_keyword (Kdescription, keys, 0);
  if (ldesc)
    check_string (ldesc);
  lisp largs = find_keyword (Karguments, keys, 0);
  if (largs)
    check_string (largs);
  lisp lworkdir = find_keyword (Kworking_directory, keys, 0);
  if (lworkdir)
    check_string (lworkdir);
  int show;
  lisp lshow = find_keyword (Kshow, keys, 0);
  if (lshow == Kshow)
    show = SW_SHOWNORMAL;
  else if (lshow == Kmaximize)
    show = SW_SHOWMAXIMIZED;
  else if (lshow == Kminimize)
    show = SW_SHOWMINIMIZED;
  else
    show = SW_SHOWNORMAL;
  lisp lappid = find_keyword (Kappid, keys, 0);
  if (lappid)
    check_string (lappid);

  safe_com <IShellLinkW> sl;
  ole_error (CoCreateInstance (CLSID_ShellLink, 0, CLSCTX_INPROC_SERVER,
                               IID_IShellLinkW, (void **)&sl));
  char path[PATH_MAX + 1];
  pathname2cstr (lobject, path);

  if (Ffile_directory_p (lobject))
    {
      safe_com <IMalloc> ialloc;
      ole_error (SHGetMalloc (&ialloc));

      safe_com <IShellFolder> sf;
      ole_error (SHGetDesktopFolder (&sf));

      map_sl_to_backsl (path);
      wide_path w (path, INT_MAX);

      ULONG ul;
      safe_idl idl (ialloc);
      ole_error (sf->ParseDisplayName (get_active_window (), 0, w.str (), &ul, &idl, 0));
      ole_error (sl->SetIDList (idl));
    }
  else
    ole_error (sl->SetPath (wide_path (path, INT_MAX)));

  if (ldesc)
    set_desc (sl, ldesc);
  if (largs)
    set_args (sl, largs);
  if (lworkdir)
    {
      pathname2cstr (lworkdir, path);
      ole_error (sl->SetWorkingDirectory (wide_path (path, INT_MAX)));
    }
  if (lshow)
    ole_error (sl->SetShowCmd (show));
  if (lappid)
    set_appid (sl, lappid);

  safe_com <IPersistFile> pf;
  ole_error (sl->QueryInterface (IID_IPersistFile, (void **)&pf));

  pathname2cstr (llink, path);
  ole_error (pf->Save (wide_path (path), 1));

  return Qt;
}

static void
add_removed_item (const wchar_t *path, void *arg)
{
  size_t l = wcslen (path) * 4 + 1;
  safe_ptr <char> b = new char [l];
  path_from_utf16 (b, l, path);
  map_backsl_to_sl (b);
  lisp &list = *static_cast <lisp *> (arg);
  list = xcons (make_path_string (b), list);
}

// タスクバーのジャンプリストを ITEMS ((表示する名前 . パス) のリスト) にする
lisp
Fsi_set_jump_list (lisp lprogram, lisp lcategory, lisp litems, lisp lappid)
{
  check_string (lcategory);
  if (!lappid || lappid == Qnil)
    lappid = xsymbol_value (Qapp_user_model_id);
  check_string (lappid);

  char program[PATH_MAX + 1], icon[PATH_MAX + 1];
  pathname2cstr (lprogram, program);
  WINFS::GetModuleFileName (0, icon, sizeof icon);

  int n = 0;
  size_t nchars = 0;
  for (lisp p = litems; consp (p); p = xcdr (p), n++)
    {
      lisp x = xcar (p);
      check_cons (x);
      check_string (xcar (x));
      check_string (xcdr (x));
      nchars += xstring_length (xcar (x)) + xstring_length (xcdr (x)) + 2;
    }

  safe_ptr <jump_list_item> items = new jump_list_item [n + 1];
  safe_ptr <wchar_t> buf = new wchar_t [nchars + 1];
  wchar_t *b = buf;
  int i = 0;
  for (lisp p = litems; consp (p); p = xcdr (p), i++)
    {
      lisp x = xcar (p);
      items[i].title = b;
      b = reinterpret_cast <wchar_t *> (i2w (xcar (x), reinterpret_cast <ucs2_t *> (b))) + 1;
      items[i].path = b;
      b = reinterpret_cast <wchar_t *> (i2w (xcdr (x), reinterpret_cast <ucs2_t *> (b))) + 1;
      for (wchar_t *q = const_cast <wchar_t *> (items[i].path); *q; q++)
        if (*q == '/')
          *q = '\\';
    }

  lisp removed = Qnil;
  protect_gc gcpro (removed);
  HRESULT hr = set_jump_list (I2W (lappid), I2W (lcategory),
                              wide_path (program, INT_MAX), wide_path (icon, INT_MAX),
                              items, n, add_removed_item, &removed);
  ole_error (hr);
  multiple_value::count () = 2;
  multiple_value::value (1) = Fnreverse (removed);
  return boole (hr == S_OK);
}

lisp
Fget_special_folder_location (lisp place)
{
  int f = 0;
  if (place == Kdesktop)
    f = CSIDL_DESKTOPDIRECTORY;
  else if (place == Knetwork)
    f = CSIDL_NETHOOD;
  else if (place == Kpersonal)
    f = CSIDL_PERSONAL;
  else if (place == Kprograms)
    f = CSIDL_PROGRAMS;
  else if (place == Krecent)
    f = CSIDL_RECENT;
  else if (place == Ksend_to)
    f = CSIDL_SENDTO;
  else if (place == Kstart_menu)
    f = CSIDL_STARTMENU;
  else if (place == Kstartup)
    f = CSIDL_STARTUP;
  else if (place == Ktemplates)
    f = CSIDL_TEMPLATES;
  else
    FEprogram_error (Eunknown_folder_name, place);

  safe_com <IMalloc> ialloc;
  ole_error (SHGetMalloc (&ialloc));

  safe_idl idl (ialloc);
  ole_error (SHGetSpecialFolderLocation (get_active_window (), f, &idl));

  safe_com <IShellFolder> sf;
  ole_error (SHGetDesktopFolder (&sf));

  STRRET name;
  ole_error (sf->GetDisplayNameOf (idl, SHGDN_FORPARSING, &name), place);

  switch (name.uType)
    {
    default:
      FEprogram_error (Eunknown_STRRET_type, make_fixnum (name.uType));

    case STRRET_WSTR:
      {
        int l = wcslen (name.pOleStr) * 4 + 1;
        char *b = (char *)alloca (l);
        path_from_utf16 (b, l, name.pOleStr);
        ialloc->Free (name.pOleStr);
        return make_path_string (b);
      }

    case STRRET_OFFSET:
      return make_string ((char *)(ITEMIDLIST *)idl + name.uOffset);

    case STRRET_CSTR:
      return make_string (name.cStr);
    }
}

lisp
Fresolve_shortcut (lisp lshortcut)
{
  char shortcut[PATH_MAX + 1];
  pathname2cstr (lshortcut, shortcut);
  map_sl_to_backsl (shortcut);
  wide_path w (shortcut);

  safe_com <IShellLinkW> sl;
  ole_error (CoCreateInstance (CLSID_ShellLink, 0, CLSCTX_INPROC_SERVER,
                               IID_IShellLinkW, (void **)&sl));

  safe_com <IPersistFile> pf;
  ole_error (sl->QueryInterface (IID_IPersistFile, (void **)&pf));
  HRESULT hr = pf->Load (w, STGM_READ);
  if (hr == E_FAIL)
    FEfile_error (Enot_a_shortcut, lshortcut);
  ole_error (hr);

  WIN32_FIND_DATAW fd;
  WCHAR wpath[PATH_MAX / 4], desc[PATH_MAX / 4];
  char path[PATH_MAX];
  ole_error (sl->GetPath (wpath, _countof (wpath), &fd, 0));
  path_from_utf16 (path, sizeof path, wpath);
  if (!*path)
    FEfile_error (Enot_a_shortcut, lshortcut);
  ole_error (sl->GetDescription (desc, _countof (desc)));
  char descbuf[PATH_MAX];
  path_from_utf16 (descbuf, sizeof descbuf, desc);

  map_backsl_to_sl (path);
  multiple_value::count () = 2;
  multiple_value::value (1) = make_path_string (descbuf);
  return make_path_string (path);
}

lisp
Fole_drop_files (lisp lpath, lisp lclsid, lisp ldir, lisp lfiles)
{
  char path[PATH_MAX + 1];
  pathname2cstr (lpath, path);
  map_sl_to_backsl (path);
  wide_path wpath (path);

  check_string (lclsid);
  wchar_t *wclsid = I2W (lclsid);
  CLSID clsid;
  if (FAILED (CLSIDFromString (wclsid, &clsid)))
    ole_error (CLSIDFromProgID (wclsid, &clsid));

  char dir[PATH_MAX + 1];
  pathname2cstr (ldir, dir);
  map_sl_to_backsl (dir);
  int maxl = strlen (dir);

  lisp f = lfiles;
  int nfiles;
  for (nfiles = 0; consp (f); f = xcdr (f), nfiles++)
    {
      check_string (xcar (f));
      maxl = max (maxl, xstring_length (xcar (f)));
    }

  if (!nfiles)
    return Qnil;

  safe_com <IDropTarget> dt;
  ole_error (CoCreateInstance (clsid, 0, CLSCTX_INPROC_SERVER,
                               IID_IDropTarget, (void **)&dt));

  safe_com <IShellFolder> desktop;
  ole_error (SHGetDesktopFolder (&desktop));

  safe_com <IMalloc> ialloc;
  ole_error (SHGetMalloc (&ialloc));

  maxl++;
  wchar_t *wbuf = (wchar_t *)alloca (sizeof *wbuf * maxl);
  path_to_utf16 (wbuf, dir);

  ULONG eaten;
  safe_idl dir_idl (ialloc);
  ole_error (desktop->ParseDisplayName (0, 0, wbuf, &eaten, &dir_idl, 0));

  safe_com <IShellFolder> sf;
  ole_error (desktop->BindToObject (dir_idl, 0, IID_IShellFolder, (void **)&sf));

  ITEMIDLIST **idls = (ITEMIDLIST **)alloca (sizeof *idls * nfiles);
  safe_vidl (ialloc, idls, nfiles);

  f = lfiles;
  int i;
  for (i = 0; i < nfiles && consp (f); i++, f = xcdr (f))
    {
      i2w (xcar (f), wbuf);
      ole_error (sf->ParseDisplayName (0, 0, wbuf, &eaten, &idls[i], 0));
    }

  safe_com <IDataObject> data_obj;
  ole_error (sf->GetUIObjectOf (0, i, (const ITEMIDLIST **)idls,
                                IID_IDataObject, 0, (void **)&data_obj));

  safe_com <IPersistFile> pf;
  ole_error (dt->QueryInterface (IID_IPersistFile, (void **)&pf));
  ole_error (pf->Load (wpath, STGM_READ));

  POINTL pt = {0};
  DWORD effect = DROPEFFECT_COPY;
  ole_error (dt->DragEnter (data_obj, 0, pt, &effect));
  if (effect & DROPEFFECT_COPY)
    {
      effect = DROPEFFECT_COPY;
      ole_error (dt->Drop (data_obj, 0, pt, &effect));
      return Qt;
    }
  else
    {
      ole_error (dt->DragLeave ());
      return Qnil;
    }
}
