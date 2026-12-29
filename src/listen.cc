#include "stdafx.h"
#include "ed.h"
#include "listen.h"
#include "safe_ptr.h"

void
lwait_object::cleanup ()
{
  if (hevent)
    {
      SetEvent (hevent);
      CloseHandle (hevent);
      hevent = 0;
    }
}

static void
decref_waitobj (lisp lwaitobj)
{
  if (xwait_object_hevent (lwaitobj)
      && !--xwait_object_ref (lwaitobj))
    ((lwait_object *)lwaitobj)->cleanup ();
}

void
Buffer::cleanup_waitobj_list ()
{
  for (lisp p = lwaitobj_list; consp (p); p = xcdr (p))
    {
      lisp lwaitobj = xcar (p);
      if (wait_object_p (lwaitobj))
        decref_waitobj (lwaitobj);
    }
  lwaitobj_list = Qnil;
}

lisp
Fsi_create_wait_object ()
{
  lisp lwaitobj = make_wait_object ();
  xwait_object_hevent (lwaitobj) = CreateEvent (0, 0, 0, 0);
  if (!xwait_object_hevent (lwaitobj))
    FEsimple_win32_error (GetLastError ());
  xwait_object_ref (lwaitobj) = 0;
  return lwaitobj;
}

lisp
Fsi_add_wait_object (lisp lwaitobj, lisp lbuffer)
{
  check_wait_object (lwaitobj);
  Buffer *bp = Buffer::coerce_to_buffer (lbuffer);
  bp->lwaitobj_list = xcons (lwaitobj, bp->lwaitobj_list);
  xwait_object_ref (lwaitobj)++;
  return Qt;
}

lisp
Fsi_remove_wait_object (lisp lwaitobj, lisp lbuffer)
{
  check_wait_object (lwaitobj);
  Buffer *bp = Buffer::coerce_to_buffer (lbuffer);
  if (lwaitobj == Qnil)
    bp->cleanup_waitobj_list ();
  else if (delq (lwaitobj, &bp->lwaitobj_list))
    decref_waitobj (lwaitobj);
  return Qt;
}

UINT wm_private_xyzzysrv;
static HANDLE hevent_listen;

void
init_listen_server ()
{
  hevent_listen = CreateEvent (0, 1, 0, 0);
  if (hevent_listen)
    SetProp (app.toplev, xyzzysrv_name, hevent_listen);
  wm_private_xyzzysrv = RegisterWindowMessage (xyzzysrv_name);
}

void
start_listen_server ()
{
  if (hevent_listen)
    SetEvent (hevent_listen);
}

void
end_listen_server ()
{
  if (hevent_listen)
    {
      SetEvent (hevent_listen);
      CloseHandle (hevent_listen);
      hevent_listen = 0;
      RemoveProp (app.toplev, xyzzysrv_name);
    }
}

lisp
Fstart_xyzzy_server ()
{
  if (!hevent_listen)
    init_listen_server ();
  start_listen_server ();
  return boole (hevent_listen);
}

lisp
Fstop_xyzzy_server ()
{
  end_listen_server ();
  return Qnil;
}

// Returns the length of the NUL-terminated S-expression written by xyzzycli,
// or -1 if PARAM is malformed.  VIEW_SIZE is the size of the mapped view;
// PARAM->size and the terminating NUL must both lie within it.
static int
xyzzysrv_data_length (const xyzzysrv_param *param, size_t view_size)
{
  if (view_size < sizeof *param)
    return -1;
  int size = param->size;
  if (size < static_cast <int> (sizeof *param)
      || static_cast <size_t> (size) > view_size)
    return -1;
  size_t max_len = size - offsetof (xyzzysrv_param, data);
  const char *nul = static_cast <const char *> (memchr (param->data, 0, max_len));
  return nul ? static_cast <int> (nul - param->data) : -1;
}

static int
eval_xyzzysrv_param (xyzzysrv_param *param, int data_length)
{
  int r = 0;
  param->pid = 0;
  param->hevent = 0;
  param->hwnd = 0;
    {
      r = -1;
      lisp stream = Qnil;
      protect_gc gcpro (stream);
      dynamic_bind dynb (Vsi_accept_kill_xyzzy, boole (param->kill_ok));
      try
        {
          save_cursor_depth cursor_depth;
          // Copy out of the shared memory so that the client cannot change
          // the data (e.g. remove the NUL) while it is being read.
          safe_ptr <char> data (new char [data_length + 1]);
          memcpy (data, param->data, data_length);
          data[data_length] = 0;
          stream = Fmake_string_input_stream (make_path_string (data), 0, 0);
          lisp obj = Feval (Fread (stream, Qnil, Qnil, Qnil));
          if (wait_object_p (obj)
              && xwait_object_hevent (obj)
              && xwait_object_ref (obj))
            {
              param->pid = GetCurrentProcessId ();
              param->hevent = xwait_object_hevent (obj);
              param->hwnd = app.toplev;
            }
          r = 1;
        }
      catch (nonlocal_jump &)
        {
          print_condition (nonlocal_jump::data ());
        }
      if (stream != Qnil)
        {
          Fclose (stream, Qnil);
          refresh_screen (1);
        }
    }
  return r;
}

