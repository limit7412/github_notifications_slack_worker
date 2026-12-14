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
try {
  const worker = (await import("../js/index.mjs")).default;
  await worker.scheduled({ cron: "*/5 * * * *" }, {}, {});
} finally {
  console.log = originalLog;
}

assert.deepEqual(lines, ["scheduled: cron=*/5 * * * *"]);
console.log("smoke: ok");
