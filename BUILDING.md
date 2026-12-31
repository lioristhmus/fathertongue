# Build and package fathertongue · 開発者向け

[Install the Mac app](README.md) · [Mac版を入れる](README.ja.md) · [Screenshots](SCREENSHOTS.md)

## Build · ビルド

Use an Apple silicon Mac with Swift 6.2 or later, a macOS 26.4 or later SDK, CMake 3.21 or later, Node.js 22.18 or later, npm and Python 3.9 or later. Keep `fathertongue-app` and `fathertongue` next to each other. The app embeds the local browser service. Start in a clean source checkout at the directory containing this file.

Appleシリコン搭載MacでSwift 6.2以降、macOS 26.4以降のSDK、CMake 3.21以降、Node.js 22.18以降、npm、Python 3.9以降を用意します。Macアプリにはブラウザ用サーバーも同梱します。2つのソースフォルダを隣り合わせに保ち、新しい作業用コピーでこのファイルのある場所から実行してください。

```sh
python3 fathertongue-app/scripts/check-model-licenses.py
cd fathertongue
npm ci
npm run typecheck
npm test
npm run package:extension
cd ../fathertongue-app
bash scripts/build-app.sh release --ad-hoc
swift run -c release -j 3 core-tests
cd ..
```

The first build downloads dependencies. The scripts check hashes for Node.js, whisper.cpp and uv. The `--ad-hoc` flag explicitly selects ad hoc signing for the release bundle, independently of any certificate configured for local use. Check the [model inventory](MODEL_LICENSES.md) and [third-party notices](THIRD_PARTY_NOTICES.md) when changing a dependency.

初回は依存ファイルをダウンロードし、Node.js、whisper.cpp、uvのハッシュを照合します。`--ad-hoc` で今回のビルドだけ仮署名を選びます。普段使っているローカル署名の設定は維持されます。

## Package · 配布物を作る

Use a new output folder next to the source directory. For local testing, the site uses copies of all three ZIPs and their checksums. The script checks the Mac bundle, arm64 runtime, helper signatures, extension version and unpacked app before creating the output.

ソースの隣に新しい出力先を指定します。パッケージ作成時に実行環境、署名、拡張との版の一致、ZIPを展開したMacアプリの内容を確認します。ローカル確認用サイトのボタンからは同梱のZIPを取得できます。

```sh
python3 scripts/package-release.py ../preview-0.30.4
cd ../preview-0.30.4/release
shasum -a 256 -c SHA256SUMS.txt
```

| Output · 出力 | Contents · 内容 |
| --- | --- |
| `release/fathertongue-0.30.4-mac-arm64.zip` | Mac app · 仮署名したMacアプリ |
| `release/fathertongue-extension-0.30.4.zip` | Unpacked Chrome extension · 展開用の拡張 |
| `release/fathertongue-openclip-1.0.6.zip` | OpenClip plugin · 選択した文章を翻訳するプラグイン |
| `release/SHA256SUMS.txt` | SHA-256 for all three ZIPs · 3ファイルの照合用 |
| `site/index.html`, `ja.html`, `zh.html`, `ko.html`, `es.html`, `fr.html`, `de.html`, `pt.html` | Static pages in eight languages · 8言語の静的サイト |

## GitHub Releases links · 配布先を設定する

Run the next command from the source root, replacing `OWNER/REPOSITORY` with the project’s GitHub path. It prepares the same four files along with a lean static site. Links point to the three ZIPs and the checksum file under tag `v0.30.4` using the exact filenames above. The script writes files locally. Use the contents of `release/` as release assets and `site/` as the site root when publishing.

リポジトリ名が決まったら、ソースのルートで `OWNER/REPOSITORY` を実際の所有者名とリポジトリ名に置き換えて実行します。全8言語のダウンロードリンクは `v0.30.4` の配布先を指します。ファイルの生成はMac内で完結します。公開時は `release/` 内の4ファイルを同名でリリースに添付し、`site/` の中身をサイトのルートに配置します。

```sh
python3 scripts/package-release.py ../github-0.30.4 --repository OWNER/REPOSITORY
```

For an existing build, generate just the site with the final repository name. This command keeps the ZIPs and their checksums intact.

作成済みのZIPをそのまま使い、サイトだけに配布先を設定するときは、次のコマンドを使います。

```sh
python3 scripts/package-release.py ../site-0.30.4 --site-only --repository OWNER/REPOSITORY
```

