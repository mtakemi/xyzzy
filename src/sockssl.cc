// TLS のクライアント (Schannel)
//
// 0.2.2.253 までの版は、Leon Finker 氏のコード (7/2002) をもとにしていた。
// 0.2.2.300 で、構造から書き直した (LEGAL.md を参照)。

#include "stdafx.h"
#include "ed.h"
#include "safe_ptr.h"
#include "sockinet.h"
#include "sockimpl.h"
#include "sockssl.h"

// TLS のレコードは最大でも 16KB と少しなので、1 回にこれだけ受信する
static const int RECEIVE_SIZE = 16 * 1024 + 512;

static const DWORD CONTEXT_FLAGS = (ISC_REQ_STREAM
                                    | ISC_REQ_CONFIDENTIALITY
                                    | ISC_REQ_REPLAY_DETECT
                                    | ISC_REQ_SEQUENCE_DETECT
                                    | ISC_REQ_EXTENDED_ERROR
                                    | ISC_REQ_ALLOCATE_MEMORY);

/// <summary>N 個の SecBuffer と、それを指す SecBufferDesc。</summary>
template <int N>
struct sec_buffers
{
  SecBuffer b[N];
  SecBufferDesc desc;

  sec_buffers ()
    {
      for (int i = 0; i < N; i++)
        put (i, SECBUFFER_EMPTY, nullptr, 0);
      desc.ulVersion = SECBUFFER_VERSION;
      desc.cBuffers = N;
      desc.pBuffers = b;
    }
  void put (int i, unsigned long type, void *data, unsigned long size)
    {
      b[i].BufferType = type;
      b[i].pvBuffer = data;
      b[i].cbBuffer = size;
    }
  const SecBuffer *find (unsigned long type) const
    {
      for (int i = 0; i < N; i++)
        if (b[i].BufferType == type)
          return &b[i];
      return nullptr;
    }
};

/// <summary>Schannel が確保する、相手に送るデータ。スコープを抜けると解放する。</summary>
struct output_token: public sec_buffers <1>
{
  output_token () {put (0, SECBUFFER_TOKEN, nullptr, 0);}
  ~output_token ()
    {
      if (b[0].pvBuffer)
        FreeContextBuffer (b[0].pvBuffer);
    }
  void send_to (const sock &so) const
    {
      if (b[0].pvBuffer && b[0].cbBuffer)
        so.sock::send (b[0].pvBuffer, b[0].cbBuffer);
    }
};

void
sockssl::byte_queue::append (const void *p, int n)
{
  if (n <= 0)
    return;
  if (n > q_capacity - q_size)
    {
      int capacity = max (q_size + n, q_capacity * 2);
      q_data = static_cast <char *> (xrealloc (q_data, capacity));
      q_capacity = capacity;
    }
  memcpy (q_data + q_size, p, n);
  q_size += n;
}

void
sockssl::byte_queue::drop_front (int n)
{
  assert (n >= 0 && n <= q_size);
  q_size -= n;
  if (q_size && n)
    memmove (q_data, q_data + n, q_size);
}

sockssl::sockssl (lisp lserver_name, lisp lverify_mode)
{
  set_options (lserver_name, lverify_mode);
}

sockssl::sockssl (sockinet *so, lisp lserver_name, lisp lverify_mode)
{
  // 引数が正しくなければここでエラーになり、SO はそのまま使える
  set_options (lserver_name, lverify_mode);

  s_eof_error_p = so->eof_error_p ();
  send_timeout (so->send_timeout ());
  recv_timeout (so->recv_timeout ());
  s_so = so->socket ();
  so->socket () = INVALID_SOCKET;
  delete so;
}

sockssl::~sockssl ()
{
  // sock のデストラクタは残っているデータを送るが、そのときはもう暗号化できない
  discard_unsent ();
  release ();
  xfree (t_server_name);
}

