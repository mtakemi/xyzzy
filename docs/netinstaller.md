NetInstaller
============

xyzzy の拡張 (パッケージ) を、一覧から選んでインストール・更新・削除するツールです。
Masashi Hattori 氏の [NetInstaller for xyzzy](https://github.com/torihat/ni) をもとに、今の xyzzy に合わせて作り直しました。

**パッケージは、パソコンで何でもできるプログラムです。信頼できるサイトだけを登録してください。**


使い方
------

    M-x netinstaller

最初はサイトが登録されていません。`a` で、パッケージの一覧 (packages.l) の URL か、ローカルのファイルを登録してください。

インストールしたパッケージの設定を起動時に読み込むには、.xyzzy に次のように書きます。

```lisp
(ni-autoload)
```

以前の `(require "ni/setup")` も、そのまま書いておいて構いません。

パッケージは xyzzy のフォルダに入ります。`Program Files` のように書き込みに権限が必要な場所では使えません。


### 必要なもの

zip、cab、https には、ほかに必要なものはありません。それ以外の書庫には、書庫 DLL が必要です。

| 形式 | 64bit 版の xyzzy で使う DLL |
|---|---|
| zip | 不要 |
| cab | 不要 |
| lzh | UnLha64x.dll |
| tar.gz (tgz) | tar64.dll |
| 7z | 7-zip64.dll |
| rar | unrar64j.dll と unrar64.dll |

### プロキシ

.xyzzy に次のように書きます。

```lisp
(setq *http-proxy* "http://proxy.example.com:8080")
```

認証 (Basic) が要るときは `"http://ユーザー名:パスワード@proxy.example.com:8080"` とします。英数字以外の文字は `%40` (`@`) のように書いてください。プロキシを通さないホストは `*http-no-proxy*` で指定します。

以前の `ni::*http-proxy-host*`、`ni::*http-proxy-port*`、`ni::*http-proxy-user*`、`ni::*http-proxy-pass*`、`ni::*http-direct-connect-list*` も使えます。`(require "ni/setup")` より後に書いてください。

Windows の設定の取得と、NTLM などの認証には対応していません。

### キー

サイトの一覧

| キー | 動作 |
|---|---|
| Enter、Space | パッケージの一覧を開く |
| c | カテゴリー別に表示 |
| r / R | その行のサイト / すべてのサイトの一覧を更新 |
| a | サイトを追加 |
| d | サイトの登録を削除 |
| C-k / C-y | サイトを切り取り / 貼り付け |
| o | サイトをブラウザで開く |
| q | 終了 |

パッケージの一覧

| キー | 動作 |
|---|---|
| Enter | マークをつける / はずす |
| U | 更新のあるパッケージにマークをつける |
| a / A | すべてにマークをつける / はずす |
| i / I | その行 / マークしたパッケージをインストール (更新) |
| d / D | その行 / マークしたパッケージを削除 |
| Space、n、p | 詳細を表示 (その行、次、前) |
| t | 表示の切り替え (すべて、インストール済み、未インストール) |
| q | 閉じる |

依存するパッケージは、自動ではインストールしません。詳細の「依存」を見て選んでください。


### 確認が出るとき

  * https ではないサイトを登録するときと、そのサイトから (起動してから初めて) インストールするとき。一覧もハッシュも、途中で書き換えられていても分かりません
  * 一覧にハッシュがないパッケージを取得するとき。改ざんされていないか確かめられません
  * 同じ名前のパッケージを、別のサイトから入れ直すとき
  * 注意の要る場所にファイルを置くとき。前の版からあったファイルでは聞きません
    * ほかのファイルの上書き。xyzzy に同梱の `reference/reference.xml` や `etc/` のキーワードファイルを、古いもので上書きしないようにしてください
    * xyzzy.exe と同じフォルダの DLL、プログラム、設定
    * 同梱の Lisp と同じ名前のファイル (`site-lisp/` のほうが先に読み込まれます)

次のものはインストールできません。

  * xyzzy のフォルダの外に書き込むもの (`..` や `~` のフォルダを含む名前)
  * lisp/ の下など、xyzzy 本体のファイルを置き換えるもの
  * 起動時に自動で読み込まれるもの (`.xyzzy`、`siteinit.l`)
  * Shift_JIS にない文字や、Windows で特別な意味になる名前 (`nul`、`NETINS~1` など) を含むもの
  * NetInstaller 自身 (同梱しているため)


以前の NetInstaller を使っていた場合
------------------------------------

xyzzy を終了してバックアップを取り、**site-lisp/ni だけを、xyzzy のフォルダの外へ移動してください。** ほかはそのまま使います。

| フォルダ | 内容 | 移行するとき |
|---|---|---|
| site-lisp/ni | 以前の NetInstaller 本体 | **移動する** |
| site-lisp/ni-autoload | インストールしたパッケージの、起動時の設定 | 残す |
| site-lisp/ni-before-uninstall | パッケージを削除する前に読み込む、後始末の Lisp | 残す |
| .netinst | 登録したサイトと、インストールの記録 | 残す |

site-lisp/ni が残っていると、.xyzzy の `(require "ni/setup")` で以前のものが読み込まれます。エラーにはならないので、気付かないことがあります。

ni-autoload と ni-before-uninstall は消さないでください。パッケージが起動時に読み込まれなくなったり、削除するときの後始末が行われなくなったりします。中のファイルは、パッケージを削除すると一緒に消えます。

.xyzzy の `(require "ni/setup")` と `(ni-autoload)` は、書き換えなくて構いません。ただし、`ni::http-get-url` など、なくなった内部の関数を使う設定は動きません。

一覧に以前の「NetInstaller」が残っていれば、site-lisp/ni を移動したあとで削除して構いません。

以前とは次の点が違います。

  * 取得と展開が済んでからファイルを置き換え、途中で失敗したら元に戻します
  * 更新したとき、古い `.lc` を残しません
  * サイトの名前ではなく、登録した URL でサイトを見分けます。ほかのサイトのパッケージの「更新」にはなりません
  * 削除したとき、空になったフォルダも削除します。書庫に空のフォルダがあれば、以前と同じように作ります
  * サイトの一覧を更新できなくても、登録と前の一覧を残します
  * 古いサイトの多くは閉鎖されています。また、古い拡張には 64bit 版で動かないものがあります ([64bit 版への移行ガイド](x64-migration.md))


パッケージの配布
----------------

### 一覧 (packages.l)

次の内容のファイルを、https の URL で公開します。

```lisp
; -*- Encoding: utf-8 -*-
("name"        . "サイト名")
("author"      . "配布者")
("url"         . "サイトの URL")
("description" . "サイトの説明")
("packages"
 (("name"        . "foo-mode")
  ("version"     . "1.0.0")
  ("time"        . 4007026800)
  ("file"        . "foo-mode-1.0.0.zip")
  ("src"         . "https://example.com/foo-mode-1.0.0.zip")
  ("sha256"      . "...")
  ("description" . "説明")
  ("category"    "Editing")))
```

| 項目 | 内容 |
|---|---|
| name | 名前 (必須) |
| version | バージョン |
| time | 更新日時 (universal-time)。増えると「更新あり」になる |
| author | 作成者。省略するとサイトの配布者 |
| file | 保存するファイル名 |
| src | 書庫の URL。自分のパソコンや共有フォルダのファイルは、ローカルに置いた一覧からだけ使えます |
| sha256 | 書庫の SHA-256 |
| md5 | 書庫の MD5。sha256 があれば使わない。以前の NetInstaller のために書く |
| description、changes、notice | 説明、変更点、インストール後に表示する注意 |
| depends、category | 依存するパッケージ、カテゴリー。複数書ける |
| load-after-install | インストール後に読み込むファイル |
| load-before-uninstall | 更新や削除の前に読み込むファイル |
| github、ref、archive-root、install-files | 次の節を参照 |

文字コードは、BOM か 1 行目の `Encoding:` で決まります。どちらもなければ、UTF-8 として正しい日本語なら UTF-8、それ以外は Shift_JIS として読みます。以前の NetInstaller でも使う一覧は、Shift_JIS にしてください。

書けるのは、リスト、文字列、整数、`nil`、コメントだけです。`#.` などは使えません。大きさは 4 MB までです。

サイトは、登録した URL で見分けます。一覧の URL を変えると、利用者には別のサイトのパッケージに見えます。

### 書庫

xyzzy のフォルダに展開する形にします (例: `site-lisp/foo-mode.l`)。起動時に読み込む設定は、`site-lisp/ni-autoload/サイト名/パッケージ名.l` に置きます。更新すると置き換わるので、利用者が書き換えるものは入れないでください。

`load-after-install` のファイルでバイトコンパイルなどをしてファイルを作ったら、記録に加えてください。加えないと、削除したときに残ります。相対パスは、xyzzy のフォルダが基準です。`load-after-install` と `load-before-uninstall` の `~/` も、xyzzy のフォルダを指します。

```lisp
(ni::add-installed-files '("site-lisp/foo-mode.lc"))
```

`ni::*install-status*` で、更新 (`ni::*install-status-update*`) と削除 (`ni::*install-status-uninstall*`) を区別できます。

### GitHub のリポジトリ

`github` を書くと、GitHub が作る zip をそのまま使えます。`src` と `file` は省略できます。

```lisp
(("name"    . "foo-mode")
 ("version" . "1.0.0")
 ("time"    . 4007026800)
 ("github"  . "owner/repo")
 ("ref"     . "v1.0.0")
 ("sha256"  . "...")
 ("install-files" ("src/foo.l" . "site-lisp/")
                  ("lib/"      . "site-lisp/foo/")))
```

  * `ref` はタグ、ブランチ、コミットです。省略すると既定のブランチになります
  * zip の先頭のフォルダ (`repo-ref/`) は自動で外します。GitHub 以外の zip では、`("archive-root" . "dir/")` で外すフォルダを指定できます
  * `install-files` は、インストールするファイルとインストール先です。`/` で終わるものはフォルダです
  * `install-files` がなければ、`site-lisp/` `etc/` `reference/` の下を入れます。`site-lisp/` がなければ、一番上の `*.l` (テスト用を除く) と、それと同じ名前のフォルダを `site-lisp/` に入れます。それ以外 (一番上の `*.ini` や空のフォルダなど) は入らないので、必要なら `install-files` に書いてください (例: `("foo.ini" . "")` は xyzzy のフォルダに入れる)

ブランチを指定すると内容が変わるので、ハッシュは書けません。利用者には、インストールのたびに確認が出ます。GitHub がタグの zip を作り直すと、内容が同じでもハッシュが変わることがあります。確実にするには、自分で作った zip を Release に添付して、`src` に書いてください。

### 一覧の作成

次の関数で、`ni::*local-data-file*` (既定は `.netinst/packages.l`) に一覧を作れます。ハッシュも計算します。

  * `ni::local-site-manage`: サイトの情報を編集
  * `ni::local-app-add`: パッケージを追加・更新
  * `ni::local-app-delete`: パッケージを削除
