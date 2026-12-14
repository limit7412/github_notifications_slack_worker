/// Cloudflare Workers の JS とのつなぎ込み。
///
/// `dart:js_interop` に依存するコードはこのディレクトリに閉じ込める。
/// ここにあるコードは Dart VM では動かないので、`dart test` の対象に
/// せず、`tool/smoke.mjs` で JS に変換した結果を動かして確かめる。
library;

import 'dart:js_interop';
import 'dart:js_interop_unsafe';

import '../app.dart';
import '../manual.dart';

/// `scheduled` ハンドラの第 1 引数（ScheduledController）。
extension type ScheduledController._(JSObject _) implements JSObject {
  /// 起動した cron 式。
  external String get cron;
}

/// `fetch` ハンドラの第 1 引数（Request）。
extension type FetchRequest._(JSObject _) implements JSObject {
  external String get method;
  external String get url;
  external FetchHeaders get headers;
}

/// Request のヘッダ（Headers）。
extension type FetchHeaders._(JSObject _) implements JSObject {
  /// [name] のヘッダの値。無ければ null。
  external String? get(String name);
}

/// `fetch` ハンドラが返す応答（Response）。
@JS('Response')
extension type FetchResponse._(JSObject _) implements JSObject {
  external factory FetchResponse(String body, FetchResponseInit init);
}

/// Response のコンストラクタの第 2 引数。
extension type FetchResponseInit._(JSObject _) implements JSObject {
  external factory FetchResponseInit({int status, JSObject headers});
}

/// 手動実行のトークンを入れる Secret の名前。
const manualRunTokenName = 'MANUAL_RUN_TOKEN';

/// `js/index.mjs` が呼び出す関数をグローバルに登録する。
///
/// dart2js の出力は ES モジュールとして export できない。そのため
/// グローバルに置いた関数を、JS の入口から呼び出す形にしている。
void registerHandlers() {
  globalContext['__dartScheduled'] = _scheduled.toJS;
  globalContext['__dartFetch'] = _fetch.toJS;
}

JSPromise<JSAny?> _scheduled(ScheduledController controller, JSObject env) {
  return runScheduled(controller.cron).toJS;
}

JSPromise<FetchResponse> _fetch(FetchRequest request, JSObject env) {
  return _handleFetch(request, env).toJS;
}

Future<FetchResponse> _handleFetch(FetchRequest request, JSObject env) async {
  final res = await handleManualRun(
    ManualRequest(
      method: request.method,
      url: Uri.parse(request.url),
      authorization: request.headers.get('Authorization'),
    ),
    token: _secret(env, manualRunTokenName),
    run: runScheduled,
  );

  final headers = JSObject();
  headers['Content-Type'] = 'text/plain; charset=utf-8'.toJS;
  for (final MapEntry(:key, :value) in res.headers.entries) {
    headers[key] = value.toJS;
  }
  return FetchResponse(
    res.body,
    FetchResponseInit(status: res.status, headers: headers),
  );
}

/// [env] から [name] の Secret を読む。登録されていなければ null を返す。
String? _secret(JSObject env, String name) {
  final value = env[name];
  return value.isA<JSString>() ? (value as JSString).toDart : null;
}
