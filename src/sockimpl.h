#ifndef _sockimpl_h_
#define _sockimpl_h_

// Winsock 2 (ws2_32.dll) を静的にリンクして直接呼び出す。
// (以前は WSOCK32.DLL の関数を動的に読み込んでいた)
#define WS_CALL(FN) (::FN)

#endif /* _sockimpl_h_ */
