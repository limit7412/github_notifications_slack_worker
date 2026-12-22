# github_notifications_slack_worker
[![ci](https://github.com/limit7412/github_notifications_slack_worker/actions/workflows/ci.yml/badge.svg?branch=master)](https://github.com/limit7412/github_notifications_slack_worker/actions/workflows/ci.yml)

[日本語](README.md) | English

  - Forwards the notifications of a GitHub account to Slack
  - dart
  - cloudflare workers

This repository moves [github_notifications_slack](https://github.com/limit7412/github_notifications_slack) and
[no_review_notifications_slack](https://github.com/limit7412/no_review_notifications_slack) to
Cloudflare Workers. The plan is written in issue #1.

A single Worker switches between two processes by cron expression.
The run that starts every minute forwards unread notifications (github_notifications_slack), and the run at 17:00 JST collects pull requests waiting for review (no_review_notifications_slack).

The detailed documents under `docs/` are written in Japanese.

## Deployment

Deployment is done by Workers Builds (Cloudflare's GitHub integration).
A push to `master` runs the build and the deployment on the Cloudflare side.
Nothing is deployed from GitHub Actions, and no Cloudflare API token is stored on GitHub.

There is one Worker, `github-notifications-slack-worker`, and it has no separate environments.

The first-time setup, the list of Secrets and how to prepare the Slack app are described in [Deployment](docs/deploy.md).

## Documents

- [Deployment](docs/deploy.md): first-time setup, builds for branches other than master, Secrets, and the Slack app
- [Forwarding unread notifications](docs/notifications.md): what a post contains, mentions, filtering by owner and marking as read, how many notifications one run handles, differences from the Lambda version, and what happens on failure
- [Summary of pull requests waiting for review](docs/no-review.md): how pull requests are grouped, mentions, differences from the Lambda version, and what happens on failure
- [Development guide](docs/development.md): directory layout, and the steps for testing and building

## This repository is meant to be public

This repository is operated on the assumption that it is public.
Do not write confidential information such as the name of a work Organization, tokens, Slack channel IDs or Cloudflare account IDs, or the content of real notifications and pull requests,
in code, test data, commits, issues or pull requests.
Use fictional names such as `acme` in examples and test data.
