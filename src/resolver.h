#ifndef _resolver_h_
#define _resolver_h_

#include <winsock2.h>
#include <ws2tcpip.h>

// 名前解決 (getaddrinfo / getnameinfo) をワーカースレッドで行う。
// 待っている間も xyzzy のイベントを処理し、C-g で中断できる。
// 扱うのは IPv4 のアドレスだけ。
class resolver
{
  int r_timeout;  // ミリ秒。0 以下なら無期限

public:
  resolver (int timeout = 60000) : r_timeout (timeout) {}

  // 以下はいずれも Winsock のエラーコードを返す (成功なら 0)。

  // HOSTNAME の IPv4 アドレスを ADDR に入れる。
  int lookup_host (const char *hostname, in_addr *addr);
  // ADDR のホスト名を BUF に入れる (逆引き)。
  int lookup_name (const in_addr &addr, char *buf, int size);
};

#endif /* _resolver_h_ */