// _WIN32_WINNT が 0x0502 なので、Vista 以降の定義がないことがある
#ifndef PROCESS_QUERY_LIMITED_INFORMATION
# define PROCESS_QUERY_LIMITED_INFORMATION 0x1000
#endif
#ifndef SECURITY_MAX_SID_SIZE
# define SECURITY_MAX_SID_SIZE 68
#endif

/// <summary>
/// HPROC のトークンを読み、ユーザーの SID と整合性レベル (RID) を返す。
/// SID は SID_BUF に入れる (失敗したら false)。
/// </summary>
static bool
process_user_and_integrity (HANDLE hproc, BYTE *sid_buf, DWORD sid_buf_size,
                            DWORD &integrity)
{
  HANDLE htoken;
  if (!OpenProcessToken (hproc, TOKEN_QUERY, &htoken))
    return false;
  bool ok = false;
  union
    {
      TOKEN_USER user;
      TOKEN_MANDATORY_LABEL label;
      BYTE buf[256];
    } info;
  DWORD len;
  if (GetTokenInformation (htoken, TokenUser, &info, sizeof info, &len)
      && GetLengthSid (info.user.User.Sid) <= sid_buf_size
      && CopySid (sid_buf_size, sid_buf, info.user.User.Sid)
      && GetTokenInformation (htoken, TokenIntegrityLevel, &info, sizeof info, &len))
    {
      PSID s = info.label.Label.Sid;
      UCHAR n = *GetSidSubAuthorityCount (s);
      if (n > 0)
        {
          integrity = *GetSidSubAuthority (s, n - 1);
          ok = true;
        }
    }
  CloseHandle (htoken);
  return ok;
}

/// <summary>
/// xyzzy-server に S 式を送ってきたプロセス HPROC を受け付けてよいかを返す。
/// xyzzy と同じユーザーで動いていて、整合性レベルが xyzzy 以上のときだけ受け付ける
/// (受け取った式は認証なしで評価するので、ほかのユーザーのプロセスや、
/// 低い整合性レベルで動くサンドボックスなどからは受け付けない)。
/// </summary>
static bool
trusted_client_process_p (HANDLE hproc)
{
  BYTE self_sid[SECURITY_MAX_SID_SIZE], client_sid[SECURITY_MAX_SID_SIZE];
  DWORD self_il, client_il;
  if (!process_user_and_integrity (GetCurrentProcess (), self_sid, sizeof self_sid, self_il)
      || !process_user_and_integrity (hproc, client_sid, sizeof client_sid, client_il))
    return false;
  return EqualSid (self_sid, client_sid) && client_il >= self_il;
}

int
read_listen_server (WPARAM wparam, LPARAM lparam)
{
  HANDLE hproc = OpenProcess (PROCESS_DUP_HANDLE | PROCESS_QUERY_LIMITED_INFORMATION,
                              0, static_cast <DWORD> (wparam));
  if (!hproc)
    return 0;
  if (!trusted_client_process_p (hproc))
    {
      CloseHandle (hproc);
      return 0;
    }

  HANDLE hmap;
  int r = DuplicateHandle (hproc, HANDLE (lparam), GetCurrentProcess (), &hmap,
                           0, 0, DUPLICATE_SAME_ACCESS);
  CloseHandle (hproc);
  if (!r)
    return 0;

  r = 0;
  void *v = MapViewOfFile (hmap, FILE_MAP_WRITE, 0, 0, 0);
  if (v)
    {
      xyzzysrv_param *param = (xyzzysrv_param *)v;
      MEMORY_BASIC_INFORMATION mbi;
      if (VirtualQuery (v, &mbi, sizeof mbi))
        {
          int len = xyzzysrv_data_length (param, mbi.RegionSize);
          if (len >= 0)
            r = eval_xyzzysrv_param (param, len);
        }
      UnmapViewOfFile (v);
    }
  CloseHandle (hmap);
  return r;
}
