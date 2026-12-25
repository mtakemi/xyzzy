# 64bit 版 (x64) への移行ガイド

xyzzy は 64bit 版が標準です。32bit 版 (x86) は移行期間のために残していますが、将来廃止する予定です。
ほとんどの Lisp はそのまま動きます。書き換えが必要なのは、次のものです。

- `foreign` / `winapi` パッケージで DLL の関数を呼び出しているもの
- System32 のフォルダやレジストリの、32bit 側を見ていたもの
- 32bit の DLL や、32bit 版しかない COM を使っているもの

`foreign.l` のマクロは、コンパイルするときに型の大きさを決めます。32bit 版で作った .lc は 64bit 版では使えないので、**64bit 版でバイトコンパイルし直してください**。

## 32bit 版と 64bit 版を見分ける

`#+win64` / `#-win64` か、`(featurep :win64)` で分けます。

| feature | 32bit 版 | 64bit 版 |
|---|---|---|
| `:win64` | なし | あり |
| `:wow64` | あり (64bit の Windows の上) | なし |
| `:x64` | あり (64bit の Windows の上) | あり |

`:x64` はコンピュータの種類を表すので、xyzzy が 64bit 版かどうかの判定には使えません。

## DLL の関数を呼び出しているとき

### ポインタとハンドルは、ポインタ型で受け渡す

`c:int` と `c:long` は 64bit 版でも 32bit です。ポインタやハンドルに使うと、上位の 32bit が失われます。
エラーにはならず、不正なアドレスとして使われて異常終了することがあります。

```lisp
;; 64bit 版では、戻り値のアドレスの上位が失われる
(c:define-dll-entry c:int GetModuleHandleA (c:int) "kernel32")

;; どちらの版でも正しく動く
(c:define-dll-entry c:void* GetModuleHandleA (c:void*) "kernel32")
```

| 型 | 32bit 版 | 64bit 版 |
|---|---|---|
| `c:char` | 1 | 1 |
| `c:short` | 2 | 2 |
| `c:int`、`c:long`、`c:u_int`、`c:u_long` | 4 | 4 |
| `c:void*`、`(TYPE *)` | 4 | 8 |
| `c:size_t`、`c:ptrdiff_t` | 4 | 8 |

Win32 API の型は、次のように置き換えます。

| Win32 API | 使う型 |
|---|---|
| `HANDLE`、`HMODULE`、`HWND` などのハンドル、`LPVOID`、`LPCSTR` などのポインタ | `c:void*` |
| `WPARAM`、`UINT_PTR`、`ULONG_PTR`、`DWORD_PTR`、`SIZE_T` | `c:size_t` |
| `LPARAM`、`LRESULT`、`INT_PTR`、`LONG_PTR` | `c:ptrdiff_t` |
| `DWORD`、`UINT` | `c:u_long`、`c:u_int` |
| `BOOL`、`LONG`、`int` | `c:int`、`c:long` |

`GetWindowLong` / `SetWindowLong` でポインタを読み書きしているときは、`GetWindowLongPtr` / `SetWindowLongPtr` にします。この 2 つは 32bit の user32.dll にはないので、両方の版で動かすなら `#+win64` で分けます。

### 構造体の大きさと位置を、数値で書かない

ポインタを含む構造体は、大きさもメンバの位置も変わります。数値を直接書かずに、`c:c-struct-size-of` と `c:c-struct-offset-of` で求めます。ポインタの配列の要素の大きさは `(c:c-size-of c:void*)` です。

`si:unpack-uint32` などでチャンクからアドレスを読んでいるときも、64bit 版では `si:unpack-uint64` にします。

```lisp
(defun unpack-pointer (chunk offset)
  #+win64 (si:unpack-uint64 chunk offset)
  #-win64 (si:unpack-uint32 chunk offset))
```

