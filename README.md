# github_notifications_slack_worker
[![ci](https://github.com/limit7412/github_notifications_slack_worker/actions/workflows/ci.yml/badge.svg?branch=master)](https://github.com/limit7412/github_notifications_slack_worker/actions/workflows/ci.yml)

  - githubのアカウントの通知をslackで流したい
  - dart
  - cloudflare workers

[github_notifications_slack](https://github.com/limit7412/github_notifications_slack) と
[no_review_notifications_slack](https://github.com/limit7412/no_review_notifications_slack) を
Cloudflare Workers に移すためのリポジトリ。方針は issue #1 にまとめている。

1 つの Worker が cron 式で 2 つの処理を使い分ける。
毎分の起動では未読通知を転送し（github_notifications_slack）、日本時間 17 時の起動では未レビュー PR を集計する（no_review_notifications_slack）。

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
   | master 以外のブランチのビルド | 有効にする（Branch control の Enable Preview Builds） |
   | Preview command | `npx wrangler preview` |

Build command が空でよいのは、`wrangler deploy` が `wrangler.jsonc` の `build.command` を実行するためである。
Workers Builds のビルドイメージに Dart は入っていないので、`tool/build.sh` が `.dart-version` の SDK を取得する。

### master 以外のブランチのビルド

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

### Secret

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

## 未読通知の転送

毎分（cron は `* * * * *`）、`GITHUB_TOKEN` の持ち主の未読通知を読み、`SLACK_CHANNEL_ID` に投稿する。
投稿した通知は既読にするので、同じ通知が 2 度流れることは基本的に無い。

通知 1 件が Slack の attachment 1 つになり、次の内容を載せる。

| 項目 | 内容 |
| --- | --- |
| 見出し | `[PullRequest] レビューを依頼されました` のように、対象の種類と通知された理由（reason） |
| 表題 | `owner/repo#番号 タイトル`。最新のコメントか、対象のページへのリンクになる |
| 本文 | 最新のコメント。コメントが無ければ PR や Issue の本文。500 文字で切り詰める |
| 投稿者 | 本文を書いたユーザー |

レビュー依頼とアサインの通知は、コメントの付いたスレッドでは「動きがありました」という文言に変わる。
reason はスレッドを購読している理由であり、1 度レビューを依頼された PR はその後のコメントや push でも同じ reason で届くためである。

### メンション

reason が `assign`、`author`、`comment`、`invitation`、`mention`、`team_mention`、`review_requested` の通知を、自分宛てとして扱う。
自分宛ての通知には、見出しにチャンネル全体へのメンション（`<!channel>`）を付ける。
ただし、次の通知には付けない。

- `EXCLUDE_LABELS` のラベルが付いた PR や Issue の通知。自分宛てとしても扱わない。
- CI などの自動チェックが失敗しているか、完了していない PR の通知。チェックの状態を取得できなかった場合は付ける。

自分宛ての通知とそれ以外は、別の投稿に分ける。
メンションの付いた投稿に、自分宛てでない通知を混ぜないためである。
投稿の順は通知の更新時刻の古い順で、分けるときも順は入れ替えない。

### owner による絞り込みと既読化

`INCLUDE_OWNERS` / `EXCLUDE_OWNERS` が通さない owner の通知は、投稿せず、既読にもしない。
同じ GitHub アカウントの通知を、ほかの owner を受け持つ通知ツール（Lambda 版など）と分け合うためである。

既読化はリポジトリごとの API（`PUT /repos/{owner}/{repo}/notifications`）で、時刻を境にして行う。
すべての通知を既読にする `PUT /notifications` を使うと、対象外の owner の通知も既読になるので使わない。
時刻を境にするのは、通知を読んだあとに更新されたスレッドを未読で残し、次の実行で投稿するためである。

1 回で処理しきれなかったときは、未投稿の先頭の通知の更新時刻が境になる。
投稿した通知のうち、境と同じ秒に更新されたものはこの方法で既読にならないので、スレッドを指定する API（`PATCH /notifications/threads/{id}`）で既読にする。
この API は時刻を指定できない。通知を読んでから既読にするまでの数秒の間にそのスレッドが更新されると、その更新は投稿されない。

分け合うには、相手のツールもこの Worker が受け持つ owner の通知を既読にしないことが条件になる。
相手がすべての通知を既読にするツールだと、先に動いたほうだけが通知を投稿する。

### 1 回の実行で処理する件数

Workers の無料プランでは、1 回の実行で外部に送れるリクエストは 50 件までである。
通知 1 件には、本文の取得に 1 件、自分宛ての PR ならラベルとチェックの取得に最大 4 件、投稿と既読化に最大 2 件を使う。
そのため、1 回の実行ではリクエストが上限に収まる件数だけを古い順に処理し、残りは未読のまま次の実行に回す。
1 回に処理できるのは、本文の無い通知だけなら 22 件、自分宛ての PR の通知だけなら 6 件前後である。

Slack がレート制限を返したときの再送にもリクエストを使う。
再送が重なって、投稿した通知の既読化とアラートに要る分が残らなくなったら、投稿をやめて実行を失敗にする。

未読通知は 1 回の実行で 500 件（10 ページ）まで読む。
対象外の owner の通知も数えるので、ほかのツールが既読にしないまま 500 件を超えると、この Worker は通知を投稿できなくなる。
その場合は毎分アラートが出るので、GitHub 上で通知を既読にして減らす。

未読通知が 50 件以上あるときは、全ページを 2 回読む。
ページを読む間にスレッドが更新されると、後ろの通知が前のページに詰まり、読まれないまま既読になるおそれがあるためである。
2 回目に 1 回目に無かった通知が見つかった実行は、何もせずに終える。

### Lambda 版との違い

- owner による絞り込みがある。Lambda 版はすべての通知を投稿し、すべて既読にする。
- 既読化がリポジトリごとになる。境と同じ秒の通知はスレッド単位で既読にするので、Lambda 版で起きる同じ秒の通知の重複が起きない。
- 1 回の実行で処理する件数に上限がある。Lambda 版は未読通知をすべて 1 回で処理する。
- 未読通知が多すぎるとき、Lambda 版は 2,000 件を超えると何もせずに終えるが、Workers 版は 500 件を超えるとアラートを出す。
- 投稿は Incoming Webhook ではなく `chat.postMessage` で行う。Discord への投稿（`NOTIFY_MODE`）は無い。
- Worker のログに、通知やコメントの内容を出さない。出すのは件数とステータスコードである。

### 失敗したとき

未読通知の取得で GitHub が 5xx か 401 を返した実行は、何もせずに終える。
どちらも一時的に返ることがあり、次の実行で読み直せるためである。
トークンが失効した場合も 401 になるので、通知が止まったまま気づけないことがある。そのときは Worker のログに `notifications: list returned HTTP 401, skip` が毎分残る。

それ以外の失敗は、内容を `SLACK_ALERT_CHANNEL_ID` に投稿し、実行を失敗として終える。
失敗した実行で投稿できなかった通知は未読のまま残り、次の実行で投稿される。
本文やチェックの取得だけに失敗した通知は、本文を「（本文を取得できませんでした）」にして投稿を続ける。

## 未レビュー PR の集計

毎日、日本時間の 17 時（cron は `0 8 * * *`）に、本人に関わる open な PR を集計して `SLACK_CHANNEL_ID` に投稿する。
本人とは `GITHUB_TOKEN` の持ち主のことで、login は `GET /user` で調べる。
Lambda 版にあった `GITHUB_USERNAME` は要らない。

PR は次の 3 つの区分に分けて投稿する。

| 区分 | 内容 | 検索の条件 |
| --- | --- | --- |
| reviewer | 本人が個人としてレビュアーに指名されている PR | `user-review-requested:<login>` |
| reviewer(team) | 本人の所属するチームだけがレビュアーに指名されている PR | `review-requested:<login>` から reviewer を除いたもの |
| assign | 本人が assignee になっている PR | `assignee:<login>` |

draft の PR は、まだレビューを依頼する段階にないので集計しない。
`EXCLUDE_LABELS` のラベルが 1 つでも付いた PR と、`INCLUDE_OWNERS` / `EXCLUDE_OWNERS` が通さない owner の PR も集計しない。
ラベル名と owner は大文字小文字を区別しない。

### メンション

投稿は PR の件数にかかわらず毎日行う。
チャンネル全体へのメンション（`<!channel>`）を付けるのは、次の 2 つがどちらも成り立つ日に限る。

- reviewer か reviewer(team) に、本人以外が作成した PR がある。
- 休日でない。

休日とは土日と国民の祝日（振替休日と国民の休日を含む）のことで、日本時間で判定する。
祝日は [Holidays JP API](https://holidays-jp.github.io/) から取得する。
取得できなかった日は平日として扱って通知を続け、Worker のログに `[warn] holiday check failed` を残す。

PR が 1 件も無い日は「現在アサインされているレビューはありません！」とだけ投稿し、区分は付けない。

### Lambda 版との違い

Lambda 版はリポジトリを列挙して PR の一覧を 1 つずつ読んでいた。
Workers 版は Search API で区分ごとに検索する。
Workers は 1 回の実行で外部に送れるリクエストの数に上限があり、リポジトリの数だけ API を呼ぶ方式では、リポジトリが多い Organization で上限を超えるためである。
1 回の実行で送るリクエストは、祝日の取得、`GET /user`、検索 3 回、Slack への投稿の 6 件ほどになる。

検索に変えたことで、結果が次のように変わる。

- 個人とチームの両方で指名された PR は、reviewer にだけ出る。Lambda 版は両方の区分に出していた。
- 対象になるのは、トークンで読めるすべてのリポジトリである。Lambda 版は、本人が所有するリポジトリと、所属するチームが権限を持つリポジトリに限っていた。
- 検索のインデックスへの反映には遅れがあり、直前に付いた指名は結果に出ないことがある。
- 1 つの区分で読むのは 1,000 件までである。超えた場合は Worker のログに警告を残す。

Slack だけを対象にしているので、Discord への投稿（`NOTIFY_MODE`）は無い。

### 失敗したとき

GitHub や Slack の呼び出しに失敗したら、内容を `SLACK_ALERT_CHANNEL_ID` に投稿し、実行を失敗として終える。
必須の Secret が欠けている場合は、アラートの投稿先も分からないので、Worker のログにだけ残る。

## 公開を前提にした扱い

このリポジトリは公開する前提で運用する。
業務の Organization 名、トークンや Slack のチャンネル ID、Cloudflare のアカウント ID などの秘密情報、実在の通知や PR の内容を、
コード、テストデータ、コミット、issue、PR に書かない。
例やテストデータには `acme` のような架空の名前を使う。
