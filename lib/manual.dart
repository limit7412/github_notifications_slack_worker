/// HTTP リクエストによる手動実行。
///
/// Cron Triggers を待たずに `scheduled` と同じ処理を動かすための入口である。
/// Worker の URL は誰でも叩けるので、Secret に登録したトークンを持つ
/// リクエストだけを通す。
library;

import 'dart:convert';

/// 手動実行のリクエストから、判定に使う部分だけを取り出したもの。
class ManualRequest {
  const ManualRequest({
    required this.method,
    required this.url,
    this.authorization,
  });

  /// HTTP メソッド。
  final String method;

  /// リクエストの URL。
  final Uri url;

  /// Authorization ヘッダの値。ヘッダが無ければ null。
  final String? authorization;
}

/// 手動実行のリクエストへの応答。
class ManualResponse {
  const ManualResponse(this.status, this.body, {this.headers = const {}});

  final int status;
  final String body;
  final Map<String, String> headers;
}

/// 手動実行を受け付けるパス。
const manualRunPath = '/run';

/// [request] を検査し、通れば [run] を実行する。
///
/// [token] は Secret に登録したトークンで、未登録なら null を渡す。
/// [run] には、クエリの `cron` で指定された cron 式が渡る。
///
/// 応答は次のとおり。
///
/// - 404: トークンが未登録。手動実行そのものが無効で、入口が無いのと同じに扱う。
/// - 401: トークンが無いか、一致しない。
/// - 404: パスが [manualRunPath] でない。
/// - 405: メソッドが POST でない。
/// - 400: `cron` が無い。
/// - 500: [run] が例外を投げた。
/// - 200: [run] が完了した。
///
/// トークンの検査をパスとメソッドの検査より先に行うのは、トークンを
/// 持たない相手に、受け付けるパスとメソッドを教えないためである。
Future<ManualResponse> handleManualRun(
  ManualRequest request, {
  required String? token,
  required Future<void> Function(String cron) run,
  void Function(String message) log = print,
}) async {
  // 空のトークンを有効にすると `Bearer ` だけで通ってしまうので、未登録と同じに扱う。
  if (token == null || token.isEmpty) {
    return const ManualResponse(404, 'not found\n');
  }
  if (!_authorized(request.authorization, token)) {
    return const ManualResponse(
      401,
      'unauthorized\n',
      headers: {'WWW-Authenticate': 'Bearer'},
    );
  }
  if (request.url.path != manualRunPath) {
    return const ManualResponse(404, 'not found\n');
  }
  // 実行は通知の既読化などの副作用を伴う。GET で受け付けると、URL を開いた
  // だけのブラウザやクローラの先読みでも動いてしまうので POST に限る。
  if (request.method != 'POST') {
    return const ManualResponse(
      405,
      'method not allowed\n',
      headers: {'Allow': 'POST'},
    );
  }
  final cron = request.url.queryParameters['cron'];
  if (cron == null || cron.isEmpty) {
    return const ManualResponse(400, 'missing query parameter: cron\n');
  }

  try {
    await run(cron);
  } catch (error, stackTrace) {
    // 例外の内容には通知の中身が含まれうるので、応答には載せずログにだけ出す。
    log('manual run failed: cron=$cron error=$error\n$stackTrace');
    return const ManualResponse(500, 'failed\n');
  }
  return const ManualResponse(200, 'ok\n');
}

bool _authorized(String? authorization, String token) {
  const prefix = 'Bearer ';
  if (authorization == null || !authorization.startsWith(prefix)) return false;
  return constantTimeEquals(authorization.substring(prefix.length), token);
}

/// 2 つの文字列が等しいかを、一致した長さによらない時間で判定する。
///
/// `==` は最初に食い違った位置で打ち切るので、応答までの時間から、
/// トークンが先頭から何文字合っているかを推測される余地がある。
/// ここでは長いほうの長さだけ必ず比較し、途中で打ち切らない。
bool constantTimeEquals(String a, String b) {
  final x = utf8.encode(a);
  final y = utf8.encode(b);
  final length = x.length > y.length ? x.length : y.length;
  var diff = x.length ^ y.length;
  for (var i = 0; i < length; i++) {
    diff |= (i < x.length ? x[i] : 0) ^ (i < y.length ? y[i] : 0);
  }
  return diff == 0;
}
