# github_notifications_slack_worker
[![ci](https://github.com/limit7412/github_notifications_slack_worker/actions/workflows/ci.yml/badge.svg?branch=master)](https://github.com/limit7412/github_notifications_slack_worker/actions/workflows/ci.yml)

日本語 | [English](README.en.md)

  - githubのアカウントの通知をslackで流したい
  - dart
  - cloudflare workers

[github_notifications_slack](https://github.com/limit7412/github_notifications_slack) と
[no_review_notifications_slack](https://github.com/limit7412/no_review_notifications_slack) を
Cloudflare Workers に移すためのリポジトリ。方針は issue #1 にまとめている。

1 つの Worker が cron 式で 2 つの処理を使い分ける。
毎分の起動では未読通知を転送し（github_notifications_slack）、日本時間 17 時の起動では未レビュー PR を集計する（no_review_notifications_slack）。

## デプロイ

デプロイは Workers Builds（Cloudflare の GitHub 連携）で行う。
`master` に push すると、Cloudflare 側でビルドとデプロイが実行される。
GitHub Actions からはデプロイせず、Cloudflare の API トークンを GitHub に置かない。

Worker は `github-notifications-slack-worker` の 1 つで、環境は分けない。

初回の設定、Secret の一覧、Slack アプリの用意は [デプロイ](docs/deploy.md) にある。

## ドキュメント

- [デプロイ](docs/deploy.md): 初回の設定、master 以外のブランチのビルド、Secret、Slack アプリ
- [未読通知の転送](docs/notifications.md): 投稿の内容、メンション、owner による絞り込みと既読化、1 回の実行で処理する件数、Lambda 版との違い、失敗したとき
- [未レビュー PR の集計](docs/no-review.md): 集計の区分、メンション、Lambda 版との違い、失敗したとき
- [開発ガイド](docs/development.md): ディレクトリの構成、テストとビルドの手順

## 公開を前提にした扱い

このリポジトリは公開する前提で運用する。
業務の Organization 名、トークンや Slack のチャンネル ID、Cloudflare のアカウント ID などの秘密情報、実在の通知や PR の内容を、
コード、テストデータ、コミット、issue、PR に書かない。
例やテストデータには `acme` のような架空の名前を使う。
