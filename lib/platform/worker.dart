/// Cloudflare Workers の JS とのつなぎ込み。
///
/// `dart:js_interop` に依存するコードはこのディレクトリに閉じ込める。
/// ここにあるコードは Dart VM では動かないので、`dart test` の対象に
/// せず、`tool/smoke.mjs` で JS に変換した結果を動かして確かめる。
library;

import 'dart:js_interop';
import 'dart:js_interop_unsafe';

import '../app.dart';

/// `scheduled` ハンドラの第 1 引数（ScheduledController）。
extension type ScheduledController._(JSObject _) implements JSObject {
  /// 起動した cron 式。
  external String get cron;
}

/// `js/index.mjs` が呼び出す関数をグローバルに登録する。
///
/// dart2js の出力は ES モジュールとして export できない。そのため
/// グローバルに置いた関数を、JS の入口から呼び出す形にしている。
void registerHandlers() {
  globalContext['__dartScheduled'] = _scheduled.toJS;
}

JSPromise<JSAny?> _scheduled(ScheduledController controller, JSObject env) {
  return runScheduled(controller.cron).toJS;
}