void
sockssl::set_options (lisp lserver_name, lisp lverify_mode)
{
  t_server_name = nullptr;
  t_state = state_none;
  SecInvalidateHandle (&t_credentials);
  SecInvalidateHandle (&t_context);
  memset (&t_sizes, 0, sizeof t_sizes);

  if (lverify_mode != Qnil && lverify_mode != Kpeer && lverify_mode != Knone)
    FEprogram_error (Eunknown_verify_mode, lverify_mode);
  t_verify = lverify_mode != Knone;

  check_string (lserver_name);
  t_server_name = static_cast <char *> (xmalloc (xstring_length (lserver_name) * 2 + 1));
  w2s (t_server_name, lserver_name);
}

void
sockssl::connect (const sock::saddr &addr) const
{
  sock::connect (addr);
  handshake ();
}

void
sockssl::handshake () const
{
  const_cast <sockssl *> (this)->start ();
}

int
sockssl::recv (void *buf, int len, int flags) const
{
  return const_cast <sockssl *> (this)->read_plain (buf, len, flags);
}

void
sockssl::start ()
{
  release ();
  acquire_credentials ();
  negotiate ();
  // 接続の確立と一緒に届いたデータがあれば、ここで復号しておく
  decrypt_received ();
}

/// <summary>
/// TLS 1.2 と 1.3 だけを使うクレデンシャルを用意する。証明書は verify_server で
/// 自分で検証する。
/// </summary>
void
sockssl::acquire_credentials ()
{
  // 使わないプロトコルを指定する (知らない新しいものも含めて無効にする)。TLS 1.3 は
  // OS が対応していれば使われる
  TLS_PARAMETERS tls;
  memset (&tls, 0, sizeof tls);
  tls.grbitDisabledProtocols = ~DWORD (SP_PROT_TLS1_2_CLIENT | SP_PROT_TLS1_3_CLIENT);

  SCH_CREDENTIALS cred;
  memset (&cred, 0, sizeof cred);
  cred.dwVersion = SCH_CREDENTIALS_VERSION;
  cred.dwFlags = SCH_CRED_MANUAL_CRED_VALIDATION;
  cred.cTlsParameters = 1;
  cred.pTlsParameters = &tls;

  char package[] = UNISP_NAME_A;
  SECURITY_STATUS status =
    AcquireCredentialsHandleA (nullptr, package, SECPKG_CRED_OUTBOUND, nullptr,
                               &cred, nullptr, nullptr, &t_credentials, nullptr);
  if (status != SEC_E_OK)
    {
      // Windows 10 1803 以前には SCH_CREDENTIALS がない (TLS 1.3 もない)
      SCHANNEL_CRED old_cred;
      memset (&old_cred, 0, sizeof old_cred);
      old_cred.dwVersion = SCHANNEL_CRED_VERSION;
      old_cred.dwFlags = SCH_CRED_MANUAL_CRED_VALIDATION;
      old_cred.grbitEnabledProtocols = SP_PROT_TLS1_2_CLIENT;
      status = AcquireCredentialsHandleA (nullptr, package, SECPKG_CRED_OUTBOUND, nullptr,
                                          &old_cred, nullptr, nullptr, &t_credentials, nullptr);
    }
  if (status != SEC_E_OK)
    {
      SecInvalidateHandle (&t_credentials);
      throw sock_error ("AcquireCredentialsHandle", status);
    }
}

