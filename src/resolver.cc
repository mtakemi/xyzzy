#include "stdafx.h"
#ifdef __XYZZY__
#include "ed.h"
#endif
#include "resolver.h"

// 呼び出し元とワーカースレッドで共有する。中断されたときは呼び出し元が
// 先に手を離すので、参照カウントで後に残った方が解放する。
struct lookup_job
{
  LONG refs;
  HANDLE done;
  int reverse;
  char host[NI_MAXHOST];
  in_addr addr;
  int error;
};

static void
release_job (lookup_job *j)
{
  if (!InterlockedDecrement (&j->refs))
    {
      CloseHandle (j->done);
      delete j;
    }
}

static unsigned __stdcall
lookup_thread (void *p)
{
  lookup_job *j = static_cast <lookup_job *> (p);
  if (!j->reverse)
    {
      addrinfo hints;
      memset (&hints, 0, sizeof hints);
      hints.ai_family = AF_INET;
      hints.ai_socktype = SOCK_STREAM;
      addrinfo *res = 0;
      j->error = getaddrinfo (j->host, 0, &hints, &res);
      if (!j->error)
        {
          j->addr = reinterpret_cast <sockaddr_in *> (res->ai_addr)->sin_addr;
          freeaddrinfo (res);
        }
    }
  else
    {
      sockaddr_in sin;
      memset (&sin, 0, sizeof sin);
      sin.sin_family = AF_INET;
      sin.sin_addr = j->addr;
      j->error = getnameinfo (reinterpret_cast <sockaddr *> (&sin), sizeof sin,
                              j->host, sizeof j->host, 0, 0, NI_NAMEREQD);
    }
  SetEvent (j->done);
  release_job (j);
  return 0;
}

// J をワーカースレッドで実行して終わるまで待つ。戻り値はエラーコード。
// 戻ったら (スレッドを起動できなかった -1 のとき以外は) J の結果を使ってから
// release_job すること。
static int
run_job (lookup_job *j, int timeout)
{
  j->refs = 2;
  j->error = 0;
  j->done = CreateEvent (0, TRUE, FALSE, 0);
  if (!j->done)
    {
      delete j;
      return -1;
    }
  uintptr_t th = _beginthreadex (0, 0, lookup_thread, j, 0, 0);
  if (!th)
    {
      CloseHandle (j->done);
      delete j;
      return -1;
    }
  CloseHandle (HANDLE (th));

  DWORD start = GetTickCount ();
  while (1)
    {
      if (MsgWaitForMultipleObjects (1, &j->done, FALSE, 50, QS_ALLINPUT)
          == WAIT_OBJECT_0)
        return j->error;
#ifdef __XYZZY__
      Fdo_events ();
      if (QUITP)
        return WSAEINTR;
#endif
      if (timeout > 0 && GetTickCount () - start >= DWORD (timeout))
        return WSAHOST_NOT_FOUND;
    }
}

int
resolver::lookup_host (const char *hostname, in_addr *addr)
{
  if (strlen (hostname) >= NI_MAXHOST)
    return WSAHOST_NOT_FOUND;
  lookup_job *j = new lookup_job;
  j->reverse = 0;
  strcpy (j->host, hostname);
  int e = run_job (j, r_timeout);
  if (e == -1)
    return WSA_NOT_ENOUGH_MEMORY;
  if (!e)
    *addr = j->addr;
  release_job (j);
  return e;
}

int
resolver::lookup_name (const in_addr &addr, char *buf, int size)
{
  lookup_job *j = new lookup_job;
  j->reverse = 1;
  j->addr = addr;
  *j->host = 0;
  int e = run_job (j, r_timeout);
  if (e == -1)
    return WSA_NOT_ENOUGH_MEMORY;
  if (!e)
    {
      strncpy (buf, j->host, size - 1);
      buf[size - 1] = 0;
    }
  release_job (j);
  return e;
}
