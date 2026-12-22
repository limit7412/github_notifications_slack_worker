// JS に変換した Worker を Node.js で読み込み、scheduled ハンドラが Dart の
// 処理を通って外部への送信まで届くことを確かめる。外部への fetch は偽物に
// 差し替える。workerd での動作は確かめない。
//
//   dart compile js -O2 --csp -o build/main.dart.js bin/main.dart
//   node tool/smoke.mjs
import assert from "node:assert/strict";

// dart2js の出力は、非同期処理の予約に使う関数を self から探す。
// Node.js には self が無く、そのままでは Future が完了しない。
globalThis.self = globalThis;

const lines = [];
const originalLog = console.log;
console.log = (...args) => lines.push(args.join(" "));

const requests = [];
const originalFetch = globalThis.fetch;
globalThis.fetch = async (url, init) => {
  requests.push({ url, method: init.method, headers: init.headers, body: init.body });
  if (url === "https://holidays-jp.github.io/api/v1/date.json") {
    return Response.json({ "2026-11-03": "文化の日" });
  }
  if (url === "https://api.github.com/user") {
    return Response.json({ login: "me" });
  }
  if (url.startsWith("https://api.github.com/search/issues?")) {
    const q = new URL(url).searchParams.get("q");
    const items = q.includes(" user-review-requested:me")
      ? [
          {
            html_url: "https://github.com/acme/app/pull/1",
            title: "PR 1",
            repository_url: "https://api.github.com/repos/acme/app",
            user: { login: "alice", html_url: "https://github.com/alice" },
            labels: [],
          },
        ]
      : [];
    return Response.json({ total_count: items.length, incomplete_results: false, items });
  }
  if (url.startsWith("https://api.github.com/notifications?")) {
    return Response.json([
      {
        id: "1",
        reason: "subscribed",
        updated_at: "2026-12-14T07:59:00Z",
        subject: {
          type: "Issue",
          title: "Issue 2",
          url: "https://api.github.com/repos/acme/app/issues/2",
          latest_comment_url: "https://api.github.com/repos/acme/app/issues/comments/20",
        },
        repository: {
          full_name: "acme/app",
          html_url: "https://github.com/acme/app",
          owner: { login: "acme" },
        },
      },
    ]);
  }
  if (url === "https://api.github.com/repos/acme/app/issues/comments/20") {
    return Response.json({
      body: "hello",
      html_url: "https://github.com/acme/app/issues/2#issuecomment-20",
      user: { login: "alice" },
    });
  }
  if (url === "https://api.github.com/repos/acme/app/notifications" && init.method === "PUT") {
    // GitHub は本文の無い 205 を返す。
    return new Response(null, { status: 205 });
  }
  if (url === "https://slack.com/api/chat.postMessage") {
    return Response.json({ ok: true });
  }
  throw new Error(`unexpected fetch: ${url}`);
};

const env = {
  GITHUB_TOKEN: "ghp_smoke",
  SLACK_BOT_TOKEN: "xoxb-smoke",
  SLACK_CHANNEL_ID: "C0000000000",
  SLACK_ALERT_CHANNEL_ID: "C1111111111",
};

try {
  const worker = (await import("../js/index.mjs")).default;

  // 2026-12-14T08:00:00Z は日本時間で月曜の 17 時。
  const scheduledTime = Date.UTC(2026, 11, 14, 8, 0);

  // どの処理の cron 式でもなければ、ログを出すだけである。
  await worker.scheduled({ cron: "0 0 1 1 *", scheduledTime }, env, {});
  assert.deepEqual(lines, ["scheduled: cron=0 0 1 1 *"]);
  assert.deepEqual(requests, []);
  lines.length = 0;

  // 未読通知の転送。PUT と、本文の無い応答の読み取りもここで通す。
  await worker.scheduled({ cron: "* * * * *", scheduledTime }, env, {});
  assert.deepEqual(
    requests.map((r) => `${r.method} ${new URL(r.url).pathname}`),
    [
      "GET /notifications",
      "GET /repos/acme/app/issues/comments/20",
      "POST /api/chat.postMessage",
      "PUT /repos/acme/app/notifications",
    ],
  );
  assert.equal(new URL(requests[0].url).searchParams.get("before"), "2026-12-14T08:00:00Z");
  const forwarded = JSON.parse(requests[2].body);
  assert.equal(forwarded.channel, "C0000000000");
  assert.equal(forwarded.attachments[0].title, "acme/app#2 Issue 2");
  assert.equal(forwarded.attachments[0].text, "hello");
  assert.equal(requests[3].headers.Authorization, "Bearer ghp_smoke");
  assert.deepEqual(JSON.parse(requests[3].body), { last_read_at: "2026-12-14T08:00:00Z" });
  assert.deepEqual(lines, [
    "scheduled: cron=* * * * *",
    "notifications: unread=1 targets=1 posted=1 requests=4",
  ]);
  lines.length = 0;
  requests.length = 0;

  await worker.scheduled({ cron: "0 8 * * *", scheduledTime }, env, {});
  assert.deepEqual(
    requests.map((r) => `${r.method} ${new URL(r.url).origin}${new URL(r.url).pathname}`),
    [
      "GET https://holidays-jp.github.io/api/v1/date.json",
      "GET https://api.github.com/user",
      "GET https://api.github.com/search/issues",
      "GET https://api.github.com/search/issues",
      "GET https://api.github.com/search/issues",
      "POST https://slack.com/api/chat.postMessage",
    ],
  );
  assert.equal(requests[1].headers.Authorization, "Bearer ghp_smoke");

  const post = requests.at(-1);
  assert.equal(post.headers.Authorization, "Bearer xoxb-smoke");
  const message = JSON.parse(post.body);
  assert.equal(message.channel, "C0000000000");
  assert.equal(message.text, "<!channel> レビュー依頼が残っているみたいです！至急確認しましょう！");
  assert.equal(
    message.attachments[0].text,
    "[acme/app] <https://github.com/acme/app/pull/1|PR 1> (from <https://github.com/alice|alice>)",
  );
  assert.deepEqual(lines, [
    "scheduled: cron=0 8 * * *",
    "no_review: config include_owners=0 exclude_owners=0 exclude_labels=0",
    "no_review: posted reviewer=1 team=0 assign=0 mention=true holiday=false",
  ]);
} finally {
  console.log = originalLog;
  globalThis.fetch = originalFetch;
}

console.log("smoke: ok");
