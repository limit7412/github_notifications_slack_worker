import 'package:github_notifications_slack_worker/app.dart';
import 'package:test/test.dart';

void main() {
  group('runScheduled', () {
    test('起動した cron 式をログに出す', () async {
      final logs = <String>[];

      await runScheduled('*/5 * * * *', log: logs.add);

      expect(logs, ['scheduled: cron=*/5 * * * *']);
    });
  });
}
