import 'package:github_notifications_slack_worker/config.dart';
import 'package:github_notifications_slack_worker/github/client.dart';
import 'package:github_notifications_slack_worker/no_review/usecase.dart';
import 'package:test/test.dart';

import '../support.dart';

const secrets = {
  'GITHUB_TOKEN': 'ghp_test',
  'SLACK_BOT_TOKEN': 'xoxb-test',
  'SLACK_CHANNEL_ID': 'C0000000000',
  'SLACK_ALERT_CHANNEL_ID': 'C1111111111',
};

void main() {
  group('collectAssignedPulls', () {
    late FakeHttp http;
    late Map<String, List<Map<String, Object?>>> results;

    Future<List<List<String>>> collect({
      Map<String, String> extra = const {},
    }) async {
      final pulls = await collectAssignedPulls(
        github: GithubClient(token: 'ghp_test', get: http.get),
        login: 'me',
        config: Config.fromSecrets({...secrets, ...extra}),
      );
      List<String> urls(List<Pull> pulls) => [
        for (final pull in pulls)
          pull.url.replaceFirst('https://github.com/', ''),
      ];
      return [
        urls(pulls.reviewer),
        urls(pulls.teamReviewer),
        urls(pulls.assign),
      ];
    }

    setUp(() {
      results = {};
      http = FakeHttp()
        ..onGet = (url) =>
            jsonResponse(searchResult(results[qualifierOf(url)] ?? []));
    });

    test('区分ごとに draft を除いて検索する', () async {
      await collect();

      expect(http.gets.map((u) => u.queryParameters['q']), [
        'is:pr is:open draft:false user-review-requested:me',
        'is:pr is:open draft:false review-requested:me',
        'is:pr is:open draft:false assignee:me',
      ]);
    });

    test('個人として指名された PR は、チームの区分から除く', () async {
      results = {
        'user-review-requested': [searchItem(1)],
        'review-requested': [searchItem(1), searchItem(2)],
        'assignee': [searchItem(3)],
      };

      expect(await collect(), [
        ['acme/app/pull/1'],
        ['acme/app/pull/2'],
        ['acme/app/pull/3'],
      ]);
    });

    test('除外するラベルの付いた PR を、すべての区分から外す', () async {
      final items = [
        searchItem(1, labels: ['AutoMerge']),
        searchItem(2),
      ];
      results = {
        'user-review-requested': items,
        'review-requested': [
          ...items,
          searchItem(3, labels: ['automerge']),
        ],
        'assignee': items,
      };

      expect(await collect(extra: {'EXCLUDE_LABELS': 'automerge'}), [
        ['acme/app/pull/2'],
        <String>[],
        ['acme/app/pull/2'],
      ]);
    });

    test('owner の設定が通さないリポジトリの PR を外す', () async {
      results = {
        'assignee': [
          searchItem(1, repo: 'acme/app'),
          searchItem(2, repo: 'other/tool'),
        ],
      };

      expect((await collect(extra: {'INCLUDE_OWNERS': 'Acme'})).last, [
        'acme/app/pull/1',
      ]);
      expect((await collect(extra: {'EXCLUDE_OWNERS': 'acme'})).last, [
        'other/tool/pull/2',
      ]);
    });

    test('同じリポジトリの PR を、リポジトリが最初に現れた順にまとめる', () async {
      results = {
        'assignee': [
          searchItem(5, repo: 'acme/web'),
          searchItem(4, repo: 'acme/app'),
          searchItem(3, repo: 'acme/web'),
          searchItem(2, repo: 'acme/app'),
        ],
      };

      expect((await collect()).last, [
        'acme/web/pull/5',
        'acme/web/pull/3',
        'acme/app/pull/4',
        'acme/app/pull/2',
      ]);
    });
  });
}
