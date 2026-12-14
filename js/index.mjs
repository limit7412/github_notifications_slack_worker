// Workers の入口。dart2js の出力を読み込み、Dart 側がグローバルに
// 登録した関数へ処理を渡す。処理は Dart 側に書き、ここには足さない。
import "../build/main.dart.js";

export default {
  async scheduled(controller, env, ctx) {
    await globalThis.__dartScheduled(controller, env);
  },

  // 手動実行の入口。リクエストの検査は Dart 側（lib/manual.dart）で行う。
  async fetch(request, env, ctx) {
    return await globalThis.__dartFetch(request, env);
  },
};
