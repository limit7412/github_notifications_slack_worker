/// Workers の `fetch` による HTTP の送信。
library;

import 'dart:js_interop';
import 'dart:js_interop_unsafe';

import '../http.dart';

@JS('fetch')
external JSPromise<_Response> _fetch(String url, JSObject init);

extension type _Response._(JSObject _) implements JSObject {
  external int get status;
  external _Headers get headers;
  external JSPromise<JSString> text();
}

extension type _Headers._(JSObject _) implements JSObject {
  external String? get(String name);
}

/// [HttpGet] の実装。
Future<HttpResponse> fetchGet(
  Uri url, {
  required Map<String, String> headers,
}) => _send('GET', url, headers, null);

/// [HttpPost] の実装。
Future<HttpResponse> fetchPost(
  Uri url, {
  required Map<String, String> headers,
  required String body,
}) => _send('POST', url, headers, body);

/// [HttpSend] の実装。
Future<HttpResponse> fetchSend(
  String method,
  Uri url, {
  required Map<String, String> headers,
  required String body,
}) => _send(method, url, headers, body);

Future<HttpResponse> _send(
  String method,
  Uri url,
  Map<String, String> headers,
  String? body,
) async {
  final jsHeaders = JSObject();
  for (final MapEntry(:key, :value) in headers.entries) {
    jsHeaders[key] = value.toJS;
  }
  final init = JSObject()
    ..['method'] = method.toJS
    ..['headers'] = jsHeaders;
  if (body != null) init['body'] = body.toJS;

  final res = await _fetch(url.toString(), init).toDart;
  final retryAfter = res.headers.get('retry-after');
  return HttpResponse(
    status: res.status,
    // 呼び出し側が読むヘッダは Retry-After だけなので、それだけを写す。
    headers: {'retry-after': ?retryAfter},
    body: (await res.text().toDart).toDart,
  );
}