**注意**: `c:define-c-struct` は、構造体の末尾の詰め物を**最初のメンバ**の境界に合わせます。C のコンパイラは、いちばん大きいメンバの境界に合わせます。そのため、最初のメンバより大きい境界のメンバがあり、最後が小さいメンバで終わる構造体は、`c:c-struct-size-of` が C の `sizeof` より小さくなることがあります。

```lisp
;; C の sizeof は 24、c:c-struct-size-of は 20
(c:define-c-struct foo
  (c:u_long cb)
  (c:void* p)
  (c:u_short w))
```

`cbSize` のように大きさを API に渡すときは、C の `sizeof` と同じか確かめてください。違うときは、末尾に詰め物のメンバを足します。

### 呼び出し規約と関数名

- 64bit 版の呼び出し規約は 1 種類です。`:convention` は書いたままでかまいません (無視されます)。
- 32bit の DLL の `_name@8` のような修飾された名前は、64bit の DLL にはありません。修飾のない名前にします。

### コールバック

`c:defun-c-callable` の引数と戻り値の型も同じです。たとえばウィンドウプロシージャの `WPARAM`、`LPARAM`、`LRESULT` は 64bit です。`EnumWindows` のように値を渡せるコールバックの `LPARAM` も同じです。

## フォルダとレジストリ (WOW64)

64bit の Windows は、32bit のプログラムが System32 や一部のレジストリを使うと、32bit 用の場所に振り替えます。64bit 版の xyzzy は振り替えられません。

| 指定した場所 | 32bit 版が実際に見る場所 | 64bit 版が実際に見る場所 |
|---|---|---|
| `C:/Windows/System32` | `C:/Windows/SysWOW64` | `C:/Windows/System32` |
| `C:/Windows/Sysnative` | `C:/Windows/System32` | 存在しない |
| `HKEY_LOCAL_MACHINE\SOFTWARE` | `HKEY_LOCAL_MACHINE\SOFTWARE\WOW6432Node` | `HKEY_LOCAL_MACHINE\SOFTWARE` |
| 環境変数 `ProgramFiles` | `C:\Program Files (x86)` | `C:\Program Files` |

- `Sysnative` を使っている設定は、64bit 版では `System32` にします。

  ```lisp
  (defvar *system-directory*
    (merge-pathnames #+wow64 "Sysnative" #-wow64 "System32"
                     (si:getenv "SystemRoot")))
  ```

- 32bit のプログラムがレジストリに書いた設定を読むときは、`SOFTWARE\\WOW6432Node\\...` を指定します。
- 32bit のプログラムのフォルダは、環境変数 `ProgramFiles(x86)` で分かります。
- xyzzy 自身の設定 (`HKEY_CURRENT_USER\Software\Free Software\xyzzy`) は振り替えの対象ではないので、どちらの版からも同じものが見えます。

## 32bit の DLL と COM

64bit 版は、32bit の DLL を読み込めません。同じプロセスの中で動く COM (ActiveX など) も、64bit 版が必要です。`ScriptControl` (msscript.ocx) には 32bit 版しかありません。

別のプロセスで動くもの (Excel などの COM や、`call-process` で起動するプログラム) は、32bit 版でも使えます。

| 32bit 版で使うもの | 64bit 版で使うもの |
|---|---|
| 7-ZIP32.DLL | 7-zip64.dll |
| UNZIP32.DLL、ZIP32J.DLL | 7-zip64.dll |
| TAR32.DLL | tar64.dll |
| UNRAR32.DLL | unrar64j.dll (RarLab の unrar64.dll も必要) |
| UNLHA32.DLL | UnLha64x.dll |
| そのほかの書庫 DLL | なし |
| etc/libxpi.lib (ペインを作るプラグイン用) | etc/libxpi64.lib |
| 電八との連携 (den8util.dll) | なし |

## うまく動かないとき

異常終了すると、xyzzy のフォルダに `xyzzy.BUG` ができます。「Lisp stack trace」に呼び出し中の Lisp の関数が出るので、DLL の関数を呼んでいる箇所の型を見直してください。
