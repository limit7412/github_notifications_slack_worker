// JS に変換した Worker を Node.js で読み込み、scheduled ハンドラが
// Dart の処理まで届くことを確かめる。workerd での動作は確かめない。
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

// 一時的な疎通確認のために、外部への fetch を偽物に差し替える。
const requests = [];
const originalFetch = globalThis.fetch;
globalThis.fetch = async (url, init) => {
  requests.push({ url, method: init.method, body: init.body });
  if (url === "https://api.github.com/user") {
    return Response.json({ login: "acme-dev" });
  }
  if (url.startsWith("https://api.github.com/notifications")) {
    return Response.json([{ id: "1" }]);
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

  // 分が 5 の倍数でなければ、疎通確認は動かない。
  const off = Date.UTC(2026, 11, 14, 8, 1);
  await worker.scheduled({ cron: "* * * * *", scheduledTime: off }, env, {});
  assert.deepEqual(lines, ["scheduled: cron=* * * * *"]);
  assert.deepEqual(requests, []);
  lines.length = 0;

  const on = Date.UTC(2026, 11, 14, 8, 5);
  await worker.scheduled({ cron: "* * * * *", scheduledTime: on }, env, {});
  assert.deepEqual(
    requests.map((r) => `${r.method} ${r.url}`),
    [
      "GET https://api.github.com/user",
      "GET https://api.github.com/notifications?per_page=50",
      "POST https://slack.com/api/chat.postMessage",
      "POST https://slack.com/api/chat.postMessage",
    ],
  );
  assert.deepEqual(
    requests.slice(2).map((r) => JSON.parse(r.body).channel),
    ["C0000000000", "C1111111111"],
  );
  assert.deepEqual(lines, [
    "scheduled: cron=* * * * *",
    "connectivity: GitHub GET /user: OK（login=acme-dev）",
    "connectivity: GitHub GET /notifications: OK（未読 1 件、先頭 50 件まで）",
    "connectivity: slack 通知用: ok",
    "connectivity: slack アラート用: ok",
  ]);
} finally {
  console.log = originalLog;
  globalThis.fetch = originalFetch;
}

console.log("smoke: ok");
