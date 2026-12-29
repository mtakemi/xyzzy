// ジャンプリスト (タスクバーのアイコンを右クリックしたときの一覧) を作る。
//
// Windows 7 以降の API を使うので、このファイルだけ _WIN32_WINNT を上げている。
// プロジェクト全体の構造体の大きさを変えないように、ほかのヘッダーは読み込まない。

#undef _WIN32_WINNT
#undef WINVER
#undef NTDDI_VERSION
#define _WIN32_WINNT 0x0601
#include <windows.h>
#include <shobjidl.h>
#include <shlobj.h>
#include <propkey.h>
#include <propvarutil.h>
#include "jumplist.h"

namespace
{
  template <class T>
  class com_ptr
  {
    T *p;
    com_ptr (const com_ptr &);
    void operator = (const com_ptr &);
  public:
    com_ptr () : p (0) {}
    ~com_ptr () {if (p) p->Release ();}
    T **operator & () {return &p;}
    T *operator -> () const {return p;}
    operator T * () const {return p;}
  };

  const int ARGS_MAX = 2048;
}

// "パス" の形の引数 ARGS からパスを取り出す
static bool
args_to_path (wchar_t *args)
{
  size_t l = wcslen (args);
  if (l < 3 || args[0] != '"' || args[l - 1] != '"')
    return false;
  args[l - 1] = 0;
  memmove (args, args + 1, (l - 1) * sizeof *args);
  return true;
}

static HRESULT
create_link (const jump_list_item &item, const wchar_t *program, const wchar_t *icon,
             IShellLinkW **link)
{
  wchar_t args[ARGS_MAX];
  if (wcslen (item.path) + 3 > ARGS_MAX || wcschr (item.path, '"'))
    return E_INVALIDARG;
  args[0] = '"';
  wcscpy_s (args + 1, ARGS_MAX - 1, item.path);
  wcscat_s (args, ARGS_MAX, L"\"");

  HRESULT hr = CoCreateInstance (CLSID_ShellLink, 0, CLSCTX_INPROC_SERVER, IID_PPV_ARGS (link));
  if (FAILED (hr))
    return hr;
  IShellLinkW *sl = *link;
  if (FAILED (hr = sl->SetPath (program))
      || FAILED (hr = sl->SetArguments (args))
      || FAILED (hr = sl->SetIconLocation (icon, 0)))
    return hr;
  // ツールチップ。長すぎて付けられなくてもかまわない
  sl->SetDescription (item.path);

  com_ptr <IPropertyStore> store;
  if (FAILED (hr = sl->QueryInterface (IID_PPV_ARGS (&store))))
    return hr;
  PROPVARIANT pv;
  if (FAILED (hr = InitPropVariantFromString (item.title, &pv)))
    return hr;
  hr = store->SetValue (PKEY_Title, pv);
  PropVariantClear (&pv);
  return FAILED (hr) ? hr : store->Commit ();
}

// 利用者が削除した項目 REMOVED に PATH があれば真
static bool
removed_p (IObjectArray *removed, UINT n, const wchar_t *path)
{
  for (UINT i = 0; i < n; i++)
    {
      com_ptr <IShellLinkW> sl;
      wchar_t args[ARGS_MAX];
      if (SUCCEEDED (removed->GetAt (i, IID_PPV_ARGS (&sl)))
          && SUCCEEDED (sl->GetArguments (args, ARGS_MAX))
          && args_to_path (args) && !_wcsicmp (args, path))
        return true;
    }
  return false;
}

HRESULT
set_jump_list (const wchar_t *app_id, const wchar_t *category,
               const wchar_t *program, const wchar_t *icon,
               const jump_list_item *items, int n,
               void (*removed) (const wchar_t *path, void *arg), void *arg)
{
  com_ptr <ICustomDestinationList> list;
  HRESULT hr = CoCreateInstance (CLSID_DestinationList, 0, CLSCTX_INPROC_SERVER,
                                 IID_PPV_ARGS (&list));
  if (FAILED (hr))
    return hr;
  if (!n)
    return list->DeleteList (app_id);
  if (FAILED (hr = list->SetAppID (app_id)))
    return hr;

  UINT slots, nremoved = 0;
  com_ptr <IObjectArray> removed_items;
  if (FAILED (hr = list->BeginList (&slots, IID_PPV_ARGS (&removed_items)))
      || FAILED (hr = removed_items->GetCount (&nremoved)))
    return hr;
  for (UINT i = 0; i < nremoved; i++)
    {
      com_ptr <IShellLinkW> sl;
      wchar_t args[ARGS_MAX];
      if (SUCCEEDED (removed_items->GetAt (i, IID_PPV_ARGS (&sl)))
          && SUCCEEDED (sl->GetArguments (args, ARGS_MAX))
          && args_to_path (args))
        removed (args, arg);
    }

  com_ptr <IObjectCollection> links;
  if (FAILED (hr = CoCreateInstance (CLSID_EnumerableObjectCollection, 0, CLSCTX_INPROC_SERVER,
                                     IID_PPV_ARGS (&links))))
    return hr;
  UINT nlinks = 0;
  for (int i = 0; i < n; i++)
    {
      if (removed_p (removed_items, nremoved, items[i].path))
        continue;
      com_ptr <IShellLinkW> sl;
      if (SUCCEEDED (create_link (items[i], program, icon, &sl))
          && SUCCEEDED (links->AddObject (sl)))
        nlinks++;
    }

  if (nlinks)
    {
      com_ptr <IObjectArray> array;
      if (FAILED (hr = links->QueryInterface (IID_PPV_ARGS (&array))))
        return hr;
      hr = list->AppendCategory (category, array);
      if (hr == E_ACCESSDENIED)
        {
          list->AbortList ();
          return S_FALSE;
        }
      if (FAILED (hr))
        return hr;
    }
  return list->CommitList ();
}
