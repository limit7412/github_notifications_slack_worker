import 'package:github_notifications_slack_worker/config.dart';
import 'package:test/test.dart';

const required = {
  'GITHUB_TOKEN': 'ghp_test',
  'SLACK_BOT_TOKEN': 'xoxb-test',
  'SLACK_CHANNEL_ID': 'C0000000000',
  'SLACK_ALERT_CHANNEL_ID': 'C1111111111',
};

void main() {
  group('Config.fromSecrets', () {
    test('必須の Secret を読み、省略できるものは空にする', () {
      final config = Config.fromSecrets(required);

      expect(config.githubToken, 'ghp_test');
      expect(config.slackChannelId, 'C0000000000');
      expect(config.slackAlertChannelId, 'C1111111111');
      expect(config.excludeLabels, isEmpty);
      expect(config.includeOwners, isEmpty);
      expect(config.excludeOwners, isEmpty);
    });

    test('欠けている必須の Secret をすべて挙げて例外にする', () {
      final secrets = {...required, 'SLACK_BOT_TOKEN': ' '}
        ..remove('GITHUB_TOKEN');

      expect(
        () => Config.fromSecrets(secrets),
        throwsA(
          isA<ConfigException>().having(
            (e) => e.message,
            'message',
            'missing secrets: GITHUB_TOKEN, SLACK_BOT_TOKEN',
          ),
        ),
      );
    });

    test('カンマ区切りの設定を小文字の集合にする', () {
      final config = Config.fromSecrets({
        ...required,
        'EXCLUDE_LABELS': ' AutoMerge, dependencies ,,',
        'INCLUDE_OWNERS': 'Acme',
        'EXCLUDE_OWNERS': '',
      });

      expect(config.excludeLabels, {'automerge', 'dependencies'});
      expect(config.includeOwners, {'acme'});
      expect(config.excludeOwners, isEmpty);
    });
  });

  group('Config.allowsOwner', () {
    Config config({String? include, String? exclude}) => Config.fromSecrets({
      ...required,
      'INCLUDE_OWNERS': ?include,
      'EXCLUDE_OWNERS': ?exclude,
    });

    test('どちらも未設定なら、すべての owner を通す', () {
      expect(config().allowsOwner('acme'), isTrue);
    });

    test('INCLUDE_OWNERS があれば、書いた owner だけを通す', () {
      final c = config(include: 'acme');

      expect(c.allowsOwner('Acme'), isTrue);
      expect(c.allowsOwner('other'), isFalse);
    });

    test('EXCLUDE_OWNERS に書いた owner は通さない', () {
      final c = config(exclude: 'acme');

      expect(c.allowsOwner('acme'), isFalse);
      expect(c.allowsOwner('other'), isTrue);
    });

    test('両方に書いた owner は除外が優先される', () {
      final c = config(include: 'acme,other', exclude: 'acme');

      expect(c.allowsOwner('acme'), isFalse);
      expect(c.allowsOwner('other'), isTrue);
    });
  });
}
