#ifndef _sudohelp_h_
# define _sudohelp_h_

/// <summary>
/// 起動時の引数が -sudo-connect か -sudo-serve (sudohelp.cc) なら、その処理をして、
/// 終了コードを CODE に入れて true を返す。
/// </summary>
bool sudo_helper_main (int &code);

#endif
