#include "stdafx.h"
#ifdef __XYZZY__
#include "ed.h"
#endif
#include "sockinet.h"
#include "sockimpl.h"

// inet_ntoa の代わり。返す文字列は次の呼び出しまで有効。
const char *
sockinet::ntoa (in_addr in)
{
  static char buf[INET_ADDRSTRLEN];
  sockaddr_in sin;
  memset (&sin, 0, sizeof sin);
  sin.sin_family = AF_INET;
  sin.sin_addr = in;
  if (WS_CALL (getnameinfo)((sockaddr *)&sin, sizeof sin, buf, sizeof buf,
                            0, 0, NI_NUMERICHOST))
    throw sock_error ("inet_ntoa");
  return buf;
}

sockinet::saddr::saddr ()
{
  sin_family = af_inet;
  sin_addr.s_addr = WS_CALL (htonl)(INADDR_ANY);
  sin_port = 0;
}

sockinet::saddr::saddr (const saddr &src)
{
  sin_family = src.sin_family;
  sin_addr.s_addr = src.sin_addr.s_addr;
  sin_port = src.sin_port;
}

sockinet::saddr::saddr (u_long addr, u_short port)
{
  sin_family = af_inet;
  sin_addr.s_addr = WS_CALL (htonl)(addr);
  sin_port = WS_CALL (htons)(port);
}

sockinet::saddr::saddr (u_long addr, const char *service, const char *proto)
{
  sin_family = af_inet;
  sin_addr.s_addr = WS_CALL (htonl)(addr);
  set_port (service, proto);
}

sockinet::saddr::saddr (const char *hostname, u_short port)
{
  sin_family = af_inet;
  set_addr (hostname);
  sin_port = WS_CALL (htons)(port);
}

sockinet::saddr::saddr (const char *hostname, const char *service, const char *proto)
{
  sin_family = af_inet;
  set_addr (hostname);
  set_port (service, proto);
}

#ifdef __XYZZY__
sockinet::saddr::saddr (lisp hostname, lisp port)
{
  sin_family = af_inet;
  set_addr (hostname);
  set_port (port);
}
#endif /* __XYZZY__ */

void
sockinet::saddr::set_addr (u_long addr)
{
  sin_addr.s_addr = WS_CALL (htonl)(addr);
}

void
sockinet::saddr::set_addr (const char *hostname)
{
  // 数値のアドレス (inet_addr の代わり)
  addrinfo hints;
  memset (&hints, 0, sizeof hints);
  hints.ai_family = AF_INET;
  hints.ai_flags = AI_NUMERICHOST;
  addrinfo *res = 0;
  if (!WS_CALL (getaddrinfo)(hostname, 0, &hints, &res))
    {
      sin_addr = ((sockaddr_in *)res->ai_addr)->sin_addr;
      WS_CALL (freeaddrinfo)(res);
      return;
    }

  // ホスト名 (gethostbyname の代わり)
  int e = netdb::host (hostname, &sin_addr);
  if (e)
    throw sock_error ("gethostbyname", e);
  sin_family = af_inet;
}

void
sockinet::saddr::set_port (u_short port)
{
  sin_port = WS_CALL (htons)(port);
}

void
sockinet::saddr::set_port (const char *service, const char *proto)
{
  int n = atoi (service);
  if (n)
    sin_port = WS_CALL (htons)(n);
  else
    {
      int e = netdb::serv (service, proto, &sin_port);
      if (e)
        throw sock_error ("getservbyname", e);
    }
}

#ifdef __XYZZY__
void
sockinet::saddr::set_addr (lisp lhost)
{
  long x;
  if (!lhost || lhost == Qnil)
    set_addr (INADDR_ANY);
  else if (safe_fixnum_value (lhost, &x))
    set_addr (x);
  else if (stringp (lhost))
    {
      char *host = (char *)alloca (xstring_length (lhost) * 2 + 1);
      w2s (host, lhost);
      set_addr (host);
    }
  else
    FEtype_error (lhost, xsymbol_value (Qor_string_integer));
}

void
sockinet::saddr::set_port (lisp lport)
{
  long x;
  if (!lport || lport == Qnil)
    set_port (u_short (0));
  else if (safe_fixnum_value (lport, &x))
    set_port (u_short (x));
  else if (stringp (lport))
    {
      char *port = (char *)alloca (xstring_length (lport) * 2 + 1);
      w2s (port, lport);
      set_port (port, "tcp");
    }
  else
    FEtype_error (lport, xsymbol_value (Qor_string_integer));
}
#endif /* __XYZZY__ */

const char *
sockinet::saddr::hostname () const
{
  if (sin_addr.s_addr == WS_CALL (htonl)(INADDR_NONE)
      || sin_addr.s_addr == WS_CALL (htonl)(INADDR_ANY))
    return 0;
  static char buf[NI_MAXHOST];
  return netdb::name (sin_addr, buf, sizeof buf) ? 0 : buf;
}
