import 'package:github_notifications_slack_worker/config.dart';
import 'package:github_notifications_slack_worker/github/client.dart';
import 'package:github_notifications_slack_worker/http.dart';
import 'package:github_notifications_slack_worker/notification/api.dart';
import 'package:github_notifications_slack_worker/notification/message.dart';
import 'package:github_notifications_slack_worker/notification/usecase.dart';
import 'package:github_notifications_slack_worker/slack/client.dart';
import 'package:test/test.dart';

import '../support.dart';

const apiBase = 'https://api.github.com';

void main() {
  late FakeHttp http;
  late List<String> logs;

  /// `/notifications` が返す未読通知。
  late List<Map<String, Object?>> unread;

  /// `/notifications` 以外の GET への応答。パスで引く。
  late Map<String, Object?> resources;

  Future<void> run({
    Set<String> includeOwners = const {},
    Set<String> excludeOwners = const {},
    Set<String> excludeLabels = const {},
  }) => forwardNotifications(
    config: Config(
      githubToken: 'ghp_test',
      slackBotToken: 'xoxb-test',
      slackChannelId: 'C0000000000',
      slackAlertChannelId: 'C1111111111',
      includeOwners: includeOwners,
      excludeOwners: excludeOwners,
      excludeLabels: excludeLabels,
    ),
    get: http.get,
    send: http.send,
    post: http.post,
    now: DateTime.parse('2026-12-14T08:00:00.250Z'),
    log: logs.add,
  );

  List<Map<String, Object?>> attachments(Map<String, Object?> post) =>
      (post['attachments'] as List<Object?>).cast<Map<String, Object?>>();

  /// PR 本体の応答。
  Map<String, Object?> pull(
    int number, {
    String sha = 'abc123',
    List<String> labels = const [],
    int comments = 0,
  }) => {
    'html_url': 'https://github.com/acme/app/pull/$number',
    'body': 'body of $number',
    'user': {
      'login': 'alice',
      'avatar_url': 'https://avatars.example/alice',
      'html_url': 'https://github.com/alice',
    },
    'comments': comments,
    'review_comments': 0,
    'labels': [
      for (final name in labels) {'name': name},
    ],
    'head': {'sha': sha},
  };

  /// [sha] のチェックの結果を登録する。
  void checks(String sha, {String conclusion = 'success'}) {
    resources['/repos/acme/app/commits/$sha/check-runs'] = {
      'check_runs': [
        {'status': 'completed', 'conclusion': conclusion},
      ],
    };
    resources['/repos/acme/app/commits/$sha/status'] = {
      'state': 'pending',
      'total_count': 0,
    };
  }

  setUp(() {
    logs = [];
    unread = [];
    resources = {};
    http = FakeHttp()
      ..onGet = (url) {
        if (url.path == '/notifications') {
          final page = int.parse(url.queryParameters['page']!);
          final start = (page - 1) * NotificationApi.perPage;
          return jsonResponse(
            unread.skip(start).take(NotificationApi.perPage).toList(),
          );
        }
        final body = resources[url.path];
        return body == null
            ? const HttpResponse(status: 404, body: '{}')
            : jsonResponse(body);
      };
  });

  group('forwardNotifications', () {
    test('未読通知が無ければ、投稿も既読化もしない', () async {
      await run();

      expect(http.requests, ['GET /notifications']);
      expect(logs, isEmpty);
    });

    test('実行の時刻より前の未読通知を、秒までの時刻で指定して読む', () async {
      await run();

      expect(http.gets.single.queryParameters, {
        'per_page': '50',
        'page': '1',
        'before': '2026-12-14T08:00:00Z',
      });
      expect(http.getHeaders.single['Authorization'], 'Bearer ghp_test');
    });

    test('通知を投稿し、そのリポジトリの通知を既読にする', () async {
      unread = [notificationItem(1, comment: 10)];
      resources['/repos/acme/app/issues/comments/10'] = {
        'body': 'looks good',
        'html_url': 'https://github.com/acme/app/pull/1#issuecomment-10',
        'user': {
          'login': 'alice',
          'avatar_url': 'https://avatars.example/alice',
          'html_url': 'https://github.com/alice',
        },
      };

      await run();

      expect(http.posts.single, {
        'channel': 'C0000000000',
        'attachments': [
          {
            'fallback': '[PullRequest] ウォッチ中のリポジトリで動きがありました',
            'author_name': 'alice',
            'author_icon': 'https://avatars.example/alice',
            'author_link': 'https://github.com/alice',
            'pretext': '[PullRequest] ウォッチ中のリポジトリで動きがありました',
            'color': '#F6CEE3',
            'title': 'acme/app#1 subject 1',
            'title_link': 'https://github.com/acme/app/pull/1#issuecomment-10',
            'text': 'looks good',
            'footer': 'acme/app',
            'footer_icon': 'https://avatars.example/acme',
            'mrkdwn_in': ['pretext'],
          },
        ],
      });
      final (url, body) = http.puts.single;
      expect('$url', '$apiBase/repos/acme/app/notifications');
      expect(body, {'last_read_at': '2026-12-14T08:00:00Z'});
      expect(
        logs.single,
        'notifications: unread=1 targets=1 posted=1 requests=4',
      );
    });

    test('更新時刻の古い順に投稿する', () async {
      unread = [
        notificationItem(2, type: 'Issue', updatedAt: '2026-12-14T07:59:00Z'),
        notificationItem(1, type: 'Issue', updatedAt: '2026-12-14T07:58:00Z'),
      ];

      await run();

      expect(attachments(http.posts.single).map((a) => a['title']), [
        'acme/app#1 subject 1',
        'acme/app#2 subject 2',
      ]);
    });

    test('対象外の owner の通知は投稿せず、既読にもしない', () async {
      unread = [
        notificationItem(1, repo: 'acme/app', type: 'Issue'),
        notificationItem(2, repo: 'me/dotfiles', type: 'Issue'),
        notificationItem(3, repo: 'Acme/tools', type: 'Issue'),
      ];

      await run(includeOwners: {'acme'});

      expect(attachments(http.posts.single).map((a) => a['footer']), [
        'acme/app',
        'Acme/tools',
      ]);
      expect(http.puts.map((put) => put.$1.path), [
        '/repos/acme/app/notifications',
        '/repos/Acme/tools/notifications',
      ]);
    });

    test('対象の owner の通知が無ければ、何も送らずに件数だけログに残す', () async {
      unread = [notificationItem(1, repo: 'me/dotfiles', type: 'Issue')];

      await run(excludeOwners: {'me'});

      expect(http.requests, ['GET /notifications']);
      expect(logs, ['notifications: unread=1 targets=0']);
    });

    test('コメントの無い PR は、PR 本体を本文にする', () async {
      unread = [notificationItem(1)];
      resources['/repos/acme/app/pulls/1'] = pull(1);

      await run();

      final attachment = attachments(http.posts.single).single;
      expect(attachment['text'], 'body of 1');
      expect(attachment['title_link'], 'https://github.com/acme/app/pull/1');
    });

    test('本文を取得できなくても、その旨を本文にして投稿する', () async {
      unread = [notificationItem(1)];

      await run();

      final attachment = attachments(http.posts.single).single;
      expect(attachment['text'], detailFetchFailed);
      expect(attachment['title_link'], 'https://github.com/acme/app');
      expect(http.puts, hasLength(1));
    });

    test('GitHub の API 以外の URL にはトークンを送らない', () async {
      unread = [
        {
          ...notificationItem(1),
          'subject': {
            'type': 'Issue',
            'title': 'subject 1',
            'url': 'https://example.com/repos/acme/app/issues/1',
            'latest_comment_url': 'https://example.com/steal',
          },
        },
      ];

      await run();

      expect(http.gets.map((url) => url.host).toSet(), {'api.github.com'});
      expect(attachments(http.posts.single).single['text'], detailFetchFailed);
    });

    test('長い本文は切り詰める', () async {
      unread = [notificationItem(1, comment: 10)];
      resources['/repos/acme/app/issues/comments/10'] = {'body': 'あ' * 501};

      await run();

      expect(
        attachments(http.posts.single).single['text'],
        '${'あ' * bodyLimit}…',
      );
    });
  });

  group('メンション', () {
    test('自分宛ての通知には、チャンネル全体へのメンションを付ける', () async {
      unread = [notificationItem(1, type: 'Issue', reason: 'mention')];

      await run();

      final attachment = attachments(http.posts.single).single;
      expect(attachment['pretext'], '<!channel> [Issue] メンションされました');
      expect(attachment['fallback'], '[Issue] メンションされました');
    });

    test('チェックが通っている PR にはメンションを付ける', () async {
      unread = [notificationItem(1, reason: 'review_requested')];
      resources['/repos/acme/app/pulls/1'] = pull(1);
      checks('abc123');

      await run();

      expect(
        attachments(http.posts.single).single['pretext'],
        '<!channel> [PullRequest] レビューを依頼されました',
      );
      // PR 本体は本文として読んでいるので、head の SHA のために読み直さない。
      expect(http.requests, [
        'GET /notifications',
        'GET /repos/acme/app/pulls/1',
        'GET /repos/acme/app/commits/abc123/check-runs',
        'GET /repos/acme/app/commits/abc123/status',
        'POST /api/chat.postMessage',
        'PUT /repos/acme/app/notifications',
      ]);
    });

    test('チェックが失敗している PR にはメンションを付けない', () async {
      unread = [notificationItem(1, reason: 'review_requested')];
      resources['/repos/acme/app/pulls/1'] = pull(1);
      checks('abc123', conclusion: 'failure');

      await run();

      expect(
        attachments(http.posts.single).single['pretext'],
        '[PullRequest] レビューを依頼されました',
      );
    });

    test('コメントの付いた PR は、PR を読んでからチェックを調べる', () async {
      unread = [notificationItem(1, reason: 'mention', comment: 10)];
      resources['/repos/acme/app/issues/comments/10'] = {'body': 'ping'};
      resources['/repos/acme/app/pulls/1'] = pull(1, sha: 'def456');
      checks('def456', conclusion: 'failure');

      await run();

      expect(
        attachments(http.posts.single).single['pretext'],
        '[PullRequest] メンションされました',
      );
      expect(http.requests, contains('GET /repos/acme/app/pulls/1'));
    });

    test('チェックを取得できなければメンションを付ける', () async {
      unread = [notificationItem(1, reason: 'review_requested', comment: 10)];
      resources['/repos/acme/app/issues/comments/10'] = {'body': 'ping'};

      await run();

      expect(
        attachments(http.posts.single).single['pretext'],
        startsWith('<!channel> '),
      );
    });

    test('自分宛てでない reason の通知では、チェックもラベルも調べない', () async {
      unread = [notificationItem(1, reason: 'subscribed', comment: 10)];
      resources['/repos/acme/app/issues/comments/10'] = {'body': 'fyi'};

      await run(excludeLabels: {'automerge'});

      expect(http.requests, [
        'GET /notifications',
        'GET /repos/acme/app/issues/comments/10',
        'POST /api/chat.postMessage',
        'PUT /repos/acme/app/notifications',
      ]);
    });

    test('除外するラベルの付いた PR にはメンションを付けない', () async {
      unread = [notificationItem(1, reason: 'review_requested')];
      resources['/repos/acme/app/pulls/1'] = pull(1, labels: ['AutoMerge']);
      checks('abc123');

      await run(excludeLabels: {'automerge'});

      expect(
        attachments(http.posts.single).single['pretext'],
        '[PullRequest] レビューを依頼されました',
      );
      // 自分宛てでなくなるので、チェックは調べない。
      expect(http.requests, [
        'GET /notifications',
        'GET /repos/acme/app/pulls/1',
        'POST /api/chat.postMessage',
        'PUT /repos/acme/app/notifications',
      ]);
    });

    test('コメントの付いた通知では、ラベルを subject から読む', () async {
      unread = [
        notificationItem(1, type: 'Issue', reason: 'mention', comment: 10),
      ];
      resources['/repos/acme/app/issues/comments/10'] = {'body': 'ping'};
      resources['/repos/acme/app/issues/1'] = {
        'labels': [
          {'name': 'automerge'},
        ],
      };

      await run(excludeLabels: {'automerge'});

      expect(
        attachments(http.posts.single).single['pretext'],
        '[Issue] メンションされました',
      );
      expect(http.requests, contains('GET /repos/acme/app/issues/1'));
    });
  });

  group('投稿の分割と既読化', () {
    test('自分宛ての通知とそれ以外を別の投稿に分け、投稿のたびに既読にする', () async {
      unread = [
        notificationItem(
          1,
          type: 'Issue',
          repo: 'acme/app',
          updatedAt: '2026-12-14T07:51:00Z',
        ),
        notificationItem(
          2,
          type: 'Issue',
          repo: 'acme/tools',
          updatedAt: '2026-12-14T07:52:00Z',
        ),
        notificationItem(
          3,
          type: 'Issue',
          reason: 'mention',
          repo: 'acme/app',
          updatedAt: '2026-12-14T07:53:00Z',
        ),
        notificationItem(
          4,
          type: 'Issue',
          repo: 'acme/app',
          updatedAt: '2026-12-14T07:54:00Z',
        ),
      ];

      await run();

      expect(http.posts.map((post) => attachments(post).length), [2, 1, 1]);
      expect(
        http.requests.where((request) => !request.startsWith('GET')).toList(),
        [
          'POST /api/chat.postMessage',
          'PUT /repos/acme/app/notifications',
          'PUT /repos/acme/tools/notifications',
          'POST /api/chat.postMessage',
          'PUT /repos/acme/app/notifications',
          'POST /api/chat.postMessage',
          'PUT /repos/acme/app/notifications',
        ],
      );
      // 未投稿の通知が残る間は、その先頭の更新時刻までを既読にする。
      expect(http.puts.map((put) => put.$2['last_read_at']), [
        '2026-12-14T07:53:00Z',
        '2026-12-14T07:53:00Z',
        '2026-12-14T07:54:00Z',
        '2026-12-14T08:00:00Z',
      ]);
    });

    test('投稿に失敗したら、既読にせず例外にする', () async {
      unread = [notificationItem(1, type: 'Issue')];
      http.onPost = (url, body) =>
          jsonResponse({'ok': false, 'error': 'channel_not_found'});

      await expectLater(run(), throwsA(isA<SlackApiException>()));

      expect(http.puts, isEmpty);
    });

    test('既読にできなかったら、あとの投稿に進まず例外にする', () async {
      unread = [
        notificationItem(1, type: 'Issue', updatedAt: '2026-12-14T07:51:00Z'),
        notificationItem(
          2,
          type: 'Issue',
          reason: 'mention',
          updatedAt: '2026-12-14T07:52:00Z',
        ),
      ];
      http.onPut = (url, body) => const HttpResponse(status: 500);

      await expectLater(run(), throwsA(isA<GithubApiException>()));

      expect(http.posts, hasLength(1));
    });

    test('リクエストの上限に収まる件数だけを処理し、残りは未読のまま残す', () async {
      // リポジトリがすべて違うので、通知 1 件につき既読化が 1 件要る。
      unread = [
        for (var i = 0; i < 60; i++)
          {
            ...notificationItem(i, repo: 'acme/repo$i'),
            'updated_at': '2026-12-14T07:${'$i'.padLeft(2, '0')}:00Z',
            'subject': {'type': 'CheckSuite', 'title': 'ci $i'},
          },
      ];

      await run();

      final posted = attachments(http.posts.single).length;
      expect(posted, inExclusiveRange(10, 60));
      expect(http.requests.length, lessThanOrEqualTo(subrequestLimit));
      expect(http.puts, hasLength(posted));
      // 未投稿の先頭の更新時刻までを既読にする。
      expect(http.puts.map((put) => put.$2['last_read_at']).toSet(), {
        unread[posted]['updated_at'],
      });
      expect(logs.single, contains('targets=60 posted=$posted'));
    });

    test('同じ秒の通知の途中で打ち切っても、投稿した通知はスレッド単位で既読にする', () async {
      // 1 件だけ古く、残りはすべて同じ秒に更新されている。
      unread = [
        {
          ...notificationItem(0),
          'updated_at': '2026-12-14T07:00:00Z',
          'subject': {'type': 'CheckSuite', 'title': 'ci 0'},
        },
        for (var i = 1; i < 40; i++)
          {
            ...notificationItem(i),
            'updated_at': '2026-12-14T07:30:00Z',
            'subject': {'type': 'CheckSuite', 'title': 'ci $i'},
          },
      ];

      await run();

      final posted = attachments(http.posts.single).length;
      expect(posted, inExclusiveRange(10, 40));
      // 境より前の通知はリポジトリ単位で、境と同じ秒の通知はスレッド単位で既読にする。
      expect(http.puts.single.$2, {'last_read_at': '2026-12-14T07:30:00Z'});
      expect(http.patches.map((url) => url.path), [
        for (var i = 1; i < posted; i++) '/notifications/threads/$i',
      ]);
      expect(http.requests.length, lessThanOrEqualTo(subrequestLimit));
    });

    test('Slack への再送が続いても、既読化とアラートの分のリクエストを残す', () async {
      // 自分宛てかどうかが交互に変わるので、通知 1 件が 1 つの投稿になる。
      unread = [
        for (var i = 0; i < 30; i++)
          {
            ...notificationItem(i, reason: i.isEven ? 'mention' : 'subscribed'),
            'updated_at': '2026-12-14T07:${'$i'.padLeft(2, '0')}:00Z',
            'subject': {'type': 'CheckSuite', 'title': 'ci $i'},
          },
      ];
      // どの投稿も、1 回目は 429 で 2 回目に成功する。
      var attempts = 0;
      http.onPost = (url, body) {
        attempts++;
        return attempts.isOdd
            ? const HttpResponse(status: 429, headers: {'retry-after': '0'})
            : jsonResponse({'ok': true});
      };

      // 再送の途中で枠が尽きれば例外になり、投稿の合間で尽きれば残りを次に回す。
      try {
        await run();
      } on RequestBudgetException {
        // どちらの終わり方でも、下の性質が成り立つ。
      }

      // アラートの 1 件を残している。
      expect(http.requests.length, lessThan(subrequestLimit));
      // 成功した投稿は、すべて既読にできている。
      final succeeded = http.posts.length ~/ 2;
      expect(succeeded, greaterThan(5));
      expect(http.puts, hasLength(succeeded));
    });

    test('自分宛ての PR が続いても、リクエストの上限を超えない', () async {
      unread = [
        for (var i = 1; i <= 20; i++)
          notificationItem(i, reason: 'review_requested', comment: i),
      ];
      for (var i = 1; i <= 20; i++) {
        resources['/repos/acme/app/issues/comments/$i'] = {'body': 'c$i'};
        resources['/repos/acme/app/pulls/$i'] = pull(i);
      }
      checks('abc123');

      await run(excludeLabels: {'automerge'});

      expect(
        http.requests.length,
        lessThanOrEqualTo(subrequestLimit - subrequestReserve),
      );
      expect(attachments(http.posts.single).length, inInclusiveRange(1, 19));
    });
  });

  group('通知の取得', () {
    test('2 ページ目以降も読む', () async {
      unread = [
        for (var i = 0; i < NotificationApi.perPage + 1; i++)
          {
            ...notificationItem(i, type: 'Issue'),
            'subject': {'type': 'CheckSuite', 'title': 'ci $i'},
          },
      ];

      await run();

      // 2 ページ以上あるときは、読み落としが無いかをもう 1 度読んで確かめる。
      expect(http.gets.map((url) => url.queryParameters['page']).take(4), [
        '1',
        '2',
        '1',
        '2',
      ]);
      expect(logs.single, contains('unread=51'));
    });

    test('ページを読む間に通知が詰まって読み落としたら、何もせずに次の実行に任せる', () async {
      final items = [
        for (var i = 0; i < NotificationApi.perPage + 1; i++)
          {
            ...notificationItem(i, type: 'Issue'),
            'subject': {'type': 'CheckSuite', 'title': 'ci $i'},
          },
      ];
      // 1 ページ目を読んだあとに、その中の 1 件が更新されて対象から外れる。
      // 51 件目が 1 ページ目に詰まり、2 ページ目は空になる。
      var calls = 0;
      http.onGet = (url) {
        calls++;
        final current = calls == 1 ? items : items.sublist(1);
        final page = int.parse(url.queryParameters['page']!);
        final start = (page - 1) * NotificationApi.perPage;
        return jsonResponse(
          current.skip(start).take(NotificationApi.perPage).toList(),
        );
      };

      await run();

      expect(http.posts, isEmpty);
      expect(http.puts, isEmpty);
      expect(logs, ['notifications: list changed while paging, skip']);
    });

    for (final status in [401, 502]) {
      test('HTTP $status なら、何もせずに次の実行に任せる', () async {
        http.onGet = (url) => HttpResponse(status: status, body: '{}');

        await run();

        expect(http.requests, ['GET /notifications']);
        expect(logs, ['notifications: list returned HTTP $status, skip']);
      });
    }

    test('HTTP 403 なら例外にする', () async {
      http.onGet = (url) => const HttpResponse(status: 403, body: '{}');

      await expectLater(run(), throwsA(isA<GithubApiException>()));
    });

    test('ページ数の上限まで読んでも続きがあれば、既読にせず例外にする', () async {
      http.onGet = (url) => jsonResponse([
        for (var i = 0; i < NotificationApi.perPage; i++)
          notificationItem(i, type: 'Issue'),
      ]);

      await expectLater(run(), throwsA(isA<GithubApiException>()));

      expect(http.gets, hasLength(NotificationApi.maxPages));
      expect(http.posts, isEmpty);
      expect(http.puts, isEmpty);
    });

    test('更新時刻の無い通知が混ざっていたら例外にする', () async {
      unread = [
        {...notificationItem(1), 'updated_at': null},
      ];

      await expectLater(run(), throwsA(isA<GithubApiException>()));
    });
  });
}