/// <summary>
/// ハンドシェイクを最後まで行い、相手の証明書を検証する。最初の接続のほか、
/// 再ネゴシエーションや TLS 1.3 の接続後のメッセージ (セッションチケットなど) でも
/// 呼ぶ。そのときは、処理するメッセージが t_cipher に入っている (空のこともある)。
/// 終わったあとに t_cipher に残るのは、次のレコード。
/// </summary>
void
sockssl::negotiate ()
{
  // 検証が終わるまでは、データを送受信させない
  t_state = state_none;

  bool certificate_requested = false;
  while (1)
    {
      bool first = !SecIsValidHandle (&t_context);
      sec_buffers <2> in;
      in.put (0, SECBUFFER_TOKEN, t_cipher.data (), t_cipher.size ());
      output_token out;
      DWORD attributes = 0;
      SECURITY_STATUS status =
        InitializeSecurityContextA (&t_credentials, first ? nullptr : &t_context,
                                    t_server_name, CONTEXT_FLAGS, 0, 0,
                                    first ? nullptr : &in.desc, 0,
                                    first ? &t_context : nullptr,
                                    &out.desc, &attributes, nullptr);

      if (status == SEC_E_INCOMPLETE_MESSAGE)
        {
          // メッセージの続きを待つ
          if (!receive_cipher (0))
            throw sock_error ("InitializeSecurityContext (connection closed during handshake)",
                              status);
          continue;
        }

      if (status == SEC_I_INCOMPLETE_CREDENTIALS && !certificate_requested)
        {
          // クライアント証明書を要求された。同じ入力でもう一度呼ぶと、証明書なしで
          // 続ける (受け入れるかどうかは相手が決める)
          certificate_requested = true;
          continue;
        }

      if (FAILED (status))
        {
          // 失敗した理由を相手に知らせる。送れなくても、元のエラーを伝える
          if (attributes & ISC_RET_EXTENDED_ERROR)
            try {out.send_to (*this);} catch (sock_error &) {}
          throw sock_error ("InitializeSecurityContext (handshake)", status);
        }
      if (status != SEC_E_OK && status != SEC_I_CONTINUE_NEEDED)
        throw sock_error ("InitializeSecurityContext (client certificate requested)", status);

      // 使われなかった入力は、次の入力の始まり
      const SecBuffer *extra = first ? nullptr : in.find (SECBUFFER_EXTRA);
      if (extra)
        t_cipher.keep_back (extra->cbBuffer);
      else
        t_cipher.clear ();

      out.send_to (*this);

      if (status == SEC_E_OK)
        break;
      if (!t_cipher.size () && !receive_cipher (0))
        throw sock_error ("InitializeSecurityContext (connection closed during handshake)",
                          SEC_E_INCOMPLETE_MESSAGE);
    }

  if (t_verify)
    verify_server ();

  SECURITY_STATUS status = QueryContextAttributesA (&t_context, SECPKG_ATTR_STREAM_SIZES, &t_sizes);
  if (status != SEC_E_OK)
    throw sock_error ("QueryContextAttributes", status);
  t_state = state_open;
}

/// <summary>
/// 相手の証明書を、信頼できるルートまでの連鎖・有効期限・用途・ホスト名・失効について
/// 検証する。正しくなければエラーにする。
/// </summary>
void
sockssl::verify_server () const
{
  struct certificate
    {
      PCCERT_CONTEXT cert;
      PCCERT_CHAIN_CONTEXT chain;
      certificate () : cert (nullptr), chain (nullptr) {}
      ~certificate ()
        {
          if (chain)
            CertFreeCertificateChain (chain);
          if (cert)
            CertFreeCertificateContext (cert);
        }
    } server;

  CtxtHandle context = t_context;
  if (QueryContextAttributesA (&context, SECPKG_ATTR_REMOTE_CERT_CONTEXT, &server.cert) != SEC_E_OK
      || !server.cert)
    FEprogram_error (Eget_remote_cert_context_failed);

  char server_auth[] = szOID_PKIX_KP_SERVER_AUTH;
  char *usages[] = {server_auth};
  CERT_CHAIN_PARA chain_para;
  memset (&chain_para, 0, sizeof chain_para);
  chain_para.cbSize = sizeof chain_para;
  chain_para.RequestedUsage.dwType = USAGE_MATCH_TYPE_OR;
  chain_para.RequestedUsage.Usage.cUsageIdentifier = numberof (usages);
  chain_para.RequestedUsage.Usage.rgpszUsageIdentifier = usages;

  // ルート以外の証明書が失効していないかも確かめる
  if (!CertGetCertificateChain (nullptr, server.cert, nullptr, server.cert->hCertStore,
                                &chain_para, CERT_CHAIN_REVOCATION_CHECK_CHAIN_EXCLUDE_ROOT,
                                nullptr, &server.chain))
    FEprogram_error (Eget_certificate_chain_failed);

  int size = strlen (t_server_name) + 1;
  safe_ptr <Char> wide_name (new Char [size]);
  a2w (wide_name, t_server_name, size);

  // 失効を確かめられないとき (配布点に届かないなど) は、ブラウザと同じく接続を続ける。
  // SSL のポリシーが CERT_CHAIN_POLICY_IGNORE_ALL_REV_UNKNOWN_FLAGS を見ないで
  // エラーにしたときは、失効の確認を外してほかの項目を検証し直す
  const DWORD ignore_revocation = 0x00000080; // SECURITY_FLAG_IGNORE_REVOCATION (wininet.h)
  DWORD ignore = 0;
  while (1)
    {
      SSL_EXTRA_CERT_CHAIN_POLICY_PARA ssl_para;
      memset (&ssl_para, 0, sizeof ssl_para);
      ssl_para.cbSize = sizeof ssl_para;
      ssl_para.dwAuthType = AUTHTYPE_SERVER;
      ssl_para.fdwChecks = ignore;
      ssl_para.pwszServerName = wide_name;

      CERT_CHAIN_POLICY_PARA para;
      memset (&para, 0, sizeof para);
      para.cbSize = sizeof para;
      para.dwFlags = CERT_CHAIN_POLICY_IGNORE_ALL_REV_UNKNOWN_FLAGS;
      para.pvExtraPolicyPara = &ssl_para;

      CERT_CHAIN_POLICY_STATUS result;
      memset (&result, 0, sizeof result);
      result.cbSize = sizeof result;

      if (!CertVerifyCertificateChainPolicy (CERT_CHAIN_POLICY_SSL, server.chain, &para, &result))
        FEprogram_error (Everify_certificate_chain_failed);
      if (!result.dwError)
        return;
      if (ignore || (result.dwError != CRYPT_E_NO_REVOCATION_CHECK
                     && result.dwError != CRYPT_E_REVOCATION_OFFLINE))
        throw sock_error ("CertVerifyCertificateChainPolicy", result.dwError);
      ignore = ignore_revocation;
    }
}

