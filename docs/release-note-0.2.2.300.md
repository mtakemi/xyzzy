xyzzy リリースノート
====================

  * バージョン: 0.2.2.300
  * リリース日: 2026-12-24
  * ホームページ: <https://github.com/mtakemi/xyzzy>


重要なお知らせ
--------------

  * **オリジナルの 0.2.2.253 をもとにした派生版です**

    [xyzzy-022/xyzzy] とは別に開発しています。不具合は[こちらの Issues](https://github.com/mtakemi/xyzzy/issues) に報告してください。
    オリジナルの番号と重ならないように、0.2.2.300 から始めました。
    `(software-version)` で新しさを比べている Lisp は、今までどおり動きます。

  * **Windows 10 以降専用になりました**

    Windows 8.1 以前では動作を確認していません。

  * **64bit 版が標準になりました**

    32bit 版は移行期間のために残していますが、非推奨です。将来廃止する予定です。

    ほとんどの Lisp はそのまま動きますが、64bit 版では以下のものが使えません。

    * 32bit の DLL と、32bit 版しかない COM
    * ポインタやハンドルを `c:int` で受け渡している Lisp
    * 電八との連携

    書き換え方と、代わりに使う書庫 DLL は [64bit 版への移行ガイド] を参照してください。


インストール
------------

インストーラはありませんので zip を展開するだけです。
インストールから初期設定までは以下を参照してください。

  * [QuickTour - XyzzyWiki]


アップデート
------------

以下の手順で 0.2.2.235 以降からアップデートしてください。

  1. 使っている xyzzy のバックアップ取得
  2. 0.2.2.300 を上書き
  3. $XYZZY/html があれば削除 ($XYZZY/docs/old に移動しています)
  4. xyzzy.exe 起動

xyzzy.wxp は、版が変わると自動で作り直されるので、削除しなくても構いません。
lisp/ 配下のファイルだけを入れ替えたときは、xyzzy.wxp を削除してから起動してください。

lisp/ 配下や etc/ 配下をカスタマイズしている場合は
上書き後に再度カスタマイズをお願いします。

32bit 版から 64bit 版に替える場合は、以下も行ってください。

  * site-lisp/ 配下などの Lisp のうち `foreign` を使っているものを、64bit 版でバイトコンパイルし直す
  * 書庫 DLL を 64bit 版に入れ替える (7-zip64.dll、tar64.dll、unrar64j.dll、UnLha64x.dll)


互換性に影響する変更
--------------------

  * DDE サーバーを起動時に登録しなくなりました

    DDE サーバーは送られてきた Lisp の式を認証なしで評価するため、必要な人だけが有効にするようにしました。
    外部のツールから DDE で xyzzy を操作している場合は、.xyzzy に以下を追加してください。

        (start-dde-server)

    `dde-initiate` など、xyzzy からほかのアプリに接続する機能は今までどおり使えます。

  * xyzzy-server (xyzzycli.exe) は、同じユーザーのプロセスから送られた式だけを評価するようになりました

    権限が xyzzy より低いプロセスからの式も受け付けません。

  * SSL/TLS の接続は TLS 1.2 と TLS 1.3 だけを使うようになりました

    TLS 1.1 以下にしか対応していないサーバーには接続できません。
    また、失効した証明書のサーバーにも接続しなくなりました (失効を確認できないときは接続します)。

  * 展開先の外を指すファイル名 (`../` や絶対パスなど) を含む書庫は展開しなくなりました

    安全な名前のファイルだけを指定すれば展開できます。

  * シェル、`diff`、`ispell` などを、カレントディレクトリから起動しなくなりました

    編集中のファイルのあるフォルダに同じ名前のプログラムが置いてあると、本物の代わりに起動していました。
    xyzzy 自身が使うプログラムは、PATH などから探してフルパスで起動します。
    カレントディレクトリにしかないときはエラーになるので、使う場合は `*diff-command-name*` などに場所も書いてください。

    `#ifdef` を隠す機能では、フォルダにある .hide-if の内容を、初めて使うときに確認します。

  * 利用条件やソースが分からないファイルを、配布物から外しました

    * 五目並べ (gomoku.l)
    * 辞書を作るツール (etc/gendic.exe、etc/gendicnm.exe)
    * 電八の拡張用の DLL (etc/dxflush.dxa)

    使っている場合は、0.2.2.253 のものをそのまま使えます (上書きで更新すれば残ります)。
    作成済みの辞書も、今までどおり使えます。
    五目並べはメニューから外したので、`M-x load-library` で gomoku を読み込んでから `M-x gomoku` を実行してください。

  * 新しいファイルと、ASCII だけのファイルの文字コードを UTF-8 (BOM なし) にしました

    今までは Shift_JIS でした。ASCII だけのファイルは、日本語を足して保存すると UTF-8 になります。
    Shift_JIS などと判定できるファイルは、今までどおり元の文字コードで保存します。

    `.bat`、`.cmd`、`.vbs`、`.wsf`、`.reg`、`.ini`、`.inf` は、UTF-8 の日本語を正しく読めないことがあります。
    日本語を含めて初めて保存するときに、Shift_JIS にするかを確認します (`.ps1` などでは、BOM 付きの UTF-8 にするか)。
    対象は `*confirm-encoding-alist*` で変更できます。`nil` にすると確認しません。

    すべて今までどおりにするには、.xyzzy に以下を追加してください。

        (setq *find-file-default-encoding* nil)

    Lisp が一時的に使うバッファの文字コード (`*default-fileio-encoding*`) は、互換性のため変えていません。

  * `os-major-version` などが実際の Windows のバージョンを返すようになりました

    今までは Windows 10/11 でも Windows 8 の値を返していました。
    `*features*` と `os-platform` は互換性のため変えていません。


機能追加
--------

  * リモートのファイルを扱う拡張を使えるようにしました

    `register-remote-file-handler` で `/方式:場所:パス` という名前のファイルを扱う関数を登録すると、
    ファイルを開く・保存する、ファイル名の補完、ファイラ、Grep、Gresreg、セッション、シェル、端末から使えます。
    操作の一覧は `lisp/remote.l` の先頭にあります。

    ssh や Docker でつながる場所のファイルを編集する拡張 (tramp) は、xyzzy には含まれません。別に入れてください。

    セッションにはリモートの名前を記録し、読み込むときに接続してよいかを 1 回だけ確認します。
    「いいえ」なら記録から外し、「あとで」なら次に読み込むときにまた確認します。

  * WSL のファイル (`//wsl.localhost/ディストリビューション/パス`) では、新しいファイルと改行のないファイルの改行コードを LF にしました

    まだファイルに保存していないバッファを、WSL に保存するときも同じです。リモートのファイルを扱う拡張でも使います。
    `*remote-default-eol-code*` で変更できます (`nil` にすると、ローカルと同じになります)。

  * 編集しているファイルの場所で端末を開く `M-x open-terminal` を追加しました

    カレントバッファのファイルのディレクトリで Windows Terminal を開きます。
    WSL と、拡張で開いたリモートのファイルでは、接続先のシェルを開きます。
    `vim` や `top` のように画面全体を使うプログラムも使えます。

    `C-u M-x open-terminal` とすると、必ずローカルの端末を開きます。
    Windows Terminal がなければ普通のコンソールで開きます (`*open-terminal-use-windows-terminal*` を `nil` にしたときも)。
    xyzzy とは別に接続するので、パスワードは端末で入力します。

  * パスワードなどを入力し、期限つきで覚える関数を追加しました

    `read-secret-string` は、入力した文字を `*` で表示し、キーボードマクロにも最近のキーにも残しません。
    `secret-put` と `secret-get` などは、メモリの中だけに覚えます。拡張 (tramp など) が使います。

    覚えておく時間は `*secret-cache-expiry*` (初期値は 2 時間)、覚えるかどうかは `*secret-cache*` で変更できます。
    `M-x clear-secrets` で、すべて忘れます。

  * 終了時の「サブプロセスが走っています」の確認に、動いているプロセスの名前を表示するようにしました

  * HTTP / HTTPS のクライアントを追加しました

        (require "http")
        (http-response-body (http-get "https://www.example.com/"))

    `http-get`、`http-post`、`http-head`、`http-request` があります。
    リダイレクト、gzip、chunked に対応し、サーバー証明書は既定で検証します。
    受け取る大きさは 100 MB までです (`*http-max-response-size*` で変更できます)。
    `:decode-content` を `nil` にすると、gzip の本文を展開せずに返します。
    `*http-proxy*` を設定すると、プロキシを通します (認証は、なしか Basic)。
    Cookie の保存と、サーバーの認証には対応していません。

  * [NetInstaller] を同梱しました

    `M-x netinstaller` で、拡張を一覧から選んでインストール・更新・削除できます。
    https のサイトと GitHub のリポジトリに対応し、zip は書庫 DLL がなくても展開できます。lzh などには書庫 DLL が必要です。

    以前から NetInstaller を使っている場合は、site-lisp/ni だけを xyzzy のフォルダの外へ移動してください。残っていると、以前のものが読み込まれることがあります。
    site-lisp/ni-autoload と site-lisp/ni-before-uninstall は、消さずに残してください。
    登録したサイトやインストールの記録は、そのまま使えます。

  * 64bit 版の書庫 DLL に対応しました (64bit 版のみ)

    7-zip64.dll、tar64.dll、unrar64j.dll、UnLha64x.dll を使えます。zip は 7-zip64.dll で扱います。

  * UTF-8 の Lisp ファイルを読み込めるようにしました

    1 行目のモード行に `Encoding: utf-8` と書くか、BOM を付けると、`load` と `compile-file` が UTF-8 として読みます。
    どちらもなければ、ファイル全体が UTF-8 として正しく、かなや漢字を含むときだけ UTF-8 として、それ以外は今までどおり Shift_JIS として読みます。

        ;;; -*- Mode: Lisp; Encoding: utf-8 -*-

  * `make-process` に `:pseudo-console` を追加しました (Windows 10 1809 以降)

    標準入出力ではなくコンソールを読み書きするプログラム (ssh のパスワード入力など) とやり取りできます。
    `process-send-console-string`、`set-process-console-filter`、`process-console-filter` もあわせて追加しました。
    `:pseudo-console` に `:input` を指定すると、標準入力もコンソールになります (`docker exec -it` など)。

  * 以下の関数と変数を追加しました

    * `start-dde-server`、`stop-dde-server`、`dde-server-running-p`
    * `set-process-query-on-exit-flag`、`process-query-on-exit-flag`
    * `exclude-current-directory-from-program-search`
    * `set-buffer-display-file-name`、`get-buffer-display-file-name`
    * `*minibuffer-default-directory-function*`
    * `si:unicode-file-information`、`si:unicode-create-directory`、`si:unicode-move-file`、`si:shift-jis-string-p`


バグ修正
--------

  * SSL/TLS の接続で、最後に届いたデータが失われることがある問題を修正

  * SSL/TLS の接続で、再ネゴシエーションに失敗することがある問題と、クライアント証明書を要求されると処理が終わらなくなることがある問題を修正

  * SSL/TLS の接続を `finish-output` せずに閉じると、残っていたデータが暗号化されずに送られる問題を修正

    閉じずに使わなくなったときも同じでした。相手には届かず、通信経路では読めました。
    閉じるときは暗号化して送り、閉じずに使わなくなったときは送らずに捨てます。

  * SSL/TLS の接続と同時に届いたデータが失われることがある問題と、16 KB を超えるデータを `socket-stream-send-oob-data` で送ると異常終了することがある問題を修正

  * 7-zip32.dll を使うと、2 回目以降の書庫の操作やほかの DLL の読み込みに失敗することがある問題を修正

  * `ole-enumerator-skip` で COUNT を省略すると異常終了し、指定しても 1 つしか読み飛ばさない問題を修正

  * `backup-by-copying` が `t` のとき、隠しファイルとシステムファイルを保存できない問題を修正

  * メッセージボックスやダイアログで Shift_JIS にない文字が文字化けする問題を修正

    表示できない文字は `?` になります。

  * ハッシュテーブルの要素の追加と削除を繰り返すと、使用するメモリが増え続ける問題を修正

  * `sleep-for` や `sit-for` の間に動いたタイマーの中でも待つと、元の `sleep-for` が終わらなくなることがある問題を修正

  * UTF-8 や LF のバッファで `execute-region` を実行すると、日本語が文字化けすることがある問題を修正

  * `si:www-url-encode` の引数や長いパスによって、異常終了することがある問題を修正


その他
------

  * 起動時間を短縮

    起動するたびに設定をすべて書き直していたのを、値が変わった項目だけを書くようにしました。
    USB 接続のハードディスクなど、書き込みの遅いディスクで効果があります。

  * バッファのセキュリティ チェック (/GS) を有効化

  * 同梱しているバイナリの SHA-256 と出所を etc/BINARIES.txt に記載

  * 異常終了したときの xyzzy.BUG に、64bit 版でも関数の呼び出し履歴を出力

  * リファレンスに抜けていた関数を追記し、DTD との不一致を修正 (#417)

  * ソケットを Winsock 2 に移行 (IPv4 のみ)

  * SSL/TLS の処理 (src/sockssl.cc) を書き直し

  * zlib 1.3.1 へ更新

  * Visual Studio 2026 に移行

  * ソースコードの文字コードを UTF-8 に変更

    0.2.2.253 以前の xyzzy は UTF-8 の Lisp を Shift_JIS として読むので、日本語を含む同梱の Lisp ファイルは、文字化けしたり、読み込めなかったりする可能性があります。

  * プラグイン用の静的ライブラリの 64bit 版 (etc/libxpi64.lib) を追加

  * `run-tests.bat -batch` を追加し、GitHub Actions でビルドとテストを実行


既知の問題
----------

  * ローカルのファイルでは、Shift_JIS にない文字を含む名前を扱えません

    ファイラでは `?` と表示され、開くことができません。
    リモートからコピーしたファイルも同じですが、ファイル自体は正しい名前で保存されています。

  * リモートのファイル名に「ゔ」(ひらがな) が含まれていると開けません

  * 自分で入力したコマンドや追加した Lisp が、名前だけで起動したプログラムは、カレントディレクトリからも探します

    Windows の仕様です。他人から受け取ったフォルダを扱うときは、.xyzzy に以下を書くと防げます。

        (exclude-current-directory-from-program-search)

    この設定は、xyzzy から起動したバッチファイルなどにも引き継がれます。
    カレントディレクトリのプログラムは、`.\foo` のように場所を書けば実行できます。

  * <https://github.com/mtakemi/xyzzy/issues>


`(provide "xyzzy-0.2.2.300")`

  [QuickTour - XyzzyWiki]: http://xyzzy.s53.xrea.com/wiki/index.php?QuickTour
  [64bit 版への移行ガイド]: x64-migration.md
  [NetInstaller]: netinstaller.md
  [xyzzy-022/xyzzy]: https://github.com/xyzzy-022/xyzzy
