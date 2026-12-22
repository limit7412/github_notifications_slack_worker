# 未レビュー PR の集計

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

## メンション

投稿は PR の件数にかかわらず毎日行う。
チャンネル全体へのメンション（`<!channel>`）を付けるのは、次の 2 つがどちらも成り立つ日に限る。

- reviewer か reviewer(team) に、本人以外が作成した PR がある。
- 休日でない。

休日とは土日と国民の祝日（振替休日と国民の休日を含む）のことで、日本時間で判定する。
祝日は [Holidays JP API](https://holidays-jp.github.io/) から取得する。
取得できなかった日は平日として扱って通知を続け、Worker のログに `[warn] holiday check failed` を残す。

PR が 1 件も無い日は「現在アサインされているレビューはありません！」とだけ投稿し、区分は付けない。

## Lambda 版との違い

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

## 失敗したとき

GitHub や Slack の呼び出しに失敗したら、内容を `SLACK_ALERT_CHANNEL_ID` に投稿し、実行を失敗として終える。
必須の Secret が欠けている場合は、アラートの投稿先も分からないので、Worker のログにだけ残る。
