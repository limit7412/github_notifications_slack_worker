/// 未読通知の文面。
library;

import 'api.dart';
import 'models.dart';

/// 本文として載せる文字数の上限。
///
/// 全文はリンク先で読む前提で、長い本文がチャンネルに流れるのを防ぐ。
const bodyLimit = 500;

/// メンションするときに見出しの先頭に付ける、チャンネル全体への呼びかけ。
const channelMention = '<!channel>';

/// 通知 1 件の文面。Slack の attachment 1 つにあたる。
class NotificationMessage {
  const NotificationMessage({
    this.mention = false,
    this.important = false,
    this.authorName,
    this.authorIcon,
    this.authorLink,
    required this.pretext,
    this.color,
    this.title,
    this.titleLink,
    this.text,
    this.footer,
    this.footerIcon,
  });

  /// チャンネル全体へのメンションを付けるか。
  final bool mention;

  /// 自分宛ての通知か。投稿を区切る位置を決めるのに使う。
  ///
  /// [mention] とは別に持つ。[mention] は CI が通っていない PR で偽になるが、
  /// そのときも通知の重要さは変わらない。同じ値にすると、CI が通っていない
  /// レビュー依頼が、自分宛てでない通知と同じ投稿に混ざる。
  final bool important;

  final String? authorName;
  final String? authorIcon;
  final String? authorLink;
  final String pretext;
  final String? color;
  final String? title;
  final String? titleLink;
  final String? text;
  final String? footer;
  final String? footerIcon;

  /// Slack の attachment にする。値の無い項目は入れない。
  Map<String, Object?> toAttachment() => {
    'fallback': pretext,
    'author_name': ?authorName,
    'author_icon': ?authorIcon,
    'author_link': ?authorLink,
    'pretext': mention ? '$channelMention $pretext' : pretext,
    'color': ?color,
    'title': ?title,
    'title_link': ?titleLink,
    'text': ?text,
    'footer': ?footer,
    'footer_icon': ?footerIcon,
    // 見出しのメンションを、Slack に確実に解釈させる。
    'mrkdwn_in': ['pretext'],
  };
}

/// 通知から文面を組み立てる。
class MessageBuilder {
  const MessageBuilder({required this._api, this._excludeLabels = const {}});

  final NotificationApi _api;

  /// メンションの対象から外すラベル名。小文字に揃えてある。
  final Set<String> _excludeLabels;

  /// [notification] の文面を組み立てるのに送るリクエストの数の上限を返す。
  ///
  /// 実際に送る数はこれより少ないことがある。本文として subject 本体を
  /// 取得した通知では、その応答からラベルと head の SHA を読むためである。
  int maxRequests(Notification notification) {
    var count = notification.subject.commentUrl.isEmpty ? 0 : 1;
    if (notification.hasMentionReason) {
      if (_fetchesLabels(notification)) count += 1;
      // PR、check runs、commit status の 3 件。
      if (notification.isChecksGated) count += 3;
    }
    return count;
  }

  Future<NotificationMessage> build(Notification notification) async {
    final subject = notification.subject;
    final detailUrl = subject.commentUrl;
    final detail = await _api.findDetail(detailUrl);
    // コメントの無いスレッドでは、本文として subject 本体を取得している。
    final subjectDetail = detailUrl == subject.url ? detail : null;

    final addressed = await _isAddressed(notification, subjectDetail);
    return NotificationMessage(
      mention:
          addressed && await _checksAllowMention(notification, subjectDetail),
      important: addressed,
      authorName: detail.posterLogin,
      authorIcon: detail.posterAvatarUrl,
      authorLink: detail.posterUrl,
      pretext: notification.pretext(detail),
      color: subject.color,
      title: notification.displayTitle,
      titleLink: notification.link(detail),
      text: truncateBody(detail.body),
      footer: notification.repoFullName,
      footerIcon: notification.ownerAvatarUrl,
    );
  }

  bool _fetchesLabels(Notification notification) =>
      _excludeLabels.isNotEmpty && notification.subject.isLabeled;

  /// 自分宛てとして扱う通知かを返す。
  ///
  /// reason が自分宛てでも、除外するラベルの付いた PR や Issue は自分宛てに
  /// しない。自動でマージされる PR のように、人が確認しなくてよい通知で
  /// チャンネル全体を呼ばないためである。通知そのものは投稿する。
  ///
  /// ラベルを調べるのは reason が自分宛ての通知に限る。それ以外はもともと
  /// メンションしないので、調べても結果が変わらない。
  Future<bool> _isAddressed(
    Notification notification,
    Detail? subjectDetail,
  ) async {
    if (!notification.hasMentionReason) return false;
    if (!_fetchesLabels(notification)) return true;
    final labels = subjectDetail?.labels ?? await _api.findLabels(notification);
    return !labels.any(_excludeLabels.contains);
  }

  /// 自動チェックの状態から見て、メンションを付けてよいかを返す。
  ///
  /// PR は、チェックが失敗も実行中もしていないことを条件にする。
  /// 通知そのものは、チェックの状態にかかわらず投稿する。
  Future<bool> _checksAllowMention(
    Notification notification,
    Detail? subjectDetail,
  ) async {
    if (!notification.isChecksGated) return true;
    final state = await _api.findChecksState(
      notification,
      headSha: subjectDetail?.headSha,
    );
    return !state.blocksMention;
  }
}

/// 本文を [bodyLimit] 文字に切り詰める。空白だけの本文は null にする。
String? truncateBody(String? body) {
  if (body == null || body.trim().isEmpty) return null;
  final runes = body.runes;
  return runes.length > bodyLimit
      ? '${String.fromCharCodes(runes.take(bodyLimit))}…'
      : body;
}
