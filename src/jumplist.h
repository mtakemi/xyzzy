#ifndef _jumplist_h_
# define _jumplist_h_

struct jump_list_item
{
  const wchar_t *title;
  const wchar_t *path;
};

/// <summary>
/// タスクバーのジャンプリストを ITEMS の N 個にする。項目を選ぶと、PROGRAM にファイルの
/// パスを渡して起動する。N が 0 なら、ジャンプリストを消す。
/// </summary>
/// <param name="app_id">アプリケーションの AppUserModelID</param>
/// <param name="category">項目の見出し</param>
/// <param name="icon">アイコンを取り出す exe のパス</param>
/// <param name="removed">利用者が一覧から削除した項目のパスを受け取る関数。前回の更新の
/// あとに削除されたものを、項目を追加する前に渡す。それらは ITEMS にあっても追加しない
/// (追加すると Windows がエラーにする)。</param>
/// <returns>S_OK。Windows の設定で最近使ったファイルを表示しないようにしているときは
/// S_FALSE。失敗したときはエラーの HRESULT。</returns>
HRESULT set_jump_list (const wchar_t *app_id, const wchar_t *category,
                       const wchar_t *program, const wchar_t *icon,
                       const jump_list_item *items, int n,
                       void (*removed) (const wchar_t *path, void *arg), void *arg);

#endif
