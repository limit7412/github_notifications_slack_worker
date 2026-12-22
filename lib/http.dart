/// HTTP の送信を、実行環境から切り離して扱うための型。
///
/// Workers では `fetch` で送る。その実装は `dart:js_interop` を使うので
/// `lib/platform/` に置き、ここには型だけを置く。テストでは偽の関数を渡す。
library;

/// HTTP の応答。
class HttpResponse {
  const HttpResponse({
    required this.status,
    this.headers = const {},
    this.body = '',
  });

  /// ステータスコード。
  final int status;

  /// 応答ヘッダ。名前は小文字で入れる。
  final Map<String, String> headers;

  /// 応答の本文。
  final String body;
}

/// [url] に [body] を POST する関数の型。
typedef HttpPost = Future<HttpResponse> Function(
  Uri url, {
  required Map<String, String> headers,
  required String body,
});

/// [url] を GET する関数の型。
typedef HttpGet = Future<HttpResponse> Function(
  Uri url, {
  required Map<String, String> headers,
});

/// [url] に [body] を [method]（`PUT` や `PATCH`）で送る関数の型。
typedef HttpSend = Future<HttpResponse> Function(
  String method,
  Uri url, {
  required Map<String, String> headers,
  required String body,
});