/// <summary>ソケットから受信して t_cipher に足す。相手が切断していれば false。</summary>
bool
sockssl::receive_cipher (int flags)
{
  // 受信を待つ間に Lisp が動くことがあるので、t_cipher には直接受信しない
  safe_ptr <char> chunk (new char [RECEIVE_SIZE]);
  int n = sock::recv (chunk, RECEIVE_SIZE, flags);
  t_cipher.append (chunk, n);
  return n > 0;
}

/// <summary>
/// t_cipher にあるレコードを、完全なものがなくなるまで復号して t_plain に足す。
/// </summary>
void
sockssl::decrypt_received ()
{
  while (t_state == state_open && t_cipher.size ())
    {
      sec_buffers <4> buffers;
      buffers.put (0, SECBUFFER_DATA, t_cipher.data (), t_cipher.size ());
      SECURITY_STATUS status = DecryptMessage (&t_context, &buffers.desc, 0, nullptr);

      switch (status)
        {
        case SEC_E_INCOMPLETE_MESSAGE:
          // レコードの続きを待つ
          return;

        case SEC_I_CONTEXT_EXPIRED:
          // close_notify。先に復号したデータは、このあとも読める
          t_state = state_peer_closed;
          t_cipher.clear ();
          return;

        case SEC_E_OK:
        case SEC_I_RENEGOTIATE:
          break;

        default:
          t_state = state_none;
          t_cipher.clear ();
          throw sock_error ("DecryptMessage", status);
        }

      // 復号は t_cipher の中で行われるので、詰める前にデータを写す
      const SecBuffer *data = buffers.find (SECBUFFER_DATA);
      if (data)
        t_plain.append (data->pvBuffer, data->cbBuffer);
      const SecBuffer *extra = buffers.find (SECBUFFER_EXTRA);
      if (extra)
        t_cipher.keep_back (extra->cbBuffer);
      else
        t_cipher.clear ();

      if (status == SEC_I_RENEGOTIATE)
        negotiate ();
    }
}

int
sockssl::read_plain (void *buf, int len, int flags)
{
  while (!t_plain.size ())
    {
      if (t_state == state_peer_closed)
        return 0;
      if (t_state != state_open)
        throw sock_error ("DecryptMessage", SEC_E_INVALID_HANDLE);
      if (!receive_cipher (flags))
        return 0;
      decrypt_received ();
    }

  int n = min (len, t_plain.size ());
  memcpy (buf, t_plain.data (), n);
  t_plain.drop_front (n);
  return n;
}

