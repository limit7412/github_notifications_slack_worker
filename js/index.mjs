// Workers の入口。dart2js の出力を読み込み、Dart 側がグローバルに
// 登録した関数へ処理を渡す。処理は Dart 側に書き、ここには足さない。
import "../build/main.dart.js";

export default {
  async scheduled(controller, env, ctx) {
    await globalThis.__dartScheduled(controller, env);
  },
};
