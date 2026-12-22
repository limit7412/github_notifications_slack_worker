# デプロイ

デプロイは Workers Builds（Cloudflare の GitHub 連携）で行う。
`master` に push すると、Cloudflare 側でビルドとデプロイが実行される。
GitHub Actions からはデプロイせず、Cloudflare の API トークンを GitHub に置かない。

Worker は `github-notifications-slack-worker` の 1 つで、環境は分けない。

リポジトリで管理するのは `wrangler.jsonc` に書ける範囲で、
Worker の名前、cron、Secret の名前、ビルドの手順がこれにあたる。
リポジトリの接続と Secret の値は `wrangler.jsonc` に書けないので、次の手順で Cloudflare 側に設定する。

## 初回の設定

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
   | master 以外のブランチのビルド | 有効にする（Branch control の Enable Preview Builds） |
   | Preview command | `npx wrangler preview` |

Build command が空でよいのは、`wrangler deploy` が `wrangler.jsonc` の `build.command` を実行するためである。
Workers Builds のビルドイメージに Dart は入っていないので、`tool/build.sh` が `.dart-version` の SDK を取得する。

## master 以外のブランチのビルド

master 以外のブランチに push すると、Workers Builds が `npx wrangler preview` を実行し、ブランチごとの Preview を作る。
Preview は同じ Worker の下に作られる、本番から分離された実行環境である。

このビルドで確かめるのは、Cloudflare のビルド環境で `tool/build.sh` とアップロードが通ることである。
GitHub Actions の CI は `setup-dart` で Dart を入れるので、`tool/build.sh` が SDK を取得する処理を実行しない。
Preview のビルドが無ければ、この処理は master へのマージ後に初めて実行される。

Preview は通知を送らない。
cron が呼び出すのは本番のデプロイだけで、Preview の `scheduled` ハンドラは呼び出されないためである。
本番の Secret も Preview には引き継がれない。
この Worker には `fetch` ハンドラが無いので、Preview の URL を開いて確かめられるものも無い。

`wrangler preview` は `wrangler.jsonc` の `previews` ブロックを読む。
ブロックの中身は空だが、無いと Preview を作れないので消さない。

## Secret

値は Secret として登録し、`wrangler.jsonc` の `vars` には書かない。

| 名前 | 内容 | 必須 |
| --- | --- | --- |
| `GITHUB_TOKEN` | GitHub の classic の personal access token | ○ |
| `SLACK_BOT_TOKEN` | Slack アプリの Bot User OAuth Token（`xoxb-` で始まる） | ○ |
| `SLACK_CHANNEL_ID` | 通知を流すチャンネルの ID | ○ |
| `SLACK_ALERT_CHANNEL_ID` | アラートを流すチャンネルの ID | ○ |
| `INCLUDE_OWNERS` | 通知する owner（カンマ区切り） | |
| `EXCLUDE_OWNERS` | 通知しない owner（カンマ区切り） | |
| `EXCLUDE_LABELS` | 人が確認しなくてよい PR や Issue に付くラベル（カンマ区切り） | |

`GITHUB_TOKEN` に fine-grained のトークンは使えない。未読通知の API が classic のトークンにしか対応していないためである。
スコープには `notifications` が要る。private リポジトリの PR やコメントを読むには `repo` も要る。

`INCLUDE_OWNERS` / `EXCLUDE_OWNERS` と `EXCLUDE_LABELS` は、2 つの処理の両方に適用される。
`EXCLUDE_LABELS` の働きは処理によって違う。未読通知の転送ではメンションを外し、未レビュー PR の集計では PR を集計から外す。

必須の Secret は `wrangler.jsonc` の `secrets.required` に並べてある。
登録が欠けている Worker への `wrangler deploy` は失敗する。

ダッシュボードから登録するときは、チャンネル ID も種類を Secret にする。
テキストの変数として登録した値は、`wrangler.jsonc` の `vars` に無いので、次の `wrangler deploy` で消える。

## Slack アプリ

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
