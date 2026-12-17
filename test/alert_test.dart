import 'package:github_notifications_slack_worker/alert.dart';
import 'package:github_notifications_slack_worker/http.dart';
import 'package:github_notifications_slack_worker/slack/client.dart';
import 'package:test/test.dart';

import 'support.dart';

void main() {
  group('describeError', () {
    test('短い内容はそのまま返す', () {
      expect(describeError(StateError('boom')), 'Bad state: boom');
    });

    test('長い内容は上限で切り詰める', () {
      final text = describeError('x' * (maxAlertLength + 1));

      expect(text, '${'x' * maxAlertLength}...(省略)');
    });
  });

  group('sendAlert', () {
    late FakeHttp http;
    late List<String> logs;

    Future<void> send() => sendAlert(
      slack: SlackClient(token: 'xoxb-test', post: http.post),
      channel: 'C1111111111',
      job: '未レビュー PR の通知',
      error: StateError('boom'),
      log: logs.add,
    );

    setUp(() {
      http = FakeHttp();
      logs = [];
    });

    test('エラーの内容をアラート用のチャンネルに投稿する', () async {
      await send();

      expect(http.posts.single, {
        'text': '未レビュー PR の通知 でエラーが発生しました',
        'attachments': [
          {'color': '#dc143c', 'text': 'Bad state: boom'},
        ],
        'channel': 'C1111111111',
      });
    });

    test('投稿に失敗しても例外にせず、ログに出す', () async {
      http.onPost = (url, body) => const HttpResponse(
        status: 200,
        body: '{"ok":false,"error":"channel_not_found"}',
      );

      await send();

      expect(logs.single, contains('channel_not_found'));
    });
  });
}
