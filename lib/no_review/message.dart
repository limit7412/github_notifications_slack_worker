/// 未レビュー PR の通知の文面。
library;

import '../github/client.dart';

/// 通知の 1 区分。Slack の attachment 1 つにあたる。
class Section {
  const Section({
    required this.title,
    required this.color,
    required this.pulls,
  });

  /// 区分の名前。
  final String title;

  /// attachment の色（`#rrggbb`）。
  final String color;

  /// この区分の PR。
  final List<Pull> pulls;
}

/// 通知の全体。
class Message {
  const Message({
    required this.mention,
    required this.text,
    this.sections = const [],
  });

  /// チャンネル全体へのメンションを付けるか。
  final bool mention;

  /// 本文。
  final String text;

  /// PR の区分。通知する PR が 1 件も無ければ空である。
  final List<Section> sections;
}

/// 区分ごとの PR。
class AssignedPulls {
  const AssignedPulls({
    this.reviewer = const [],
    this.teamReviewer = const [],
    this.assign = const [],
  });

  /// 本人が個人としてレビュアーに指名されている PR。
  final List<Pull> reviewer;

  /// 本人の所属するチームがレビュアーに指名されている PR。
  final List<Pull> teamReviewer;

  /// 本人が assignee になっている PR。
  final List<Pull> assign;

  bool get isEmpty =>
      reviewer.isEmpty && teamReviewer.isEmpty && assign.isEmpty;
}

/// 区分の色。名前は CSS の色名に合わせている。
abstract final class SectionColor {
  static const crimson = '#dc143c';
  static const darkOrange = '#ff8c00';
  static const dodgerBlue = '#1e90ff';

  /// PR が無い区分に使う色。
  static const gray = '#d8d8d8';
}

/// 本人がレビューすべき依頼が残っているかを返す。
///
/// レビュアーに指名された PR のうち、本人（[login]）が作成したものは数えない。
/// 自分の PR は自分のレビューを待っていないためである。個人宛ての依頼に自分の
/// PR が入ることは GitHub の仕様上ないが、チーム宛ての依頼では、自分の PR に
/// 自分の所属するチームを指名できるので入りうる。
/// 作成者が分からない PR は他人が作成したものとみなし、メンションする側に倒す。
bool hasReviewRequest(String login, AssignedPulls pulls) => [
  ...pulls.reviewer,
  ...pulls.teamReviewer,
].any((pull) => pull.authorLogin != login);

/// 通知の文面を組み立てる。
///
/// [login] は本人の login、[isHoliday] は今日が休日かである。
Message buildMessage({
  required String login,
  required bool isHoliday,
  required AssignedPulls pulls,
}) {
  // PR が 1 件も無い日は、無いことだけを本文で伝えて区分を付けない。
  // 空の区分を 3 つ並べても、読み手に伝わる情報は増えないためである。
  if (pulls.isEmpty) {
    return const Message(mention: false, text: '現在アサインされているレビューはありません！');
  }

  final isReviewer = hasReviewRequest(login, pulls);

  // 1 件以上ある日は、PR が無い区分も名前だけを灰色で出し、
  // どの区分に PR が無いかを示す。
  Section section(String title, String color, List<Pull> pulls) => Section(
    title: title,
    color: pulls.isEmpty ? SectionColor.gray : color,
    pulls: pulls,
  );

  return Message(
    // メンションを付けるのは、他人からのレビュー依頼があり、休日でないときに限る。
    // 自分の PR しか無い日にチャンネル全体を呼ばないためである。
    mention: isReviewer && !isHoliday,
    text: isReviewer
        ? 'レビュー依頼が残っているみたいです！至急確認しましょう！'
        : '現在アサインされているレビューをお知らせします！',
    sections: [
      section('reviewer', SectionColor.crimson, pulls.reviewer),
      section('reviewer(team)', SectionColor.darkOrange, pulls.teamReviewer),
      section('assign', SectionColor.dodgerBlue, pulls.assign),
    ],
  );
}

/// [message] を `chat.postMessage` の引数にする。
///
/// 本文は `text` に、区分は legacy attachment に入れる。Slack に固有の記法
/// （`<!channel>` と `<url|text>`）は、この関数の中だけで扱う。
Map<String, Object?> toSlackMessage(Message message) => {
  'text': '${message.mention ? '<!channel> ' : ''}${message.text}',
  if (message.sections.isNotEmpty)
    'attachments': [
      for (final section in message.sections)
        {
          'title': section.title,
          'color': section.color,
          'text': section.pulls.map(_pullLine).join('\n'),
        },
    ],
};

String _pullLine(Pull pull) {
  final login = pull.authorLogin;
  final authorUrl = pull.authorUrl;
  final from = login == null
      ? ''
      : ' (from ${authorUrl == null ? _escape(login) : _link(authorUrl, login)})';
  return '[${_escape(pull.repo)}] ${_link(pull.url, pull.title)}$from';
}

String _link(String url, String text) => '<$url|${_escape(text)}>';

/// Slack が制御文字として読む 3 文字を実体参照に置き換える。
///
/// PR のタイトルに `>` や `<` があると、リンクの記法がそこで切れてしまう。
String _escape(String text) => text
    .replaceAll('&', '&amp;')
    .replaceAll('<', '&lt;')
    .replaceAll('>', '&gt;');
