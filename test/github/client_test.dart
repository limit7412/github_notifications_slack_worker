import 'package:github_notifications_slack_worker/github/client.dart';
import 'package:github_notifications_slack_worker/http.dart';
import 'package:test/test.dart';

import '../support.dart';

void main() {
  late FakeHttp http;
  late GithubClient client;

  setUp(() {
    http = FakeHttp();
    client = GithubClient(token: 'ghp_test', get: http.get);
  });

  group('Pull.fromJson', () {
    test('検索結果から通知に使う項目を取り出す', () {
      final pull = Pull.fromJson(
        searchItem(12, repo: 'acme/app', author: 'alice', labels: ['Bug']),
      );

      expect(pull.repo, 'acme/app');
      expect(pull.owner, 'acme');
      expect(pull.url, 'https://github.com/acme/app/pull/12');
      expect(pull.title, 'PR 12');
      expect(pull.authorLogin, 'alice');
      expect(pull.authorUrl, 'https://github.com/alice');
      expect(pull.labels, ['Bug']);
    });

    test('作成者が無い PR も読める', () {
      final pull = Pull.fromJson(searchItem(1, author: null));

      expect(pull.authorLogin, isNull);
      expect(pull.authorUrl, isNull);
    });

    test('ラベルは大文字小文字を区別せずに照合する', () {
      final pull = Pull.fromJson(searchItem(1, labels: [' AutoMerge ']));

      expect(pull.hasAnyLabel({'automerge'}), isTrue);
      expect(pull.hasAnyLabel({'other'}), isFalse);
      expect(pull.hasAnyLabel({}), isFalse);
    });
  });

  group('GithubClient.authenticatedLogin', () {
    test('トークンと User-Agent を付けて /user を読む', () async {
      http.onGet = (url) => jsonResponse({'login': 'me'});

      expect(await client.authenticatedLogin(), 'me');
      expect(http.gets.single.toString(), 'https://api.github.com/user');
      expect(http.getHeaders.single['Authorization'], 'Bearer ghp_test');
      expect(http.getHeaders.single['User-Agent'], isNotEmpty);
    });

    test('200 以外は本文を載せずに例外にする', () async {
      http.onGet = (url) =>
          const HttpResponse(status: 401, body: '{"message":"secret detail"}');

      await expectLater(
        client.authenticatedLogin(),
        throwsA(
          isA<GithubApiException>().having(
            (e) => e.message,
            'message',
            'authenticated user returned HTTP 401',
          ),
        ),
      );
    });
  });

  group('GithubClient.searchOpenPulls', () {
    test('open な PR に絞って検索する', () async {
      http.onGet = (url) => jsonResponse(searchResult([searchItem(1)]));

      final pulls = await client.searchOpenPulls('draft:false assignee:me');

      expect(pulls.map((p) => p.url), ['https://github.com/acme/app/pull/1']);
      final url = http.gets.single;
      expect(url.path, '/search/issues');
      expect(url.queryParameters, {
        'q': 'is:pr is:open draft:false assignee:me',
        'sort': 'created',
        'order': 'desc',
        'per_page': '100',
        'page': '1',
      });
    });

    test('件数が 1 ページに満たなくなるまで次のページを読む', () async {
      http.onGet = (url) => jsonResponse(
        searchResult([
          for (
            var i = 0;
            i < (url.queryParameters['page'] == '1' ? 100 : 3);
            i++
          )
            searchItem(i),
        ]),
      );

      final pulls = await client.searchOpenPulls('assignee:me');

      expect(pulls, hasLength(103));
      expect(http.gets.map((u) => u.queryParameters['page']), ['1', '2']);
    });

    test('上限のページまで読んでも続きがあれば警告する', () async {
      http.onGet = (url) => jsonResponse(
        searchResult([for (var i = 0; i < 100; i++) searchItem(i)]),
      );
      final warnings = <String>[];

      final pulls = await client.searchOpenPulls(
        'assignee:me',
        onWarning: warnings.add,
      );

      expect(pulls, hasLength(1000));
      expect(http.gets, hasLength(GithubClient.maxPages));
      expect(warnings.single, contains('more than 1000 pulls'));
    });

    test('結果が不完全だと伝えられたら警告する', () async {
      http.onGet = (url) =>
          jsonResponse(searchResult([searchItem(1)], incomplete: true));
      final warnings = <String>[];

      await client.searchOpenPulls('assignee:me', onWarning: warnings.add);

      expect(warnings.single, contains('incomplete results'));
    });

    test('items の無い応答は例外にする', () async {
      http.onGet = (url) => jsonResponse({'message': 'oops'});

      await expectLater(
        client.searchOpenPulls('assignee:me'),
        throwsA(isA<GithubApiException>()),
      );
    });
  });
}
