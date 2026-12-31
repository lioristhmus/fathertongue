# Security and reporting · 安全な利用と報告

[English setup](README.md) · [日本語の手順](README.ja.md) · [Privacy](PRIVACY.md) · [プライバシー](PRIVACY.ja.md)

## Check the download

Use this repository’s **Releases** page. Choose the Mac ZIP and, if needed, the extension ZIP from the same version. Check that the SHA-256 value of each original ZIP matches the line with its filename in `SHA256SUMS.txt`. A matching checksum verifies that the bytes match the listed archive. Confirm the repository and release separately.

The Mac app uses an ad hoc signature. For a developer verification prompt, follow [Apple’s steps for opening this app](https://support.apple.com/en-us/guide/mac-help/mh40616/mac) after checking the source and integrity. For a damaged app or malware warning, stop and [check the alert](https://support.apple.com/en-us/102445).

## Connect your browser

- Start the connection from your extension. Approve the request on your Mac when the two codes match. Reject other requests and start a new connection.
- Keep the app’s server on the Mac’s loopback address. Unpairing removes the browser profile’s connection settings and sharing consent. If you suspect a leak, quit the Mac app and revoke the affected credentials with the provider.
- For sensitive work, keep screen context, history and cloud translation off. Review [privacy controls](PRIVACY.md) before sharing an export.

## Report a security issue

Use a private channel designated by the maintainer. Include the app version, OS, impact and minimal steps with invented data. Remove credentials, pairing codes, recordings, personal URLs and private screen content from the example.

## ダウンロードしたファイルを確認する

このリポジトリの「Releases」でMac版と必要な拡張を同じ版から入手します。元のZIPのSHA-256と、同じリリースの `SHA256SUMS.txt` にある該当ファイルの値を照合します。値が一致すると、一覧に載っているファイルと同じ内容だと確認できます。配布元のリポジトリ名と版もあわせて確認してください。

Mac版は仮署名です。開発元の確認が出たら、配布元とファイルを確かめ、[Appleの手順](https://support.apple.com/ja-jp/guide/mac-help/mh40616/mac)でfathertongueを開きます。破損やマルウェアの警告が出た場合は起動を中止し、[警告の内容](https://support.apple.com/ja-jp/102445)を確認します。

## ブラウザから接続する

- 拡張から接続を始め、両方の確認コードが一致したときにMacで許可します。心当たりのない要求や異なるコードは拒否し、接続をやり直します。
- 連携サーバーの接続先はこのMac内に限定します。接続を解除すると、そのブラウザプロファイルの接続情報と本文送信の同意が消えます。認証情報の流出が疑われたら、Macアプリを終了し、該当するサービスの認証情報を失効させます。
- 機密情報を扱うときは、画面参照・履歴・クラウド翻訳をオフにします。書き出した内容を共有する前に、[プライバシー設定](PRIVACY.ja.md)を確認します。

## 安全上の問題を報告する

メンテナーが指定する非公開の連絡先を使います。アプリの版、OS、影響、架空のデータで再現する最小限の手順をお知らせください。認証情報、確認コード、録音、個人用のURL、私的な画面の内容は取り除いてください。
