import 'dart:convert';

import 'package:github_notifications_slack_worker/http.dart';
import 'package:github_notifications_slack_worker/slack/client.dart';
import 'package:test/test.dart';

/// 送信された内容を記録し、用意した応答を順に返す偽の送信関数。
class FakePost {
  FakePost(this.responses);

  final List<HttpResponse> responses;
  final urls = <Uri>[];
  final headers = <Map<String, String>>[];
  final bodies = <String>[];

  Future<HttpResponse> call(
    Uri url, {
    required Map<String, String> headers,
    required String body,
  }) async {
    urls.add(url);
    this.headers.add(headers);
    bodies.add(body);
    return responses[urls.length - 1];
  }
}

const ok = HttpResponse(status: 200, body: '{"ok":true}');

HttpResponse failed(String error) =>
    HttpResponse(status: 200, body: jsonEncode({'ok': false, 'error': error}));

void main() {
  group('SlackClient.postMessage', () {
    late List<Duration> waits;

    SlackClient client(FakePost post) => SlackClient(
      token: 'xoxb-test',
      post: post.call,
      sleep: (duration) async => waits.add(duration),
    );

    setUp(() => waits = []);

    test('トークンと投稿先を付けて chat.postMessage に送る', () async {
      final post = FakePost([ok]);

      await client(post).postMessage('C0000000000', {'text': 'hello'});

      expect(post.urls, [Uri.parse('https://slack.com/api/chat.postMessage')]);
      expect(post.headers.single, {
        'Authorization': 'Bearer xoxb-test',
        'Content-Type': 'application/json; charset=utf-8',
      });
      expect(jsonDecode(post.bodies.single), {
        'text': 'hello',
        'channel': 'C0000000000',
      });
    });

    test('メッセージに channel があっても引数の投稿先で上書きする', () async {
      final post = FakePost([ok]);

      await client(
        post,
      ).postMessage('C0000000000', {'channel': 'C1111111111', 'text': 'hello'});

      expect(
        jsonDecode(post.bodies.single),
        containsPair('channel', 'C0000000000'),
      );
    });

    test('HTTP 200 でも ok が false なら例外にする', () async {
      final post = FakePost([failed('not_in_channel')]);

      await expectLater(
        client(post).postMessage('C0000000000', {'text': 'hello'}),
        throwsA(
          isA<SlackApiException>().having(
            (e) => e.message,
            'message',
            'chat.postMessage failed: not_in_channel',
          ),
        ),
      );
      expect(post.urls, hasLength(1));
      expect(waits, isEmpty);
    });

    test('例外のメッセージにトークンを含めない', () async {
      final post = FakePost([failed('invalid_auth')]);

      await expectLater(
        client(post).postMessage('C0000000000', {'text': 'hello'}),
        throwsA(
          isA<SlackApiException>().having(
            (e) => e.toString(),
            'toString()',
            isNot(contains('xoxb-test')),
          ),
        ),
      );
    });

    test('429 は Retry-After だけ待って送り直す', () async {
      final post = FakePost([
        const HttpResponse(status: 429, headers: {'retry-after': '2'}),
        ok,
      ]);

      await client(post).postMessage('C0000000000', {'text': 'hello'});

      expect(post.urls, hasLength(2));
      expect(waits, [const Duration(seconds: 2)]);
    });

    test('ok が false の ratelimited も送り直す', () async {
      final post = FakePost([failed('ratelimited'), ok]);

      await client(post).postMessage('C0000000000', {'text': 'hello'});

      expect(post.urls, hasLength(2));
      expect(waits, [const Duration(seconds: 1)]);
    });

    test('長い Retry-After は上限で打ち切る', () async {
      final post = FakePost([
        const HttpResponse(status: 429, headers: {'retry-after': '120'}),
        ok,
      ]);

      await client(post).postMessage('C0000000000', {'text': 'hello'});

      expect(waits, [SlackClient.maxRetryWait]);
    });

    test('5xx が続いたら上限の回数で例外にする', () async {
      final post = FakePost(
        List.filled(
          SlackClient.maxAttempts,
          const HttpResponse(status: 503, body: 'unavailable'),
        ),
      );

      await expectLater(
        client(post).postMessage('C0000000000', {'text': 'hello'}),
        throwsA(
          isA<SlackApiException>().having(
            (e) => e.message,
            'message',
            'chat.postMessage returned HTTP 503',
          ),
        ),
      );
      expect(post.urls, hasLength(SlackClient.maxAttempts));
      expect(waits, hasLength(SlackClient.maxAttempts - 1));
    });

    test('JSON でない本文は例外にする', () async {
      final post = FakePost([const HttpResponse(status: 200, body: 'ok')]);

      await expectLater(
        client(post).postMessage('C0000000000', {'text': 'hello'}),
        throwsA(isA<SlackApiException>()),
      );
      expect(post.urls, hasLength(1));
    });
  });
}
