#ifndef _sockssl_h_
#define _sockssl_h_

#include <wincrypt.h>
// SCH_CREDENTIALS (TLS 1.3 を使えるクレデンシャル) を使う。UNICODE_STRING が要る
#define SCHANNEL_USE_BLACKLISTS
#include <subauth.h>
#include <schannel.h>
#define SECURITY_WIN32
#include <security.h>
#include <sspi.h>

#include "sockinet.h"

/// <summary>
/// TLS のクライアントのソケット。暗号化と復号は Windows の Schannel (SSPI) で行う。
/// TLS 1.2 と 1.3 だけを使う。使うクライアント証明書を指定する方法はない。
/// </summary>
class sockssl: public sockinet
{
public:
  /// <summary>接続する。LSERVER_NAME は証明書と照合するホスト名。</summary>
  sockssl (lisp lserver_name, lisp lverify_mode);
  /// <summary>
  /// 接続済みの SO のソケットを引き取り、SO を破棄する (STARTTLS など)。
  /// このあと handshake を呼ぶ。SO のバッファに残っているデータは捨てる。
  /// </summary>
  sockssl (sockinet *so, lisp lserver_name, lisp lverify_mode);
  virtual ~sockssl ();

  virtual void connect (const sock::saddr &addr) const;
  virtual void send (const void *buf, int len, int flags = 0) const;
  virtual int recv (void *buf, int len, int flags = 0) const;
  virtual void close (int abort = 0);
  virtual bool sslp () const {return true;}

  void handshake () const;

protected:
  /// <summary>復号したデータが残っているか、相手が終わりを知らせていれば、待たずに読める。</summary>
  virtual bool pending_input_p () const
    {return t_plain.size () > 0 || t_state == state_peer_closed;}

private:
  /// <summary>後ろに足し、前から取り出すバイト列。</summary>
  class byte_queue
    {
      char *q_data;
      int q_size;
      int q_capacity;

      byte_queue (const byte_queue &);
      byte_queue &operator = (const byte_queue &);

    public:
      byte_queue () : q_data (nullptr), q_size (0), q_capacity (0) {}
      ~byte_queue () {xfree (q_data);}

      char *data () const {return q_data;}
      int size () const {return q_size;}
      void clear () {q_size = 0;}
      void append (const void *p, int n);
      /// <summary>先頭の N バイトを捨てる。</summary>
      void drop_front (int n);
      /// <summary>末尾の N バイトだけを残す。</summary>
      void keep_back (int n) {drop_front (q_size - n);}
    };

  enum tls_state
    {
      /// <summary>まだ始めていないか、失敗したか、閉じた。データを送受信できない。</summary>
      state_none,
      /// <summary>暗号化して送受信できる。</summary>
      state_open,
      /// <summary>相手から close_notify を受け取った。もう受信するデータはない。</summary>
      state_peer_closed
    };

  bool t_verify;
  char *t_server_name;
  tls_state t_state;
  CredHandle t_credentials;
  CtxtHandle t_context;
  SecPkgContext_StreamSizes t_sizes;
  /// <summary>受信して、まだ復号していないデータ。</summary>
  byte_queue t_cipher;
  /// <summary>復号して、まだ読まれていないデータ。</summary>
  byte_queue t_plain;

  void set_options (lisp lserver_name, lisp lverify_mode);
  void start ();
  void acquire_credentials ();
  void negotiate ();
  void verify_server () const;
  bool receive_cipher (int flags);
  void decrypt_received ();
  int read_plain (void *buf, int len, int flags);
  void send_record (const char *data, int len, int flags) const;
  void send_close_notify ();
  void discard_unsent ();
  void abandon ();
  void release ();
};

#endif /* _sockssl_h_ */
