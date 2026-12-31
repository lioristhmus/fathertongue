# fathertongue

[English](README.md) · **日本語** · [简体中文](README.zh.md) · [한국어](README.ko.md) · [Español](README.es.md) · [Français](README.fr.md) · [Deutsch](README.de.md) · [Português](README.pt.md)

[公式サイト](https://lioristhmus.github.io/fathertongue/ja.html) · [画面で見る](SCREENSHOTS.md) · [Chrome拡張](#browser) · [プライバシー](PRIVACY.ja.md) · [開発者向け](BUILDING.md)

**知りたいことを、母語で。**

気になる記事を選んで訳す。字幕のない動画を母語で聴く。思いついたことを声で書く。fathertongueは、この3つを自分のMacで使える無料のオープンソースアプリです。標準設定では、音声認識も翻訳もMacの中で行います。ローカルLLMを使えば、文字数や再生時間に応じた料金はかかりません。

**[0.30.4 Public Beta](https://github.com/lioristhmus/fathertongue/releases/tag/v0.30.4) · Appleシリコン搭載Mac · macOS 26以降 · 無料**

Macアプリの表示言語は「設定」→「一般」→「アプリの表示言語」で32言語から選べます。「システム設定に合わせる」では、Macの優先言語を上から順に確認します。macOSのアクセス許可の画面と右クリックの「サービス」には、macOSが選ぶ言語が使われます。

## Mac版を入れる

1. このリポジトリの **Releases → 0.30.4 → Assets** で [`fathertongue-0.30.4-mac-arm64.zip`](https://github.com/lioristhmus/fathertongue/releases/download/v0.30.4/fathertongue-0.30.4-mac-arm64.zip) をダウンロードします。
2. ZIPをダブルクリックして展開し、`fathertongue.app` を「アプリケーション」にドラッグします。
3. 「アプリケーション」でfathertongueをダブルクリックします。「初期設定」が開いたら、母国語を選びましょう。

### 初回に開発元の確認が出たら

Mac版は仮署名です。開発元の確認で起動が止まったら、入手先がこのリポジトリのReleasesで、ZIPが配布時のままか確認してください。照合には同じ場所にある [`SHA256SUMS.txt`](https://github.com/lioristhmus/fathertongue/releases/download/v0.30.4/SHA256SUMS.txt) を使えます。

1. アプリを開こうとしたあと、Appleメニューから「システム設定」→「プライバシーとセキュリティ」を開きます。
2. 「セキュリティ」にあるfathertongueの「開く」→「このまま開く」を選び、Macのログインパスワードで認証します。このボタンはアプリを開こうとしてから約1時間表示されます。[Appleの手順を見る](https://support.apple.com/ja-jp/guide/mac-help/mh40616/mac)

破損やマルウェアの警告が出た場合は、起動を中止し、[Appleの警告の説明](https://support.apple.com/ja-jp/102445)を確認してください。

## テキスト翻訳

[初期設定](docs/assets/ja/setup.png)で「母国語」を日本語、「翻訳元」を英語にします。「ダウンロード…」が表示されたら言語データを取得し、「テキスト翻訳を開く」を押します。右の訳文欄で「例文を表示」を押すか、左の原文欄に次の一文を貼り付けると、日本語訳が出ます。

> I recorded the sounds of the city just before sunrise.

<p align="center"><a href="docs/assets/ja/text.png"><img src="docs/assets/ja/text.png" alt="街の音をテーマにした英語の原文と日本語訳の表示例" width="860"></a></p>

ほかのアプリで文章を選び、右クリックの「サービス」→「fathertongueで翻訳」から送ることもできます。アプリ内では⌘Tでテキスト翻訳を開きます。「モデルを比較」では、2つの訳と処理時間を見比べられます。

[OpenClip](https://github.com/ganeshmshetty/openclip/releases/latest)を使っている方は、[専用プラグイン](https://github.com/lioristhmus/fathertongue/releases/download/v0.30.4/fathertongue-openclip-1.0.6.zip)を展開し、`fathertongue.openclipext` をダブルクリックして「インストール」を選びます。文章を選択し、ポップアップの本のアイコンを押すと、fathertongueで訳文を読めます。

### PLaMoとChatGPTで同じ文章を訳す

1. fathertongueの「設定」→「外部サービス」で **「ChatGPTで続ける」** を押します。ブラウザでプランの利用を許可し、Macで接続を確認します。
2. 「テキスト翻訳」で英語の原文を入力し、翻訳先を日本語にして「モデルを比較」をオンにします。上段にPLaMo、下段にChatGPTのモデルを選びます。PLaMoは「モデルカタログ」から追加できます。
3. 上下の訳文と所要時間を見比べます。原文を変更したら、下段の「ChatGPTで翻訳」を押してその文章を送ります。通常使う翻訳モデルはMac内のままです。

接続したブラウザ拡張でも同じアカウントを使えます。拡張の設定で「クラウド翻訳」の送信先を確認し、チェックを入れて設定を保存します。翻訳したいページでモデルを選んで翻訳を開始します。自動翻訳はローカルモデルで動きます。

## 音声翻訳

字幕のない動画やポッドキャストも、再生中のアプリから音声を取り込んで翻訳できます。

1. サイドバーの「音声翻訳」で、音を再生するアプリと翻訳元・翻訳先の言語を選びます。ブラウザのほかのタブで音が出ていたら止めておきます。
2. 「音声翻訳を開始」を押し、案内に沿ってMacのオーディオ録音を許可します。動画を再生すると、話し声をMacが文字にして、訳文を読み上げます。
3. 「対訳」「原文」「訳文」を切り替えて読めます。話し手の声を少し残したいときは、下の「原音」を下げて「訳音声」とのバランスを調整します。

<p align="center"><a href="docs/assets/ja/audio.png"><img src="docs/assets/ja/audio.png" alt="再生中のアプリの音声を英語から日本語に翻訳し、原文と訳文を表示" width="860"></a></p>

## 音声入力

1. メニューバーのfathertongueから「初期設定…」を開きます。「音声入力を有効にする」が表示されたらオンにします。
2. 「アクセス権を設定…」から、声を聞き取るための**マイク**と、ほかのアプリへ文字を入れるための**アクセシビリティ**を許可します。システム設定が開いたら、fathertongueをオンにします。
3. サイドバーで「音声入力」を選び、「音声入力を試す」を押して話します。「入力を確定」を押すと、お試し欄に文字が入ります。
4. ほかのアプリでは、入力欄にカーソルを置き、**右⌘を押しながら話し、離す**と文字が入ります。短く1回押して話し始め、もう一度押して確定する方法もあります。取り消すときはEscを押します。

<p align="center"><a href="docs/assets/ja/dictation.png"><img src="docs/assets/ja/dictation.png" alt="音声入力のお試し欄とショートカット、入力言語、文章整形の設定" width="860"></a></p>

別の言語で書きたいときは、[音声入力中の小さなウインドウ](docs/assets/ja/hud.png)で「翻訳して入力」をオンにして言語を選びます。よく使う人名は辞書に、定型文は[スニペット](docs/assets/ja/snippets.png)に登録できます。どちらもファイルで読み込み・書き出しができます。

<a id="browser"></a>

## Chromeでページを訳す

1. Macアプリを起動しておきます。Releasesの同じ版から [`fathertongue-extension-0.30.4.zip`](https://github.com/lioristhmus/fathertongue/releases/download/v0.30.4/fathertongue-extension-0.30.4.zip) をダウンロードして展開し、`extension` フォルダを「書類」などに置きます。
2. Chrome 120以降で `chrome://extensions` を開き、「デベロッパー モード」をオンにします。「パッケージ化されていない拡張機能を読み込む」を押し、`manifest.json` が入った `extension` フォルダを選びます。
3. 拡張をツールバーに固定し、「設定」→「Macに接続」を押します。ブラウザとMacの確認コードが一致したら、Macで「許可」を押します。連携に必要なサーバーはMacアプリが起動します。
4. 読みたいページを再読み込みし、[拡張](docs/assets/ja/extension.png)で「このページを翻訳」を押します。原文と訳文を並べるか、訳文に置き換えるかを選べます。

## 字幕を吹き替えて、あとで見返す

- **字幕を吹き替える**　YouTubeやXで動画を再生し、字幕をオンにします。拡張の「吹き替えを開始」を押すと、表示中の字幕をMacが訳して読み上げます。手元の動画には「動画と字幕ファイルを開く…」から動画とSRTまたはWebVTTの組を指定します。
- **対訳を残す**　吹き替えの前に「今回の視聴履歴と対訳をこのMacに保存する」を選びます。[視聴履歴](docs/assets/ja/notes.png)で発言に星を付けておくと、その時刻に戻れます。次回も保存を選ぶと、同じ動画・区間・原文・言語・翻訳設定に対応する訳を再利用します。

[字幕と翻訳ノートの使い方](VIDEO_POLICY.ja.md) · [拡張の設定と更新](fathertongue/extension/INSTALL.txt)

## 言語とデータの設定

最初はMacやブラウザの表示言語に合わせます。画面の表示言語はMac版で32言語、拡張で6言語から選択できます。母国語には、翻訳先にしたい言語を設定します。

まずはmacOS標準の音声認識と翻訳をお試しください。追加モデルは「モデルカタログ」から取得できます。PLaMo、TranslateGemma、Supertonic 3を使うときは、カタログで「利用条件」を開きます。**Built with PLaMo.** [各モデルの利用条件](MODEL_LICENSES.md)

音声入力の履歴と画面参照は初期設定でオフです。動画の対訳は視聴ごとに保存を選べます。利用統計はMac内で集計し、いつでも停止・消去できます。拡張でクラウド翻訳への送信を許可すると、対象の文章を選択先のサービスに送ります。[保存・削除の設定](PRIVACY.ja.md) · [接続と安全な利用](SECURITY.md)

## 更新する

アプリを終了し、新しいMac版を「アプリケーション」に入れて置き換えます。起動後に「初期設定…」でマイクとアクセシビリティの表示を確認し、「アクセス権を設定…」が出たら再度許可します。拡張は同じ場所でフォルダを入れ替え、`chrome://extensions` で再読み込みします。

## 開発とライセンス

[ソースからビルドする](BUILDING.md) · [MITライセンス](LICENSE) · [同梱ソフトウェアのライセンス](THIRD_PARTY_NOTICES.md)
