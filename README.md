# github_notifications_slack_worker
[![ci](https://github.com/limit7412/github_notifications_slack_worker/actions/workflows/ci.yml/badge.svg?branch=master)](https://github.com/limit7412/github_notifications_slack_worker/actions/workflows/ci.yml)

  - githubのアカウントの通知をslackで流したい
  - dart
  - cloudflare workers

[github_notifications_slack](https://github.com/limit7412/github_notifications_slack) と
[no_review_notifications_slack](https://github.com/limit7412/no_review_notifications_slack) を
Cloudflare Workers に移すためのリポジトリ。方針は issue #1 にまとめている。

通知の処理とデプロイの設定はまだ無い。
いまあるのは、Cron Triggers から Dart の処理を呼び出す入口と、開発用の設定である。

## 構成

Dart のコードを `dart compile js` で JS に変換し、Workers に載せる。
Workers が読み込むのは `js/index.mjs` で、そこから変換後の JS を呼び出す。

```
bin/main.dart     dart compile js の入口
lib/app.dart      実行環境に依存しない処理の入口
lib/platform/     JS とのつなぎ込み（dart:js_interop を使うコード）
js/index.mjs      Workers の入口
test/             dart test で動かすテスト
tool/smoke.mjs    JS に変換した結果を Node.js で動かす確認
```

`dart:js_interop` を使うコードは Dart VM で動かないので、`lib/platform/` に閉じ込める。
それ以外のコードは `lib/platform/` を import せず、`dart test` で検証する。
`lib/platform/` は `tool/smoke.mjs` で確かめる。

## 開発

Dart SDK のバージョンは `.github/workflows/ci.yml` の固定値に合わせる。
スモークテストには Node.js も使う。

```
dart pub get
dart format .
dart analyze --fatal-infos
dart test
dart compile js -O2 --csp -o build/main.dart.js bin/main.dart
node tool/smoke.mjs
```

CI は同じ内容を、整形の差分があれば失敗する形で実行する。

GitHub Actions の `uses:` を追加・変更したら、`gh actions-lock` で
`.github/workflows/actions.lock` を更新する。

## 公開を前提にした扱い

このリポジトリは公開する前提で運用する。
業務の Organization 名、トークンや Webhook URL などの秘密情報、実在の通知や PR の内容を、
コード、テストデータ、コミット、issue、PR に書かない。
例やテストデータには `acme` のような架空の名前を使う。
