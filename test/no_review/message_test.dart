import 'package:github_notifications_slack_worker/github/client.dart';
import 'package:github_notifications_slack_worker/no_review/message.dart';
import 'package:test/test.dart';

import '../support.dart';

Pull pull(int number, {String? author = 'alice', String? title}) =>
    Pull.fromJson(searchItem(number, author: author, title: title));

void main() {
  group('hasReviewRequest', () {
    test('他人の PR へのレビュー依頼があれば true', () {
      expect(
        hasReviewRequest('me', AssignedPulls(reviewer: [pull(1)])),
        isTrue,
      );
      expect(
        hasReviewRequest('me', AssignedPulls(teamReviewer: [pull(1)])),
        isTrue,
      );
    });

    test('チーム宛ての依頼が自分の PR だけなら false', () {
      expect(
        hasReviewRequest(
          'me',
          AssignedPulls(teamReviewer: [pull(1, author: 'me')]),
        ),
        isFalse,
      );
    });

    test('assign だけなら false', () {
      expect(hasReviewRequest('me', AssignedPulls(assign: [pull(1)])), isFalse);
    });

    test('作成者が分からない PR は他人のものとみなす', () {
      expect(
        hasReviewRequest(
          'me',
          AssignedPulls(reviewer: [pull(1, author: null)]),
        ),
        isTrue,
      );
    });
  });

  group('buildMessage', () {
    Message build(AssignedPulls pulls, {bool isHoliday = false}) =>
        buildMessage(login: 'me', isHoliday: isHoliday, pulls: pulls);

    test('PR が 1 件も無ければ、本文だけでメンションも区分も付けない', () {
      final message = build(const AssignedPulls());

      expect(message.mention, isFalse);
      expect(message.text, '現在アサインされているレビューはありません！');
      expect(message.sections, isEmpty);
    });

    test('他人からのレビュー依頼がある平日はメンションを付ける', () {
      final message = build(AssignedPulls(reviewer: [pull(1)]));

      expect(message.mention, isTrue);
      expect(message.text, 'レビュー依頼が残っているみたいです！至急確認しましょう！');
    });

    test('休日はレビュー依頼があってもメンションを付けない', () {
      final message = build(
        AssignedPulls(reviewer: [pull(1)]),
        isHoliday: true,
      );

      expect(message.mention, isFalse);
      expect(message.text, 'レビュー依頼が残っているみたいです！至急確認しましょう！');
    });

    test('自分の PR しか無ければメンションを付けない', () {
      final message = build(
        AssignedPulls(
          teamReviewer: [pull(1, author: 'me')],
          assign: [pull(2, author: 'me')],
        ),
      );

      expect(message.mention, isFalse);
      expect(message.text, '現在アサインされているレビューをお知らせします！');
    });

    test('区分は reviewer、reviewer(team)、assign の順で、PR が無い区分は灰色にする', () {
      final message = build(AssignedPulls(teamReviewer: [pull(1)]));

      expect(message.sections.map((s) => s.title), [
        'reviewer',
        'reviewer(team)',
        'assign',
      ]);
      expect(message.sections.map((s) => s.color), [
        SectionColor.gray,
        SectionColor.darkOrange,
        SectionColor.gray,
      ]);
    });
  });

  group('toSlackMessage', () {
    test('メンションを本文の先頭に付け、区分を attachment にする', () {
      final slack = toSlackMessage(
        Message(
          mention: true,
          text: '本文',
          sections: [
            Section(
              title: 'reviewer',
              color: SectionColor.crimson,
              pulls: [pull(1), pull(2, author: null)],
            ),
            const Section(title: 'assign', color: SectionColor.gray, pulls: []),
          ],
        ),
      );

      expect(slack, {
        'text': '<!channel> 本文',
        'attachments': [
          {
            'title': 'reviewer',
            'color': '#dc143c',
            'text':
                '[acme/app] <https://github.com/acme/app/pull/1|PR 1>'
                ' (from <https://github.com/alice|alice>)\n'
                '[acme/app] <https://github.com/acme/app/pull/2|PR 2>',
          },
          {'title': 'assign', 'color': '#d8d8d8', 'text': ''},
        ],
      });
    });

    test('区分が無ければ attachments を付けない', () {
      expect(toSlackMessage(const Message(mention: false, text: '本文')), {
        'text': '本文',
      });
    });

    test('タイトルの制御文字を実体参照に置き換える', () {
      final slack = toSlackMessage(
        Message(
          mention: false,
          text: '本文',
          sections: [
            Section(
              title: 'reviewer',
              color: SectionColor.crimson,
              pulls: [pull(1, title: 'a < b && c > d')],
            ),
          ],
        ),
      );

      final attachments = slack['attachments'] as List<Map<String, String>>;
      expect(
        attachments.single['text'],
        contains('|a &lt; b &amp;&amp; c &gt; d>'),
      );
    });
  });
}
