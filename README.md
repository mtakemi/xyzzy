# xyzzy

[![CI](https://github.com/mtakemi/xyzzy/actions/workflows/ci.yml/badge.svg?branch=develop)](https://github.com/mtakemi/xyzzy/actions/workflows/ci.yml?query=branch%3Adevelop)
[![Release](https://img.shields.io/github/v/release/mtakemi/xyzzy)](https://github.com/mtakemi/xyzzy/releases/latest)
[![Windows 10+ x64](https://img.shields.io/badge/Windows-10%2B%20x64-0078D4)](#サポート-os)
[![License: MIT](https://img.shields.io/github/license/mtakemi/xyzzy)](LICENSE)
[![Ask DeepWiki](https://img.shields.io/badge/Ask-DeepWiki-0969DA)](https://deepwiki.com/mtakemi/xyzzy)

xyzzy は[亀井哲弥氏](http://www.jsdlab.co.jp/~kamei/) が開発した、Common Lisp っぽい言語で拡張可能な
Emacs っぽいテキストエディタのようなものです。
2ch とか Twitter ができたり、テキストファイルの読み書きができます。

現在は亀井氏に変わり有志によって開発が継続しています。

このリポジトリは、[xyzzy-022/xyzzy](https://github.com/xyzzy-022/xyzzy) の 0.2.2.253 をもとにした派生版です。
64bit 版への移行、リモートのファイルを扱う拡張への対応、セキュリティの改善などを加えています。
オリジナルの開発者とは関係がないので、不具合は[こちらの Issues](https://github.com/mtakemi/xyzzy/issues) に報告してください。

  * 変更点: [リリースノート](docs/release-note-0.2.2.303.md)
  * ダウンロード: [Releases](https://github.com/mtakemi/xyzzy/releases)


----

## xyzzy 0.2.2 系列とは

xyzzy 0.2.2 系列は以下の観点を重視したバージョンです。

  * xyzzy 0.2.2.235 との後方互換性
    * xyzzy は過去に作られた資産のうちメンテされていないものが結構ありますが、
      これらを修正せずに動作できることが絶対条件です
    * そのためにはたとえバグでも直さないことがあります
  * Common Lisp との互換性を重視
    * ただし、0.2.2.235 との互換性が保たれる場合のみ
    * CL と動作が違う部分で過去の資産に影響を与えなさそうなものは修正する
    * CL と動作が違う部分で過去の資産に影響を与えるものは、
      common-lisp パッケージまたは common-lisp-user パッケージで定義する
  * 安定性
    * 十分テストしてから粛々とリリースする

以下の観点については特に重視しません。

  * 前方互換性
    * 新規 API に依存したアプリが 0.2.2.235 で動かないのは当たりまえ
    * 前方互換性を気にしていると前に進めない
  * multiframe 版や unicode 版との互換性
    * そもそも上記派生バージョンは 0.2.2.235 と互換性がないから
    * multiframe 版や unicode 版のうち互換性に影響を与えない修正は取り込む

他の派生版との違いは以下のとおりです。

  * multiframe 版と比べて、一つの xyzzy で画面をいっぱい開いたり出来ません。
    その代わり 0.2.2.235 と互換性があります。
  * unicode 版と比べて、ユニコードへの対応が中途半端です。
    その代わり 0.2.2.235 と互換性があります。

用語:

  * 後方互換性 = 0.2.2.235 以前に書かれたものが 0.2.2.236 以降でも動作すること
  * 前方互換性 = 0.2.2.236 以降に書かれたものが 0.2.2.235 でも動作すること


----

## 開発

オリジナルの開発は https://github.com/xyzzy-022 という GitHub Organization で行われています。
この派生版への変更は、https://github.com/mtakemi/xyzzy の開発中の release ブランチに Pull Request を送ってください。以下の方針は、ブランチモデル以外はオリジナルから引き継いでいます。

  * ブランチモデルは [A successful Git branching model] を簡単にしたものです
    * release ブランチ (`release/v0.2.2.303` など): 次のバージョンの開発に使う。前のバージョンを公開したら master ブランチから作り、そのバージョンに入れる修正を直接コミットする
    * master ブランチ: 公開したバージョンの内容。release ブランチから Pull Request で merge する
    * develop ブランチ: 公開したあとに master ブランチを merge して、内容を合わせる (GitHub の既定のブランチ)
    * topic ブランチ (`feature/...`、`fix/...`): 大きな変更や、どのバージョンに入れるか決まっていない変更にだけ使う。入れるときに release ブランチへ merge する
    * Fast Forward な merge だと問題があった時に revert するのが面倒なので、かならず `--no-ff` でマージコミットを生成する (Pull Request では squash と rebase を使わない)
    * master ブランチは常にリリース可能な状態に置く
  * チケット・ドリブン
    * とりあえず気づいたことは GitHub Issues に登録しておく
    * いきなり Pull Request でもよい
    * すでにあるチケットを実装したなら Pull Request 時に元のチケットの番号を記載する
  * チケットの仕方
    * てきとーに
  * ChangeLog は書かない
    * merge 時にコンフリクトしまくってめんどくさい
    * チケットに書けばいい
  * コミットログの書き方
    * Git 流 (メールみたいなやつ) に従うが日本語で良い
    * エンコーディングは UTF-8 で
  * コーディングルール
    * 基本的には元々の亀井さんのコードに合わせます
      * misc/mode-settings.l を読み込んでおいてください
    * ただし、以下の点は変えます
      * ヘッダファイルのプロトタイプ宣言で引数名はちゃんと書く
      * C++ スタイルのキャストを利用 (static_cast, const_cast, reinterpret_cast, dynamic_cast)
        * <http://msdn.microsoft.com/ja-jp/library/cc440191(v=vs.71).aspx>
        * <http://msdn.microsoft.com/ja-jp/library/cc440192(v=vs.71).aspx>
      * XML ドキュメントを記述
        * <http://msdn.microsoft.com/ja-jp/library/ms177227.aspx>
  * push または Pull Request する前に以下を確認
    * `build.bat` と `build.bat Debug` が警告なしでビルドできること
    * `run-tests.bat -batch` がパスすること (終了コード 0)
  * .gitconfig に以下を設定しておく

    ```ini
    [i18n]
            commitencoding = utf-8
            logoutputencoding = utf-8
    [gui]
            encoding = utf-8
    ```

  [A successful Git branching model]: http://keijinsonyaban.blogspot.com/2010/10/successful-git-branching-model.html

----

## リリース

  * リリースは不定期
    * オリジナルは、毎月 29 日（肉の日）の定期リリースのあと、0.2.2.253 (2014-04-29) で止まっている
  * 開発の始め方
    1. master ブランチから `release/vVERSION` ブランチを作る
    2. `src/version.h` の `PROGRAM_MINOR_REVISION` を上げ、`docs/release-note-VERSION.md` を「リリース日: 未定」で作ってコミットする
    3. push して、master ブランチへの Pull Request を下書きで作る。CI はこの Pull Request で動く
       * フォークしたリポジトリなので、宛先がオリジナルにならないように指定する:
         `gh pr create --repo mtakemi/xyzzy --base master --head release/vVERSION --draft`
    4. 修正をコミットするたびに、リリースノートにも書く
  * リリース手順
    1. `docs/release-note-VERSION.md` にリリース日を入れて push し、Pull Request の CI が成功することを確かめる
    2. Pull Request の下書きを解除して、マージコミットで master ブランチに merge する
    3. master ブランチの merge したコミットに `git tag -a v0.2.2.303 -m "xyzzy 0.2.2.303"` のようにタグを作って、push する
    4. GitHub Actions (`.github/workflows/release.yml`) がビルドとテストを行い、zip を付けた Release の下書きを作る
    5. 下書きの内容を確かめて、GitHub の画面で公開する
    6. master ブランチを develop ブランチに `merge --no-ff` して push する
    7. release ブランチは最新の 3 つを残して、古いものを消す (タグは消さない)。公開したバージョンの release ブランチには、もうコミットしない
  * 開発中のバージョンより先に、急ぎの修正を公開するとき
    1. master ブランチから `fix/...` ブランチを作って直す
    2. 開発中のバージョンの番号を 1 つ上げ (ブランチの名前、`src/version.h`、リリースノート)、空いた番号の release ブランチを `fix/...` から作って公開する
    3. 公開したら、master ブランチを開発中の release ブランチに merge する
  * zip には、このリポジトリの CI でビルドしたことの証明 (GitHub の artifact attestation) を付ける。次のように確かめられる
    * `gh attestation verify xyzzy-0.2.2.300.zip --repo mtakemi/xyzzy`
  * 手元で作るときは `dist.bat VERSION`（タグ作成、クリーンビルド、zip 作成。64bit 版を作る。32bit 版は `dist.bat VERSION Win32`）
  * バージョン番号は 0.2.2.x の x 部分をリリースのたびにインクリメント
    * オリジナルの番号と重ならないように、この派生版は 0.2.2.300 から始める
    * 修正の大小にかかわらず常に 1 づつ増やしていく
    * 0.2.2.65535 まで使える


----

## サポート OS

  * Windows 10 以降をサポート
  * 64bit 版 (x64) が標準
    * 32bit 版 (x86) は 64bit 版への移行期間のために残している (非推奨。将来廃止する予定)
    * 32bit 版でしか動かない資産は、64bit 版の DLL などに置き換えて 64bit 版へ移行してほしい
    * 64bit 版では、32bit の DLL と 32bit 版しかない COM コンポーネント (ScriptControl など) は使えない
      * 書庫操作 DLL は、64bit 版がある 7-zip64.dll、tar64.dll、unrar64j.dll (RarLab の unrar64.dll も必要)、UnLha64x.dll を使う。UNZIP32.DLL / ZIP32J.DLL の 64bit 版はないので、zip は 7-zip64.dll で扱う。
        UNLHA32.DLL など、64bit 版がない DLL の形式は 64bit 版では扱えない
      * 電八連携 (den8util.dll) は 64bit 版では使えない
      * ペインを作るプラグインは、64bit 版用には etc/libxpi64.lib をリンクする (32bit 版用は etc/libxpi.lib)
    * `c:define-dll-entry` などで Win32 API を呼んでいる Lisp コードは、ハンドルやポインタを
      `c:int` / `c:long` で受け渡していると 64bit 版では正しく動かない。
      ポインタ型 (`(c:void *)` など) か `c:size_t` を使えば、どちらでも動く
    * 書き換え方と、System32 やレジストリの見え方の違いは、[64bit 版への移行ガイド](docs/x64-migration.md) を参照


----

## ビルド方法

### 環境

  * Visual Studio 2026 (Community 版または Build Tools for Visual Studio 2026)
    * <https://visualstudio.microsoft.com/ja/downloads/>
    * 「C++ によるデスクトップ開発」ワークロード (v145 ツールセット、Windows 10/11 SDK) が必要
    * build.bat は vswhere.exe で Visual Studio を自動検出する
    * Visual Studio 2022 (v143) でビルドする場合は `build.bat Release Build normal x64 "/p:PlatformToolset=v143"` のように指定する
      (`=` を含むオプションは `"` で囲む)
  * Git for Windows
    * <https://gitforwindows.org/>
  * 7zip
    * <http://www.7-zip.org/>
    * リリース作業時のみ
    * 7za.exe をパスの通ったところに置く

### 手順

 1. build.bat
    * デバッグ版は build.bat Debug
    * 64bit 版 (x64) がビルドされる (成果物は x64\Release\)
    * 32bit 版 (非推奨) は build.bat Release Build normal Win32 (成果物は Release\)
    * Release 版はビルドしたほうの xyzzy.exe などがリポジトリ直下にコピーされる。
      32bit 版と 64bit 版を切り替えたら、必ず bytecompile.bat もやり直す
 2. bytecompile.bat
    * lisp\*.lc をすべて削除してから作り直す
 3. ぽけーと待つ
 4. できあがり
 5. run-tests.bat でユニットテストを実行
    * `run-tests.bat -batch` だと結果をコンソールに表示して終了する
      (終了コード 0: すべて成功, 1: 失敗あり, 2: テスト実行中のエラー)

----

## ライセンス

MIT ライセンスです。
詳細は LICENSE ファイルを参照のこと。
