import 'package:github_notifications_slack_worker/manual.dart';
import 'package:test/test.dart';

const token = 'test-token';

ManualRequest request({
  String method = 'POST',
  String url = 'https://worker.example/run?cron=*+*+*+*+*',
  String? authorization = 'Bearer $token',
}) => ManualRequest(
  method: method,
  url: Uri.parse(url),
  authorization: authorization,
);

void main() {
  group('handleManualRun', () {
    late List<String> runs;
    late List<String> logs;

    Future<ManualResponse> handle(
      ManualRequest request, {
      String? token = token,
      Future<void> Function(String cron)? run,
    }) => handleManualRun(
      request,
      token: token,
      run: run ?? (cron) async => runs.add(cron),
      log: logs.add,
    );

    setUp(() {
      runs = [];
      logs = [];
    });

    test('トークンが一致する POST なら、指定された cron 式で実行する', () async {
      final res = await handle(request());

      expect(res.status, 200);
      expect(runs, ['* * * * *']);
    });

    test('トークンが未登録なら、正しい形のリクエストでも 404 にする', () async {
      for (final unset in [null, '']) {
        final res = await handle(
          request(authorization: 'Bearer '),
          token: unset,
        );

        expect(res.status, 404);
      }
      expect(runs, isEmpty);
    });

    test('Authorization が無ければ 401 にする', () async {
      final res = await handle(request(authorization: null));

      expect(res.status, 401);
      expect(res.headers, {'WWW-Authenticate': 'Bearer'});
      expect(runs, isEmpty);
    });

    test('トークンが一致しなければ 401 にする', () async {
      for (final authorization in [
        'Bearer wrong-token',
        'Bearer $token-suffix',
        'Bearer ',
        'Basic $token',
        token,
      ]) {
        final res = await handle(request(authorization: authorization));

        expect(res.status, 401, reason: authorization);
      }
      expect(runs, isEmpty);
    });

    test('トークンが無ければ、パスやメソッドが違っても 401 にする', () async {
      final res = await handle(
        request(
          method: 'GET',
          url: 'https://worker.example/',
          authorization: null,
        ),
      );

      expect(res.status, 401);
    });

    test('パスが /run でなければ 404 にする', () async {
      for (final url in [
        'https://worker.example/?cron=*+*+*+*+*',
        'https://worker.example/run/?cron=*+*+*+*+*',
        'https://worker.example/other?cron=*+*+*+*+*',
      ]) {
        final res = await handle(request(url: url));

        expect(res.status, 404, reason: url);
      }
      expect(runs, isEmpty);
    });

    test('POST 以外は 405 にする', () async {
      for (final method in ['GET', 'HEAD', 'PUT', 'DELETE', 'OPTIONS']) {
        final res = await handle(request(method: method));

        expect(res.status, 405, reason: method);
        expect(res.headers, {'Allow': 'POST'});
      }
      expect(runs, isEmpty);
    });

    test('cron が無ければ 400 にする', () async {
      for (final url in [
        'https://worker.example/run',
        'https://worker.example/run?cron=',
      ]) {
        final res = await handle(request(url: url));

        expect(res.status, 400, reason: url);
      }
      expect(runs, isEmpty);
    });

    test('実行が例外を投げたら 500 にし、内容は応答に載せずログに出す', () async {
      final res = await handle(
        request(),
        run: (_) async => throw StateError('secret detail'),
      );

      expect(res.status, 500);
      expect(res.body, isNot(contains('secret detail')));
      expect(logs.single, contains('secret detail'));
    });
  });

  group('constantTimeEquals', () {
    test('等しい文字列だけを等しいと判定する', () {
      expect(constantTimeEquals('abc', 'abc'), isTrue);
      expect(constantTimeEquals('', ''), isTrue);
      expect(constantTimeEquals('abc', 'abd'), isFalse);
      expect(constantTimeEquals('abc', 'abcd'), isFalse);
      expect(constantTimeEquals('abcd', 'abc'), isFalse);
      expect(constantTimeEquals('abc', ''), isFalse);
      expect(constantTimeEquals('あ', 'い'), isFalse);
    });
  });
}
