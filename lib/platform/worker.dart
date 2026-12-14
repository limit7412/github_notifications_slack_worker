/// Cloudflare Workers の JS とのつなぎ込み。
///
/// `dart:js_interop` に依存するコードはこのディレクトリに閉じ込める。
/// ここにあるコードは Dart VM では動かないので、`dart test` の対象に
/// せず、`tool/smoke.mjs` で JS に変換した結果を動かして確かめる。
library;

import 'dart:js_interop';
import 'dart:js_interop_unsafe';

import '../app.dart';
import '../connectivity_check.dart';
import 'fetch.dart';

/// `scheduled` ハンドラの第 1 引数（ScheduledController）。
extension type ScheduledController._(JSObject _) implements JSObject {
  /// 起動した cron 式。
  external String get cron;

  /// 起動が予定されていた時刻（エポックからのミリ秒）。
  external double get scheduledTime;
}

/// `js/index.mjs` が呼び出す関数をグローバルに登録する。
///
/// dart2js の出力は ES モジュールとして export できない。そのため
/// グローバルに置いた関数を、JS の入口から呼び出す形にしている。
void registerHandlers() {
  globalContext['__dartScheduled'] = _scheduled.toJS;
}

JSPromise<JSAny?> _scheduled(ScheduledController controller, JSObject env) {
  return _runScheduled(controller, env).toJS;
}

Future<void> _runScheduled(ScheduledController controller, JSObject env) async {
  await runScheduled(controller.cron);

  // 一時的な疎通確認。確かめ終えたら revert で取り除く。
  final scheduledTime = DateTime.fromMillisecondsSinceEpoch(
    controller.scheduledTime.toInt(),
    isUtc: true,
  );
  if (shouldCheckConnectivity(controller.cron, scheduledTime)) {
    await checkConnectivity(
      secrets: {
        for (final name in connectivitySecretNames) name: ?_secret(env, name),
      },
      get: fetchGet,
      post: fetchPost,
    );
  }
}

/// [env] から [name] の Secret を読む。登録されていなければ null を返す。
String? _secret(JSObject env, String name) {
  final value = env[name];
  return value.isA<JSString>() ? (value as JSString).toDart : null;
}
