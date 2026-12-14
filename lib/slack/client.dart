/// Slack の Web API（`chat.postMessage`）への投稿。
library;

import 'dart:convert';

import '../http.dart';

/// 指定した時間だけ待つ関数の型。
typedef Sleep = Future<void> Function(Duration duration);

/// Slack に投稿できなかったことを表す例外。
class SlackApiException implements Exception {
  const SlackApiException(this.message);

  final String message;

  @override
  String toString() => 'SlackApiException: $message';
}

/// Bot User OAuth Token で `chat.postMessage` を呼び出す。
///
/// Incoming Webhook は URL ごとに投稿先が決まるが、`chat.postMessage` は
/// 投稿先を呼び出しごとに指定する。そのため通知用とアラート用のチャンネルを
/// 1 つのトークンで使い分けられる。
class SlackClient {
  SlackClient({
    required this._token,
    required this._post,
    this._sleep = _delay,
  });

  /// 送信を試みる回数の上限。
  static const maxAttempts = 3;

  /// 再送までに待つ時間の上限。
  static const maxRetryWait = Duration(seconds: 5);

  static final _endpoint = Uri.https('slack.com', '/api/chat.postMessage');

  final String _token;
  final HttpPost _post;
  final Sleep _sleep;

  /// [channel] に [message] を投稿する。
  ///
  /// [channel] はチャンネル ID、[message] は `text` や `attachments` など
  /// `chat.postMessage` の引数である。`channel` は [channel] で上書きする。
  ///
  /// 投稿できたら戻り、できなかったら [SlackApiException] を投げる。
  /// 呼び出し側は投稿の成功を前提に通知を既読にするので、失敗を成功として
  /// 返すと、投稿されていない通知がどこにも表示されないまま既読になる。
  Future<void> postMessage(String channel, Map<String, Object?> message) async {
    final body = jsonEncode({...message, 'channel': channel});
    for (var attempt = 1; ; attempt++) {
      final res = await _post(
        _endpoint,
        headers: {
          'Authorization': 'Bearer $_token',
          // charset を付けないと、Slack は応答に missing_charset の警告を付ける。
          'Content-Type': 'application/json; charset=utf-8',
        },
        body: body,
      );

      final failure = _failure(res);
      if (failure == null) return;

      // 通知は複数の投稿に分かれることがあり、1 回の実行で続けて投稿する。
      // レート制限や一時的な障害でその実行を失敗にすると通知が遅れるので、
      // Retry-After に従って送り直す。
      if (failure.retryable && attempt < maxAttempts) {
        await _sleep(_retryAfter(res));
        continue;
      }
      throw SlackApiException(failure.message);
    }
  }

  /// 応答が失敗を表していれば、その内容を返す。成功なら null を返す。
  ///
  /// `chat.postMessage` は、トークンの失効や投稿先の誤りでも HTTP 200 を返し、
  /// 本文の `ok` を false にする。Incoming Webhook と違ってステータスコード
  /// だけでは成否が分からないので、本文まで見る。
  _Failure? _failure(HttpResponse res) {
    if (res.status == 429 || res.status >= 500) {
      return _Failure(
        'chat.postMessage returned HTTP ${res.status}',
        retryable: true,
      );
    }
    if (res.status < 200 || res.status >= 300) {
      return _Failure('chat.postMessage returned HTTP ${res.status}');
    }

    final Object? json;
    try {
      json = jsonDecode(res.body);
    } on FormatException {
      return _Failure('chat.postMessage returned a non-JSON body');
    }
    if (json is! Map<String, Object?>) {
      return _Failure('chat.postMessage returned an unexpected body');
    }
    if (json['ok'] == true) return null;

    final error = json['error'];
    final code = error is String ? error : 'unknown_error';
    return _Failure(
      'chat.postMessage failed: $code',
      // Slack はレート制限を HTTP 200 の ok:false で返すこともある。
      retryable: code == 'ratelimited',
    );
  }

  /// 再送までに待つ時間を返す。
  ///
  /// Retry-After に従う。ヘッダが無ければ 1 秒とし、長い指定は実行時間を
  /// 使い切らないよう [maxRetryWait] で打ち切る。
  Duration _retryAfter(HttpResponse res) {
    final seconds = double.tryParse(res.headers['retry-after'] ?? '') ?? 1.0;
    final wait = Duration(milliseconds: (seconds * 1000).round());
    if (wait.isNegative) return Duration.zero;
    return wait > maxRetryWait ? maxRetryWait : wait;
  }
}

class _Failure {
  const _Failure(this.message, {this.retryable = false});

  final String message;
  final bool retryable;
}

Future<void> _delay(Duration duration) => Future.delayed(duration);
