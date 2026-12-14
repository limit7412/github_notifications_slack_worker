import 'dart:convert';

import 'package:github_notifications_slack_worker/connectivity_check.dart';
import 'package:github_notifications_slack_worker/http.dart';
import 'package:test/test.dart';

const secrets = {
  'GITHUB_TOKEN': 'ghp_test',
  'SLACK_BOT_TOKEN': 'xoxb-test',
  'SLACK_CHANNEL_ID': 'C0000000000',
  'SLACK_ALERT_CHANNEL_ID': 'C1111111111',
};

const slackOk = HttpResponse(status: 200, body: '{"ok":true}');

void main() {
  group('shouldCheckConnectivity', () {
    test('毎分の cron で、分が 5 の倍数のときだけ動かす', () {
      bool at(String cron, int minute) =>
          shouldCheckConnectivity(cron, DateTime.utc(2026, 12, 14, 8, minute));

      expect(at('* * * * *', 0), isTrue);
      expect(at('* * * * *', 25), isTrue);
      expect(at('* * * * *', 1), isFalse);
      expect(at('* * * * *', 59), isFalse);
      expect(at('0 8 * * *', 0), isFalse);
    });
  });

  group('checkConnectivity', () {
    late List<String> gets;
    late List<Map<String, Object?>> posts;
    late List<String> logs;
    late Map<String, HttpResponse> github;
    late Map<String, HttpResponse> slack;

    Future<HttpResponse> get(
      Uri url, {
      required Map<String, String> headers,
    }) async {
      expect(headers['Authorization'], 'Bearer ghp_test');
      expect(headers['User-Agent'], isNotEmpty);
      gets.add(url.path);
      return github[url.path]!;
    }

    Future<HttpResponse> post(
      Uri url, {
      required Map<String, String> headers,
      required String body,
    }) async {
      final json = jsonDecode(body) as Map<String, Object?>;
      posts.add(json);
      return slack[json['channel']] ?? slackOk;
    }

    Future<void> check({Map<String, String> secrets = secrets}) =>
        checkConnectivity(
          secrets: secrets,
          get: get,
          post: post,
          log: logs.add,
        );

    setUp(() {
      gets = [];
      posts = [];
      logs = [];
      github = {
        '/user': const HttpResponse(status: 200, body: '{"login":"acme-dev"}'),
        '/notifications': const HttpResponse(
          status: 200,
          body: '[{"id":"1","subject":{"title":"secret title"}},{"id":"2"}]',
        ),
      };
      slack = {};
    });

    test('GitHub を読み、結果を 2 つのチャンネルに投稿する', () async {
      await check();

      expect(gets, ['/user', '/notifications']);
      expect(posts.map((p) => p['channel']), ['C0000000000', 'C1111111111']);
      final text = posts.first['text'] as String;
      expect(text, contains('GitHub GET /user: OK（login=acme-dev）'));
      expect(text, contains('GitHub GET /notifications: OK（未読 2 件'));
    });

    test('通知の中身は投稿にもログにも出さない', () async {
      await check();

      expect(jsonEncode(posts), isNot(contains('secret title')));
      expect(logs.join('\n'), isNot(contains('secret title')));
    });

    test('GitHub が失敗しても、失敗の内容を Slack に投稿する', () async {
      github['/notifications'] = const HttpResponse(status: 403, body: '{}');

      await check();

      expect(posts, hasLength(2));
      expect(
        posts.first['text'],
        contains('GitHub GET /notifications: 失敗（HTTP 403）'),
      );
    });

    test('片方のチャンネルで失敗しても、もう片方に投稿してから例外にする', () async {
      slack['C0000000000'] = const HttpResponse(
        status: 200,
        body: '{"ok":false,"error":"not_in_channel"}',
      );

      await expectLater(
        check(),
        throwsA(
          isA<StateError>().having(
            (e) => e.message,
            'message',
            contains('通知用: chat.postMessage failed: not_in_channel'),
          ),
        ),
      );
      expect(posts.map((p) => p['channel']), ['C0000000000', 'C1111111111']);
    });

    test('Secret が欠けていたら、何も送らずに例外にする', () async {
      final partial = {...secrets}..remove('SLACK_ALERT_CHANNEL_ID');

      await expectLater(
        check(secrets: partial),
        throwsA(
          isA<StateError>().having(
            (e) => e.message,
            'message',
            contains('SLACK_ALERT_CHANNEL_ID'),
          ),
        ),
      );
      expect(gets, isEmpty);
      expect(posts, isEmpty);
    });
  });
}
