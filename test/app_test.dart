import 'package:github_notifications_slack_worker/app.dart';
import 'package:github_notifications_slack_worker/config.dart';
import 'package:github_notifications_slack_worker/github/client.dart';
import 'package:github_notifications_slack_worker/http.dart';
import 'package:test/test.dart';

import 'support.dart';

const secrets = {
  'GITHUB_TOKEN': 'ghp_test',
  'SLACK_BOT_TOKEN': 'xoxb-test',
  'SLACK_CHANNEL_ID': 'C0000000000',
  'SLACK_ALERT_CHANNEL_ID': 'C1111111111',
};

void main() {
  group('runScheduled', () {
    late FakeHttp http;
    late List<String> logs;
    late Map<String, List<Map<String, Object?>>> results;

    // 2026-12-14 は月曜で、祝日ではない。
    Future<void> run(
      String cron, {
      Map<String, String> secrets = secrets,
      String now = '2026-12-14T08:00:00Z',
    }) => runScheduled(
      cron,
      Runtime(
        secrets: secrets,
        get: http.get,
        post: http.post,
        send: http.send,
        now: DateTime.parse(now),
      ),
      log: logs.add,
    );

    setUp(() {
      logs = [];
      results = {};
      http = FakeHttp()
        ..onGet = (url) => switch (url.host + url.path) {
          'holidays-jp.github.io/api/v1/date.json' => jsonResponse({
            '2026-11-03': '文化の日',
          }),
          'api.github.com/user' => jsonResponse({'login': 'me'}),
          'api.github.com/search/issues' => jsonResponse(
            searchResult(results[qualifierOf(url)] ?? []),
          ),
          _ => throw StateError('unexpected GET: $url'),
        };
    });

    test('どの処理の cron 式でもなければ、ログを出すだけで何も送らない', () async {
      await run('0 0 1 1 *');

      expect(logs, ['scheduled: cron=0 0 1 1 *']);
      expect(http.requests, isEmpty);
    });

    test('毎分の cron 式では、未読通知を転送する', () async {
      final original = http.onGet;
      http.onGet = (url) => switch (url.path) {
        '/notifications' => jsonResponse([notificationItem(1, comment: 10)]),
        '/repos/acme/app/issues/comments/10' => jsonResponse({
          'body': 'looks good',
          'html_url': 'https://github.com/acme/app/pull/1#issuecomment-10',
          'user': {'login': 'alice'},
        }),
        _ => original(url),
      };

      await run(notificationsCron);

      expect(http.requests, [
        'GET /notifications',
        'GET /repos/acme/app/issues/comments/10',
        'POST /api/chat.postMessage',
        'PUT /repos/acme/app/notifications',
      ]);
      expect(http.posts.single['channel'], 'C0000000000');
    });

    test('未読通知の転送に失敗したら、アラート用のチャンネルに知らせてから例外を投げ直す', () async {
      http.onGet = (url) => const HttpResponse(status: 403, body: '{}');

      await expectLater(
        run(notificationsCron),
        throwsA(isA<GithubApiException>()),
      );

      final alert = http.posts.single;
      expect(alert['channel'], 'C1111111111');
      expect(alert['text'], '未読通知の転送 でエラーが発生しました');
      expect(http.puts, isEmpty);
    });

    test('未レビュー PR を集計して、通知用のチャンネルに投稿する', () async {
      results = {
        'user-review-requested': [searchItem(1)],
        'review-requested': [searchItem(1)],
        'assignee': [searchItem(2, author: 'me')],
      };

      await run(noReviewCron);

      final post = http.posts.single;
      expect(post['channel'], 'C0000000000');
      expect(post['text'], '<!channel> レビュー依頼が残っているみたいです！至急確認しましょう！');
      final attachments = post['attachments'] as List<Object?>;
      expect(attachments.map((a) => (a as Map<String, Object?>)['title']), [
        'reviewer',
        'reviewer(team)',
        'assign',
      ]);
      expect(
        logs.last,
        'no_review: posted reviewer=1 team=0 assign=1 mention=true holiday=false',
      );
    });

    test('GitHub には GET しか送らない', () async {
      await run(noReviewCron);

      expect(http.gets.map((u) => u.host), [
        'holidays-jp.github.io',
        'api.github.com',
        'api.github.com',
        'api.github.com',
        'api.github.com',
      ]);
      expect(http.posts.single['channel'], 'C0000000000');
    });

    test('PR が無い日は、無いことだけを投稿する', () async {
      await run(noReviewCron);

      expect(http.posts.single, {
        'text': '現在アサインされているレビューはありません！',
        'channel': 'C0000000000',
      });
    });

    test('祝日はメンションを付けない', () async {
      results = {
        'user-review-requested': [searchItem(1)],
      };

      // 2026-11-03 は火曜で、文化の日。
      await run(noReviewCron, now: '2026-11-03T08:00:00Z');

      expect(http.posts.single['text'], isNot(contains('<!channel>')));
    });

    test('祝日データを取得できなくても、平日として通知を続ける', () async {
      final original = http.onGet;
      http.onGet = (url) => url.host == 'holidays-jp.github.io'
          ? const HttpResponse(status: 403, body: 'forbidden')
          : original(url);
      results = {
        'user-review-requested': [searchItem(1)],
      };

      await run(noReviewCron);

      expect(http.posts.single['text'], contains('<!channel>'));
      expect(logs, contains(contains('[warn] holiday check failed')));
    });

    test('失敗したら、アラート用のチャンネルに知らせてから例外を投げ直す', () async {
      final original = http.onGet;
      http.onGet = (url) => url.path == '/search/issues'
          ? const HttpResponse(status: 403, body: '{}')
          : original(url);

      await expectLater(run(noReviewCron), throwsA(isA<GithubApiException>()));

      final alert = http.posts.single;
      expect(alert['channel'], 'C1111111111');
      expect(alert['text'], '未レビュー PR の通知 でエラーが発生しました');
      expect('${alert['attachments']}', contains('returned HTTP 403'));
    });

    test('必須の Secret が欠けていたら、何も送らずに例外にする', () async {
      await expectLater(
        run(noReviewCron, secrets: const {}),
        throwsA(isA<ConfigException>()),
      );

      expect(http.gets, isEmpty);
      expect(http.posts, isEmpty);
    });
  });
}
