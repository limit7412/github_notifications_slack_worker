# github_notifications_slack_worker
[![ci](https://github.com/limit7412/github_notifications_slack_worker/actions/workflows/ci.yml/badge.svg?branch=master)](https://github.com/limit7412/github_notifications_slack_worker/actions/workflows/ci.yml)

  - githubのアカウントの通知をslackで流したい
  - dart
  - cloudflare workers

[github_notifications_slack](https://github.com/limit7412/github_notifications_slack) と
[no_review_notifications_slack](https://github.com/limit7412/no_review_notifications_slack) を
Cloudflare Workers に移すためのリポジトリ。方針は issue #1 にまとめている。

通知の処理はまだ無い。
いまあるのは、Cron Triggers と手動実行から Dart の処理を呼び出す入口と、Slack に投稿する処理、デプロイの設定、開発用の設定である。
Slack に投稿する処理は、まだ入口から呼び出していない。

## 構成

Dart のコードを `dart compile js` で JS に変換し、Workers に載せる。
Workers が読み込むのは `js/index.mjs` で、そこから変換後の JS を呼び出す。

```
bin/main.dart     dart compile js の入口
lib/app.dart      実行環境に依存しない処理の入口
lib/manual.dart   HTTP リクエストによる手動実行（リクエストの検査）
lib/http.dart     HTTP の送信を実行環境から切り離すための型
lib/slack/        Slack への投稿（chat.postMessage）
lib/platform/     JS とのつなぎ込み（dart:js_interop を使うコード）
js/index.mjs      Workers の入口
test/             dart test で動かすテスト
tool/build.sh     Dart を JS に変換するスクリプト
tool/smoke.mjs    JS に変換した結果を Node.js で動かす確認
wrangler.jsonc    Workers のデプロイ設定
```

`dart:js_interop` を使うコードは Dart VM で動かないので、`lib/platform/` に閉じ込める。
それ以外のコードは `lib/platform/` を import せず、`dart test` で検証する。
`lib/platform/` は `tool/smoke.mjs` で確かめる。

## 開発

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

## デプロイ

デプロイは Workers Builds（Cloudflare の GitHub 連携）で行う。
`master` に push すると、Cloudflare 側でビルドとデプロイが実行される。
GitHub Actions からはデプロイせず、Cloudflare の API トークンを GitHub に置かない。

Worker は `github-notifications-slack-worker` の 1 つで、環境は分けない。

リポジトリで管理するのは `wrangler.jsonc` に書ける範囲で、
Worker の名前、cron、Secret の名前、ビルドの手順がこれにあたる。
リポジトリの接続と Secret の値は `wrangler.jsonc` に書けないので、次の手順で Cloudflare 側に設定する。

### 初回の設定

1. Secret を登録する。Worker がまだ無ければ、このときに作られる。

   ```
   npx wrangler secret put GITHUB_TOKEN
   npx wrangler secret put SLACK_BOT_TOKEN
   npx wrangler secret put SLACK_CHANNEL_ID
   npx wrangler secret put SLACK_ALERT_CHANNEL_ID
   ```

2. Cloudflare のダッシュボードで Worker を開き、Settings の Builds からこのリポジトリを接続する。
3. 接続の設定を次のとおりにする。

   | 項目 | 値 |
   | --- | --- |
   | Git branch | `master` |
   | Build command | 空のまま |
   | Deploy command | `npx wrangler deploy` |
   | master 以外のブランチのビルド | 無効にする |

Build command が空でよいのは、`wrangler deploy` が `wrangler.jsonc` の `build.command` を実行するためである。
Workers Builds のビルドイメージに Dart は入っていないので、`tool/build.sh` が `.dart-version` の SDK を取得する。

master 以外のブランチのビルドを無効にするのは、プレビュー用のデプロイに使い道が無いためである。
この Worker は cron でしか動かず、HTTP で開いて確かめるものが無い。

### Secret

値は Secret として登録し、`wrangler.jsonc` の `vars` には書かない。

| 名前 | 内容 | 必須 |
| --- | --- | --- |
| `GITHUB_TOKEN` | 通知を読む GitHub のトークン | ○ |
| `SLACK_BOT_TOKEN` | Slack アプリの Bot User OAuth Token（`xoxb-` で始まる） | ○ |
| `SLACK_CHANNEL_ID` | 通知を流すチャンネルの ID | ○ |
| `SLACK_ALERT_CHANNEL_ID` | アラートを流すチャンネルの ID | ○ |
| `INCLUDE_OWNERS` | 通知する owner（カンマ区切り） | |
| `EXCLUDE_OWNERS` | 通知しない owner（カンマ区切り） | |
| `MANUAL_RUN_TOKEN` | 手動実行のリクエストを検査するトークン | |

必須の Secret は `wrangler.jsonc` の `secrets.required` に並べてある。
登録が欠けている Worker への `wrangler deploy` は失敗する。

ダッシュボードから登録するときは、チャンネル ID も種類を Secret にする。
テキストの変数として登録した値は、`wrangler.jsonc` の `vars` に無いので、次の `wrangler deploy` で消える。

### Slack アプリ

Slack への投稿には Incoming Webhook ではなく、Web API の `chat.postMessage` を使う。
トークン 1 つで通知用とアラート用の両方のチャンネルに投稿でき、権限をスコープで絞れるためである。

1. Slack アプリの OAuth & Permissions で、Bot Token Scopes に `chat:write` を付ける。
2. アプリをワークスペースにインストールし、Bot User OAuth Token を `SLACK_BOT_TOKEN` に登録する。
3. 通知用とアラート用のチャンネルに Bot を招待する（`/invite @アプリ名`）。
4. それぞれのチャンネル ID を `SLACK_CHANNEL_ID` と `SLACK_ALERT_CHANNEL_ID` に登録する。
   ID はチャンネル詳細の最下部に表示される。

Bot を招待していないチャンネルへの投稿は `not_in_channel` や `channel_not_found` で失敗する。
パブリックチャンネルに限り、`chat:write.public` を付ければ招待を省ける。プライベートチャンネルには招待が要る。

`chat.postMessage` は、トークンや投稿先が誤っていても HTTP 200 を返し、本文の `ok` を false にする。
そのため成否はステータスコードではなく `ok` で判定している。

## 手動実行

cron を待たずに処理を動かすには、Worker の URL に POST する。
実行されるのは `scheduled` と同じ処理で、`cron` に指定した cron 式で起動されたものとして動く。

```
curl -X POST \
  -H "Authorization: Bearer $MANUAL_RUN_TOKEN" \
  "https://github-notifications-slack-worker.<サブドメイン>.workers.dev/run?cron=*+*+*+*+*"
```

`cron` には `wrangler.jsonc` の `triggers.crons` にある式を、空白を `+` に置き換えて渡す。
未レビュー PR の集計なら `cron=0+8+*+*+*` である。
`<サブドメイン>` はアカウントごとに決まっていて、ダッシュボードの Worker の画面に URL が表示される。

手動実行を使うには、先にトークンを Secret に登録する。
トークンは推測できない値にする。たとえば `openssl rand -hex 32` で作る。

```
npx wrangler secret put MANUAL_RUN_TOKEN
```

`MANUAL_RUN_TOKEN` を登録していない Worker では、どのリクエストも 404 になり、手動実行はできない。
登録してある場合の応答は次のとおりである。

| 応答 | 条件 |
| --- | --- |
| 200 | 処理が完了した |
| 400 | `cron` が無い |
| 401 | `Authorization: Bearer <トークン>` が無いか、トークンが一致しない |
| 404 | パスが `/run` でない |
| 405 | メソッドが POST でない |
| 500 | 処理が失敗した。内容は Worker のログに出る |

POST に限っているのは、実行が通知の既読化などの副作用を伴うためである。
GET で受け付けると、URL を開いただけのブラウザやクローラの先読みでも処理が動く。

`wrangler dev` では、`MANUAL_RUN_TOKEN` を `.dev.vars` に書いても Worker に渡らない。
`wrangler.jsonc` の `secrets.required` に無い名前は、手元では渡されないためである。
手元で cron の処理を動かすときは、「開発」に書いた `/__scheduled` を使う。

## 公開を前提にした扱い

このリポジトリは公開する前提で運用する。
業務の Organization 名、トークンや Slack のチャンネル ID、Cloudflare のアカウント ID などの秘密情報、実在の通知や PR の内容を、
コード、テストデータ、コミット、issue、PR に書かない。
例やテストデータには `acme` のような架空の名前を使う。
