import 'package:github_notifications_slack_worker/notification/models.dart';
import 'package:test/test.dart';

import '../support.dart';

Notification notification(
  int number, {
  String type = 'PullRequest',
  String reason = 'subscribed',
  int? comment,
}) => Notification.fromJson(
  notificationItem(number, type: type, reason: reason, comment: comment),
);

void main() {
  group('Notification', () {
    test('reason に対応する文言を見出しにする', () {
      expect(
        notification(1, reason: 'mention').pretext(),
        '[PullRequest] メンションされました',
      );
      expect(
        notification(1, type: 'Issue', reason: 'state_change').pretext(),
        '[Issue] 状態が変わりました',
      );
    });

    test('知らない reason は汎用の文言にする', () {
      expect(
        notification(1, reason: 'security_alert').reasonMessage(),
        Notification.genericMessage,
      );
    });

    test('コメントの付いたスレッドでは、2 回目以降の文言にする', () {
      expect(
        notification(1, reason: 'review_requested').reasonMessage(),
        'レビューを依頼されました',
      );
      expect(
        notification(
          1,
          reason: 'review_requested',
          comment: 10,
        ).reasonMessage(),
        'レビュー依頼中の PR に動きがありました',
      );
    });

    test('subject 本体にコメント数があれば、2 回目以降の文言にする', () {
      final assigned = notification(1, reason: 'assign');

      expect(
        assigned.reasonMessage(const Detail(comments: 0, reviewComments: 0)),
        'アサインされました',
      );
      expect(
        assigned.reasonMessage(const Detail(reviewComments: 2)),
        '担当している PR/Issue に動きがありました',
      );
    });

    test('2 回目以降の文言が無い reason は、コメントがあっても文言を変えない', () {
      expect(
        notification(1, reason: 'mention', comment: 10).reasonMessage(),
        'メンションされました',
      );
    });

    test('表題に owner/repo#番号 を付ける', () {
      expect(notification(12).displayTitle, 'acme/app#12 subject 12');
    });

    test('番号の無い type は、タイトルだけを表題にする', () {
      final commit = Notification.fromJson({
        ...notificationItem(1),
        'subject': {
          'type': 'Commit',
          'title': 'fix typo',
          'url': 'https://api.github.com/repos/acme/app/commits/0123abc',
        },
      });

      expect(commit.displayTitle, 'fix typo');
      expect(commit.subject.commentUrl, '');
    });

    test('Release は末尾が数値でも番号にせず、本文は subject から取得する', () {
      final release = Notification.fromJson({
        ...notificationItem(1),
        'subject': {
          'type': 'Release',
          'title': 'v1.0.0',
          'url': 'https://api.github.com/repos/acme/app/releases/123',
          'latest_comment_url': null,
        },
      });

      expect(release.displayTitle, 'v1.0.0');
      expect(
        release.subject.commentUrl,
        'https://api.github.com/repos/acme/app/releases/123',
      );
    });

    test('リンクは html_url を優先し、無ければリポジトリのページにする', () {
      final item = notification(1);

      expect(
        item.link(const Detail(htmlUrl: 'https://github.com/acme/app/pull/1')),
        'https://github.com/acme/app/pull/1',
      );
      expect(item.link(const Detail()), 'https://github.com/acme/app');
    });

    test('id、updated_at、リポジトリの名前が無い応答は FormatException にする', () {
      expect(
        () => Notification.fromJson({...notificationItem(1), 'id': null}),
        throwsFormatException,
      );
      expect(
        () => Notification.fromJson({...notificationItem(1), 'updated_at': ''}),
        throwsFormatException,
      );
      expect(
        () => Notification.fromJson({...notificationItem(1), 'repository': {}}),
        throwsFormatException,
      );
    });
  });

  group('Detail', () {
    test('Release の投稿者は author から読む', () {
      final detail = Detail.fromJson({
        'author': {'login': 'alice'},
        'body': 'notes',
      });

      expect(detail.posterLogin, 'alice');
    });

    test('labels の無い応答では labels を null にする', () {
      expect(Detail.fromJson({'body': 'x'}).labels, isNull);
      expect(
        Detail.fromJson({
          'labels': [
            {'name': 'AutoMerge'},
          ],
        }).labels,
        {'automerge'},
      );
    });
  });

  group('ChecksState', () {
    test('2 系統のうち厳しいほうを採る', () {
      expect(
        ChecksState.success.merge(ChecksState.failure),
        ChecksState.failure,
      );
      expect(
        ChecksState.pending.merge(ChecksState.success),
        ChecksState.pending,
      );
      expect(
        ChecksState.noChecks.merge(ChecksState.success),
        ChecksState.success,
      );
      expect(
        ChecksState.noChecks.merge(ChecksState.noChecks),
        ChecksState.noChecks,
      );
    });

    test('取得できなかった系統は無視する', () {
      expect(
        ChecksState.unknown.merge(ChecksState.failure),
        ChecksState.failure,
      );
      expect(
        ChecksState.success.merge(ChecksState.unknown),
        ChecksState.success,
      );
      expect(ChecksState.unknown.blocksMention, isFalse);
    });

    test('check runs をまとめる', () {
      Map<String, Object?> runs(List<(String, String?)> items) => {
        'check_runs': [
          for (final (status, conclusion) in items)
            {'status': status, 'conclusion': conclusion},
        ],
      };

      expect(checkRunsState(runs([])), ChecksState.noChecks);
      expect(
        checkRunsState(runs([('completed', 'success'), ('in_progress', null)])),
        ChecksState.pending,
      );
      expect(
        checkRunsState(
          runs([('completed', 'success'), ('completed', 'skipped')]),
        ),
        ChecksState.success,
      );
      expect(
        checkRunsState(
          runs([('completed', 'success'), ('completed', 'failure')]),
        ),
        ChecksState.failure,
      );
    });

    test('commit status をまとめる', () {
      expect(
        combinedStatusState({'state': 'pending', 'total_count': 0}),
        ChecksState.noChecks,
      );
      expect(
        combinedStatusState({'state': 'success', 'total_count': 2}),
        ChecksState.success,
      );
      expect(
        combinedStatusState({'state': 'error', 'total_count': 1}),
        ChecksState.failure,
      );
      expect(
        combinedStatusState({'state': 'pending', 'total_count': 1}),
        ChecksState.pending,
      );
    });
  });
}
