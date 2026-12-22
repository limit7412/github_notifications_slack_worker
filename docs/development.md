# 開発ガイド

## 構成

Dart のコードを `dart compile js` で JS に変換し、Workers に載せる。
Workers が読み込むのは `js/index.mjs` で、そこから変換後の JS を呼び出す。

```
bin/main.dart     dart compile js の入口
lib/app.dart      実行環境に依存しない処理の入口（cron 式で処理を振り分ける）
lib/config.dart   Secret から読む設定
lib/notification/ 未読通知の転送と通知の文面
lib/no_review/    未レビュー PR の集計と通知の文面
lib/github/       GitHub の API の読み取り（未レビュー PR の検索）
lib/holiday/      休日（土日と祝日）の判定
lib/alert.dart    エラーをアラート用のチャンネルに知らせる処理
lib/http.dart     HTTP の送信を実行環境から切り離すための型
lib/slack/        Slack への投稿（chat.postMessage）
lib/platform/     JS とのつなぎ込みと fetch による送信（dart:js_interop を使うコード）
js/index.mjs      Workers の入口
test/             dart test で動かすテスト
tool/build.sh     Dart を JS に変換するスクリプト
tool/smoke.mjs    JS に変換した結果を Node.js で動かす確認
wrangler.jsonc    Workers のデプロイ設定
```

`dart:js_interop` を使うコードは Dart VM で動かないので、`lib/platform/` に閉じ込める。
それ以外のコードは `lib/platform/` を import せず、`dart test` で検証する。
`lib/platform/` は `tool/smoke.mjs` で確かめる。

## 開発の手順

Dart SDK のバージョンは `.dart-version` に合わせる。
wrangler とスモークテストには Node.js も使う。

```
dart pub get
npm ci
dart format .
dart analyze --fatal-infos
dart test
npx wrangler deploy --dry-run
node tool/smoke.mjs
```

`wrangler deploy --dry-run` は Dart を JS に変換し、Workers 向けにまとめるところまでを行う。
Cloudflare には接続しない。変換だけを行うなら `sh tool/build.sh` を使う。

CI は同じ内容を、整形の差分があれば失敗する形で実行する。

Workers のランタイム（workerd）で動かすには `wrangler dev` を使う。
cron での起動は `/__scheduled` へのリクエストで再現する。

```
npx wrangler dev --test-scheduled
curl "http://localhost:8787/__scheduled?cron=*+*+*+*+*"
```

Dart SDK を上げるときは、`.dart-version` と `tool/dart-sdk.sha256sum` を一緒に書き換える。
ハッシュは、配布元が SDK の zip と並べて置いている `.sha256sum` ファイルの値である。

GitHub Actions の `uses:` を追加・変更したら、`gh actions-lock` で
`.github/workflows/actions.lock` を更新する。