void
sockssl::send (const void *buf, int len, int flags) const
{
  if (t_state == state_none)
    throw sock_error ("EncryptMessage", SEC_E_INVALID_HANDLE);

  const int limit = t_sizes.cbMaximumMessage;
  const char *p = static_cast <const char *> (buf);
  for (int n; len > 0; p += n, len -= n)
    {
      n = min (len, limit);
      send_record (p, n, flags);
    }
}

void
sockssl::send_record (const char *data, int len, int flags) const
{
  const int header = t_sizes.cbHeader;
  safe_ptr <char> record (new char [header + len + t_sizes.cbTrailer]);
  memcpy (record + header, data, len);

  sec_buffers <4> buffers;
  buffers.put (0, SECBUFFER_STREAM_HEADER, record, header);
  buffers.put (1, SECBUFFER_DATA, record + header, len);
  buffers.put (2, SECBUFFER_STREAM_TRAILER, record + header + len, t_sizes.cbTrailer);

  CtxtHandle context = t_context;
  SECURITY_STATUS status = EncryptMessage (&context, 0, &buffers.desc, 0);
  // 暗号化できなければ RECORD は平文のままなので、どんな理由でも送らない
  if (status != SEC_E_OK)
    throw sock_error ("EncryptMessage", status);

  sock::send (record,
              buffers.b[0].cbBuffer + buffers.b[1].cbBuffer + buffers.b[2].cbBuffer,
              flags);
}

/// <summary>これ以上送らないことを、close_notify で相手に知らせる。</summary>
void
sockssl::send_close_notify ()
{
  DWORD request = SCHANNEL_SHUTDOWN;
  sec_buffers <1> control;
  control.put (0, SECBUFFER_TOKEN, &request, sizeof request);
  if (ApplyControlToken (&t_context, &control.desc) != SEC_E_OK)
    return;

  output_token out;
  DWORD attributes;
  SECURITY_STATUS status =
    InitializeSecurityContextA (&t_credentials, &t_context, t_server_name,
                                CONTEXT_FLAGS, 0, 0, nullptr, 0, nullptr,
                                &out.desc, &attributes, nullptr);
  if (SUCCEEDED (status))
    out.send_to (*this);
}

/// <summary>書き込みバッファに残っているデータを捨てる。</summary>
void
sockssl::discard_unsent ()
{
  s_wbuf.b_ptr = s_wbuf.b_base;
  s_wbuf.b_cnt = 0;
}

/// <summary>残っているデータを送らずに、すぐに閉じる。</summary>
void
sockssl::abandon ()
{
  discard_unsent ();
  release ();
  sock::close (1);
}

void
sockssl::close (int abort)
{
  if (s_so == INVALID_SOCKET)
    {
      release ();
      return;
    }

  // 残っているデータを暗号化して送ってから、close_notify を送る
  if (abort || t_state == state_none)
    discard_unsent ();
  else
    try
      {
        sflush ();
      }
    catch (sock_error &)
      {
        abandon ();
        throw;
      }
    catch (nonlocal_jump &)
      {
        abandon ();
        throw;
      }

  // close_notify を送れなくても (相手が先に切断したときなど)、ソケットは閉じる
  if (t_state != state_none)
    try
      {
        send_close_notify ();
      }
    catch (sock_error &)
      {
      }
    catch (nonlocal_jump &)
      {
      }

  release ();
  sock::close (abort);
}

/// <summary>Schannel のハンドルを解放し、始める前の状態に戻す。</summary>
void
sockssl::release ()
{
  t_state = state_none;
  t_cipher.clear ();
  t_plain.clear ();
  if (SecIsValidHandle (&t_context))
    {
      DeleteSecurityContext (&t_context);
      SecInvalidateHandle (&t_context);
    }
  if (SecIsValidHandle (&t_credentials))
    {
      FreeCredentialsHandle (&t_credentials);
      SecInvalidateHandle (&t_credentials);
    }
}
