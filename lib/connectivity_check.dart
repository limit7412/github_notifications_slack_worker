/// GitHub と Slack への疎通確認。
///
/// 一時的なコードである。デプロイした Worker から GitHub の API を読めること、
/// 通知用とアラート用のチャンネルに投稿できることを確かめたら、
/// このファイルと呼び出し元を revert で取り除く。
///
/// GitHub に対しては読み取りしか行わない。通知は既読にしない。
library;

import 'dart:convert';

import 'http.dart';
import 'slack/client.dart';

/// 疎通確認に使う Secret の名前。
const connectivitySecretNames = [
  'GITHUB_TOKEN',
  'SLACK_BOT_TOKEN',
  'SLACK_CHANNEL_ID',
  'SLACK_ALERT_CHANNEL_ID',
];

/// 疎通確認を動かす cron 式。
const connectivityCron = '* * * * *';

/// 疎通確認を動かす間隔（分）。
///
/// cron は毎分起動するので、毎回投稿すると revert がデプロイされるまでに
/// 何件も投稿が並ぶ。分がこの値の倍数のときだけ動かして、件数を抑える。
const connectivityIntervalMinutes = 5;

/// この起動で疎通確認を動かすかを返す。
///
/// [cron] は起動した cron 式、[scheduledTime] は起動が予定されていた時刻。
/// 日次の cron は毎分の cron と同じ時刻に起動するので、[cron] を見ないと
/// その時刻だけ 2 回投稿される。
bool shouldCheckConnectivity(String cron, DateTime scheduledTime) =>
    cron == connectivityCron &&
    scheduledTime.toUtc().minute % connectivityIntervalMinutes == 0;

/// GitHub の API を読み、結果を通知用とアラート用のチャンネルに投稿する。
///
/// [secrets] は Secret の名前から値への対応で、未登録の名前は含めない。
///
/// GitHub の読み取りに失敗しても例外にせず、失敗の内容を Slack に投稿する。
/// Slack への投稿に失敗したら例外を投げる。結果を伝える先が無いためで、
/// 内容は Worker のログで確かめる。
Future<void> checkConnectivity({
  required Map<String, String> secrets,
  required HttpGet get,
  required HttpPost post,
  void Function(String message) log = print,
}) async {
  final missing = [
    for (final name in connectivitySecretNames)
      if ((secrets[name] ?? '').isEmpty) name,
  ];
  if (missing.isNotEmpty) {
    throw StateError('connectivity: missing secrets: ${missing.join(', ')}');
  }

  final github = await _checkGithub(secrets['GITHUB_TOKEN']!, get);
  for (final line in github) {
    log('connectivity: $line');
  }

  final slack = SlackClient(token: secrets['SLACK_BOT_TOKEN']!, post: post);
  final destinations = {
    '通知用': secrets['SLACK_CHANNEL_ID']!,
    'アラート用': secrets['SLACK_ALERT_CHANNEL_ID']!,
  };

  // 片方のチャンネルで失敗しても、もう片方には投稿を試みる。
  // どちらが失敗したかを 1 回の実行で見分けるためである。
  final failures = <String>[];
  for (final MapEntry(key: label, value: channel) in destinations.entries) {
    final text = [
      '疎通確認（$labelチャンネル）',
      for (final line in github) '• $line',
      '• Slack: このメッセージが届いていれば投稿できている',
    ].join('\n');
    try {
      await slack.postMessage(channel, {'text': text});
      log('connectivity: slack $label: ok');
    } catch (error) {
      // 投稿の拒否（SlackApiException）だけでなく、接続の失敗もここで受ける。
      final message = error is SlackApiException ? error.message : '$error';
      log('connectivity: slack $label: $message');
      failures.add('$label: $message');
    }
  }
  if (failures.isNotEmpty) {
    throw StateError('connectivity: slack failed: ${failures.join('; ')}');
  }
}

/// GitHub の API を読み、結果を 1 行ずつの文にして返す。
///
/// 読むのは認証したユーザーと未読通知の一覧で、どちらも GET である。
/// 通知の中身は結果に含めず、件数だけを返す。
Future<List<String>> _checkGithub(String token, HttpGet get) async {
  final headers = {
    'Authorization': 'Bearer $token',
    'Accept': 'application/vnd.github+json',
    'X-GitHub-Api-Version': '2022-11-28',
    // GitHub は User-Agent の無いリクエストを 403 で拒否する。
    // Workers の fetch は User-Agent を自動では付けない。
    'User-Agent': 'github-notifications-slack-worker',
  };

  Future<String> read(
    String label,
    Uri url,
    String Function(Object? json) describe,
  ) async {
    try {
      final res = await get(url, headers: headers);
      if (res.status != 200) return 'GitHub $label: 失敗（HTTP ${res.status}）';
      return 'GitHub $label: OK（${describe(jsonDecode(res.body))}）';
    } catch (error) {
      return 'GitHub $label: 失敗（$error）';
    }
  }

  return [
    await read(
      'GET /user',
      Uri.https('api.github.com', '/user'),
      (json) =>
          json is Map<String, Object?> ? 'login=${json['login']}' : '応答が想定と違う',
    ),
    await read(
      'GET /notifications',
      Uri.https('api.github.com', '/notifications', {'per_page': '50'}),
      (json) =>
          json is List<Object?> ? '未読 ${json.length} 件、先頭 50 件まで' : '応答が想定と違う',
    ),
  ];
}
