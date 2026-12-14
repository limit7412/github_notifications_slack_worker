/// 実行時のエラーをアラート用のチャンネルに知らせる。
library;

import 'slack/client.dart';

/// アラートに載せるエラーの内容の上限（文字数）。
///
/// 外部の API のエラー応答がそのまま例外の内容に入ることがあるので、
/// Slack の本文の上限を超えないように切り詰める。
const maxAlertLength = 1500;

/// [error] をアラートの本文にする。
String describeError(Object error) {
  final message = '$error';
  return message.length <= maxAlertLength
      ? message
      : '${message.substring(0, maxAlertLength)}...(省略)';
}

/// [error] を [channel] に投稿する。
///
/// [job] は失敗した処理の名前で、アラートの見出しに入る。
///
/// 投稿の失敗は例外にせず、[log] に出すだけにする。アラートを呼ぶのは
/// 元のエラーを処理している途中であり、ここで例外を投げると元のエラーが
/// 呼び出し元に伝わらなくなるためである。
Future<void> sendAlert({
  required SlackClient slack,
  required String channel,
  required String job,
  required Object error,
  required void Function(String message) log,
}) async {
  final title = '$job でエラーが発生しました';
  try {
    await slack.postMessage(channel, {
      'text': title,
      'attachments': [
        {'color': '#dc143c', 'text': describeError(error)},
      ],
    });
  } catch (alertError) {
    log('failed to send alert: $alertError');
  }
}