## Website · サイトの生成

Edit the shared layout in `website/page.html` and the text in `website/locales/*.json`. Keep language-specific Mac screenshots under `docs/assets/<code>/`. The renderer packages the OpenClip manifest and icon under `docs/downloads/` using the plugin’s own version. The language links work locally as well as on a web server. See [Screenshots](SCREENSHOTS.md) for the list of pages and the optional conversation still.

共通レイアウトは `website/page.html`、各言語の文言は `website/locales/*.json` にあります。各言語のMacアプリの画面画像は `docs/assets/<言語コード>/` に置きます。以下をソースのルートで実行して `docs/` のHTMLと、`docs/downloads/` にあるOpenClip用のZIPを更新します。ZIP名にはプラグインのバージョンを使います。画像と対話映像の扱いは[画面一覧](SCREENSHOTS.md)を参照してください。

```sh
python3 scripts/render_site.py
python3 scripts/render_site.py --check
```

## Website tests · サイトの確認

From the repository root, run the following after installing the npm dependencies. Playwright uses a local Chromium installation. Set `FATHERTONGUE_CHROME` to the path of another Chromium executable if preferred. The default target is `docs/`. To verify packaged files, set `FATHERTONGUE_SITE` to the absolute path of the generated `site/` directory.

npmの依存関係をインストールしたら、リポジトリのルートから実行します。インストール済みのChromiumを使う場合は、環境変数 `FATHERTONGUE_CHROME` に実行ファイルのパスを指定できます。テスト対象は通常 `docs/` です。書き出したサイトを確認するには `FATHERTONGUE_SITE` に `site/` ディレクトリの絶対パスを指定します。

```sh
cd fathertongue
npx playwright install chromium
npm run test:browser -- tests/site.spec.ts
```

## Packaged runtime test · 起動環境の確認

This check uses English speech recognition, a system voice and English-to-Japanese translation data installed in macOS. It runs helper programs and a recognition test with a temporary home and restricted search paths.

英語の音声認識、システム音声、英日翻訳の言語データを準備します。専用の一時フォルダで、外部の開発ツールへのアクセスを制限して音声認識と翻訳を確認します。

```sh
cd fathertongue-app
bash scripts/test-packaged-app.sh
```

## Mac interface languages / Mac版の表示言語

Run `python3 fathertongue-app/scripts/check-localizations.py` to check every language and placeholder. Both build paths generate `InfoPlist.strings` and `ServicesMenu.strings` from `Resources/SystemStrings.json`. The packaging check compares the app resources with the source catalogs.

`python3 fathertongue-app/scripts/check-localizations.py` で全言語の文言と変数を確認できます。SwiftPMとXcodeのどちらでも、ビルド時に `Resources/SystemStrings.json` からアクセス許可の説明とサービス名を生成します。配布用の検査では、アプリ内の言語ファイルも照合します。

## Notebook icons / ノートのアイコン

Run `node scripts/export-icons.mjs` from the source root on macOS with the Command Line Tools installed. The regular build uses the exported files. The Mac app and website use the embossed black book without a spine on a white tile from `artwork/Mac/src`. Its compact vector is used at 16 and 32 pixels. The script checks all ten ICNS entries after encoding. Transparent single-color icons for the menu bar, browser and OpenClip come from `artwork/Notebook.swift`.

Command Line ToolsをインストールしたMacで、ソースのルートから `node scripts/export-icons.mjs` を実行すると、アイコンを再生成できます。通常のビルドには書き出し済みの画像を使います。MacアプリとWebサイトで共用する、白い角丸背景と黒いエンボスの原画は `artwork/Mac/src` にあります。16・32pxには小サイズ専用の原画を使い、書き出したICNSの全10枠を検証します。メニューバー、ブラウザ拡張、OpenClip用の背景が透明な単色アイコンの原画は `artwork/Notebook.swift` にあります。

The extension uses pure black on light backgrounds and pure white on dark backgrounds. Its local `appearance.html` uses the `offscreen` permission to listen for color scheme changes via `matchMedia`. The toolbar retains the translation status symbol for each tab.

拡張のツールバーはライトでは黒、ダークでは白で描き、各タブの翻訳状態を示すマークも同じ色で表示します。拡張内の `appearance.html` で `offscreen` 権限と `matchMedia` を使い、配色の切り替えを検出します。
