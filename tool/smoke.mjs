// JS に変換した Worker を Node.js で読み込み、scheduled ハンドラと fetch
// ハンドラが Dart の処理まで届くことを確かめる。workerd での動作は確かめない。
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

// 手動実行のリクエストを送り、ステータスコードを返す。
async function run(worker, env, { method = "POST", path = "/run?cron=0+8+*+*+*", token } = {}) {
  const headers = token === undefined ? {} : { Authorization: `Bearer ${token}` };
  const request = new Request(`https://worker.example${path}`, { method, headers });
  const response = await worker.fetch(request, env, {});
  assert.ok(response instanceof Response);
  return response.status;
}

try {
  const worker = (await import("../js/index.mjs")).default;

  await worker.scheduled({ cron: "*/5 * * * *" }, {}, {});
  assert.deepEqual(lines, ["scheduled: cron=*/5 * * * *"]);
  lines.length = 0;

  // トークンが未登録なら、手動実行は無効である。
  assert.equal(await run(worker, {}, { token: "smoke-token" }), 404);

  const env = { MANUAL_RUN_TOKEN: "smoke-token" };
  assert.equal(await run(worker, env), 401);
  assert.equal(await run(worker, env, { token: "wrong-token" }), 401);
  assert.equal(await run(worker, env, { token: "smoke-token", method: "GET" }), 405);
  assert.equal(await run(worker, env, { token: "smoke-token", path: "/" }), 404);
  assert.deepEqual(lines, []);

  assert.equal(await run(worker, env, { token: "smoke-token" }), 200);
  assert.deepEqual(lines, ["scheduled: cron=0 8 * * *"]);
} finally {
  console.log = originalLog;
}

console.log("smoke: ok");
