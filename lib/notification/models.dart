/// 未読通知と、その表示に使う GitHub の応答の型。
library;

/// PR の CI などの自動チェックをまとめた状態。
///
/// check runs（GitHub Actions など）と commit status（外部の CI など）の
/// 2 系統をまとめて表す。
enum ChecksState {
  /// すべて完了し、失敗が無い。
  success,

  /// 完了していないチェックがある。
  pending,

  /// 失敗したチェックがある。
  failure,

  /// チェックが 1 つも設定されていない。
  noChecks,

  /// 取得できなかった。
  unknown;

  /// 2 系統の結果を 1 つにまとめる。
  ///
  /// 厳しいほう（failure、pending、success、noChecks の順）を採る。
  /// [unknown] は情報が無いだけなので、もう片方が取得できていればそちらを採る。
  ChecksState merge(ChecksState other) {
    if (this == unknown) return other;
    if (other == unknown) return this;
    for (final state in const [failure, pending, success]) {
      if (this == state || other == state) return state;
    }
    return noChecks;
  }

  /// メンションを抑えるべき状態かを返す。
  ///
  /// 取得できなかった場合はメンションする。抑えると通知の見逃しにつながり、
  /// 余分なメンションよりも害が大きいためである。
  bool get blocksMention => this == failure || this == pending;
}

/// 未読通知の 1 件。
class Notification {
  const Notification({
    required this.id,
    required this.reason,
    required this.updatedAt,
    required this.updatedAtRaw,
    required this.subject,
    required this.repoFullName,
    this.repoHtmlUrl,
    this.ownerLogin = '',
    this.ownerAvatarUrl,
  });

  /// `GET /notifications` の応答の 1 件から作る。
  ///
  /// 並べ替えと既読化に要る項目（`id`、`updated_at`、リポジトリの名前）が
  /// 欠けた応答は [FormatException] にする。欠けたまま進めると、既読にする範囲を
  /// 決められないためである。
  factory Notification.fromJson(Map<String, Object?> json) {
    final id = json['id'];
    if (id is! String || id.isEmpty) {
      throw const FormatException('notification has no id');
    }
    final updatedAtRaw = json['updated_at'];
    final updatedAt = updatedAtRaw is String
        ? DateTime.tryParse(updatedAtRaw)
        : null;
    if (updatedAtRaw is! String || updatedAt == null) {
      throw const FormatException('notification has no valid updated_at');
    }
    final repository = json['repository'];
    final fullName = repository is Map<String, Object?>
        ? repository['full_name']
        : null;
    if (repository is! Map<String, Object?> ||
        fullName is! String ||
        fullName.isEmpty) {
      throw const FormatException('notification has no repository name');
    }
    final subject = json['subject'];
    if (subject is! Map<String, Object?>) {
      throw const FormatException('notification has no subject');
    }
    final owner = repository['owner'];
    return Notification(
      id: id,
      reason: _string(json['reason']),
      updatedAt: updatedAt.toUtc(),
      updatedAtRaw: updatedAtRaw,
      subject: Subject.fromJson(subject),
      repoFullName: fullName,
      repoHtmlUrl: _nullableString(repository['html_url']),
      ownerLogin: owner is Map<String, Object?> ? _string(owner['login']) : '',
      ownerAvatarUrl: owner is Map<String, Object?>
          ? _nullableString(owner['avatar_url'])
          : null,
    );
  }

  /// 自分宛てとして扱う reason。
  static const mentionReasons = {
    'assign',
    'author',
    'comment',
    'invitation',
    'mention',
    'team_mention',
    'review_requested',
  };

  /// reason（なぜ自分に通知されたか）ごとの文言。
  static const reasonMessages = {
    'mention': 'メンションされました',
    'team_mention': 'メンションされました',
    'review_requested': 'レビューを依頼されました',
    'assign': 'アサインされました',
    'author': '自分の PR/Issue に動きがありました',
    'comment': 'コメントがつきました',
    'state_change': '状態が変わりました',
    'subscribed': 'ウォッチ中のリポジトリで動きがありました',
    'ci_activity': 'CI の実行結果が届きました',
    'invitation': '招待が届きました',
  };

  /// 1 度きりの出来事を指す reason の、2 回目以降の文言。
  ///
  /// GitHub の reason はスレッドを購読している理由であって、出来事の種類では
  /// ない。レビューを依頼された PR は、その後のコメントや push でも同じ
  /// reason で届く。[reasonMessages] だけでは毎回「レビューを依頼されました」
  /// になるので、初回でないと判断できる通知は文言を差し替える。
  ///
  /// 何が起きたか（コメントか push か）は通知からは分からないので、
  /// 文言は「動きがありました」に留める。
  static const followupMessages = {
    'review_requested': 'レビュー依頼中の PR に動きがありました',
    'assign': '担当している PR/Issue に動きがありました',
  };

  /// [reasonMessages] に無い reason の文言。
  static const genericMessage = 'なにかあったみたいです。確認してみましょう！';

  /// 通知のスレッドの ID。
  final String id;

  /// 通知された理由。
  final String reason;

  /// 通知の更新時刻（UTC）。並べ替えに使う。
  final DateTime updatedAt;

  /// 応答に入っていたままの更新時刻。既読にする範囲の指定にそのまま使う。
  final String updatedAtRaw;

  final Subject subject;

  /// リポジトリの `owner/name`。
  final String repoFullName;

  /// リポジトリのページの URL。
  final String? repoHtmlUrl;

  /// リポジトリの owner の login。
  final String ownerLogin;

  /// リポジトリの owner のアイコンの URL。
  final String? ownerAvatarUrl;

  /// reason が自分宛てのものかを返す。
  bool get hasMentionReason => mentionReasons.contains(reason);

  /// CI などの自動チェックの状態でメンションを抑える対象かを返す。
  ///
  /// レビューできる状態にない PR でチャンネル全体を呼ばないためのもので、
  /// PR の通知はすべて対象にする。reason が mention でも例外にしない。
  /// 1 度メンションされた PR は、その後の push でも reason が mention のまま
  /// 届くためである。
  bool get isChecksGated => subject.type == Subject.pullRequest;

  /// reason に対応する文言を返す。
  ///
  /// [detail] には本文の取得で得た応答を渡す。初回の通知かどうかの判定に使う。
  String reasonMessage([Detail? detail]) {
    if (_isFollowup(detail)) {
      final followup = followupMessages[reason];
      if (followup != null) return followup;
    }
    return reasonMessages[reason] ?? genericMessage;
  }

  /// 初回ではない通知とみなせるかを返す。
  ///
  /// [Subject.isCommented] だけでは取りこぼす。`latest_comment_url` は、
  /// コメント済みのスレッドでも push やレビューが起点の通知では `subject.url`
  /// に戻ることがある。そこで、本文の表示のために取得した subject 本体の
  /// コメント数も見る。
  bool _isFollowup(Detail? detail) =>
      subject.isCommented || (detail?.isCommented ?? false);

  /// 通知の見出し。`[<type>] <reason の文言>` の形にする。
  String pretext([Detail? detail]) =>
      '[${subject.type}] ${reasonMessage(detail)}';

  /// `owner/repo#番号 タイトル` の形の表題。
  ///
  /// 番号が取れない通知（Commit など）はタイトルだけにする。
  String? get displayTitle {
    final title = subject.title;
    final number = subject.number;
    if (number == null) return title;
    final prefix = '$repoFullName#$number';
    return title == null ? prefix : '$prefix $title';
  }

  /// 対象へのリンク。
  ///
  /// [detail] の `html_url` を優先し、無ければリポジトリのページにする。
  String? link(Detail detail) => _presence(detail.htmlUrl) ?? repoHtmlUrl;
}

/// 通知の対象（PR、Issue など）。
class Subject {
  const Subject({
    required this.type,
    this.title,
    this.url = '',
    this.latestCommentUrl = '',
  });

  factory Subject.fromJson(Map<String, Object?> json) => Subject(
    type: _string(json['type']),
    title: _nullableString(json['title']),
    url: _string(json['url']),
    latestCommentUrl: _string(json['latest_comment_url']),
  );

  static const pullRequest = 'PullRequest';
  static const issue = 'Issue';
  static const commit = 'Commit';
  static const discussion = 'Discussion';
  static const release = 'Release';

  /// `subject.url` の末尾が番号として意味を持つ type。
  ///
  /// Release や CheckSuite も末尾が数値だが、ID であって番号ではない。
  static const _numberedTypes = {pullRequest, issue, discussion};

  /// `subject.url` を取得すると本文の付いた応答が返る type。
  static const _bodyTypes = {pullRequest, issue, release};

  /// ラベルが付く type。
  static const _labeledTypes = {pullRequest, issue};

  static final _digits = RegExp(r'^\d+$');

  final String type;
  final String? title;

  /// 対象の API の URL。
  final String url;

  /// 最新のコメントの API の URL。
  final String latestCommentUrl;

  /// ラベルを持つ type かを返す。
  bool get isLabeled => _labeledTypes.contains(type);

  /// attachment の色。
  String get color => switch (type) {
    pullRequest => '#F6CEE3',
    issue => '#A9D0F5',
    commit => '#f5d7a9',
    discussion => '#7fffd4',
    _ => '#D8D8D8',
  };

  /// 本文の取得に使う URL。取得するものが無ければ空文字を返す。
  ///
  /// コメントがあればその URL にする。無ければ、本文を持つ type に限って
  /// [url] にする。CI の完了通知などは本文を付けない。
  String get commentUrl {
    if (latestCommentUrl.trim().isNotEmpty) return latestCommentUrl;
    return _bodyTypes.contains(type) ? url : '';
  }

  /// スレッドにコメントが付いていると確定できるかを返す。
  ///
  /// コメントの無いスレッドでは `latest_comment_url` に `subject.url` と
  /// 同じ値が入る。偽でもコメントが無いとは限らない（[Notification.reasonMessage]）。
  bool get isCommented =>
      latestCommentUrl.trim().isNotEmpty && latestCommentUrl != url;

  /// PR、Issue、Discussion の番号。取れなければ null を返す。
  String? get number {
    if (!_numberedTypes.contains(type)) return null;
    final trimmed = url.endsWith('/') ? url.substring(0, url.length - 1) : url;
    final segment = trimmed.split('/').last;
    return _digits.hasMatch(segment) ? segment : null;
  }
}

/// 本文の取得で得た応答。
///
/// コメントの無いスレッドでは subject 本体（PR や Issue）を取得するので、
/// コメントと subject 本体の両方をこの型で受ける。
class Detail {
  const Detail({
    this.posterLogin,
    this.posterAvatarUrl,
    this.posterUrl,
    this.htmlUrl,
    this.body,
    this.comments,
    this.reviewComments,
    this.labels,
    this.headSha,
  });

  factory Detail.fromJson(Map<String, Object?> json) {
    // 投稿者は、コメントや PR では user に、Release では author に入る。
    final poster = switch ((json['user'], json['author'])) {
      (final Map<String, Object?> user, _) => user,
      (_, final Map<String, Object?> author) => author,
      _ => const <String, Object?>{},
    };
    final labels = json['labels'];
    final head = json['head'];
    return Detail(
      posterLogin: _nullableString(poster['login']),
      posterAvatarUrl: _nullableString(poster['avatar_url']),
      posterUrl: _nullableString(poster['html_url']),
      htmlUrl: _nullableString(json['html_url']),
      body: _nullableString(json['body']),
      comments: _nullableInt(json['comments']),
      reviewComments: _nullableInt(json['review_comments']),
      labels: labels is List<Object?> ? labelNames(labels) : null,
      headSha: head is Map<String, Object?>
          ? _presence(_nullableString(head['sha']))
          : null,
    );
  }

  final String? posterLogin;
  final String? posterAvatarUrl;
  final String? posterUrl;
  final String? htmlUrl;
  final String? body;

  /// 会話のコメント数。subject 本体の応答にだけ入る。
  final int? comments;

  /// レビューのコメント数。PR の応答にだけ入る。
  final int? reviewComments;

  /// ラベルの名前（小文字）。応答に `labels` が無ければ null。
  final Set<String>? labels;

  /// PR の head の SHA。PR の応答にだけ入る。
  final String? headSha;

  /// スレッドにコメントが 1 件以上あるかを返す。
  ///
  /// 件数の無い応答（コメント、取得の失敗）では false を返す。
  bool get isCommented => (comments ?? 0) + (reviewComments ?? 0) > 0;
}

/// `labels` の配列から、小文字に揃えたラベル名の集合を作る。
Set<String> labelNames(List<Object?> labels) => {
  for (final label in labels)
    if (label is Map<String, Object?>) _string(label['name']).toLowerCase(),
};

/// `GET /repos/{owner}/{repo}/commits/{ref}/check-runs` の応答をまとめる。
ChecksState checkRunsState(Map<String, Object?> json) {
  // neutral と skipped は、実行されたうえで通してよい結果である。
  const passing = {'success', 'neutral', 'skipped'};
  final runs = [
    if (json['check_runs'] case final List<Object?> items)
      for (final item in items)
        if (item is Map<String, Object?>) item,
  ];
  if (runs.isEmpty) return ChecksState.noChecks;
  if (runs.any((run) => run['status'] != 'completed')) {
    return ChecksState.pending;
  }
  return runs.every((run) => passing.contains(run['conclusion']))
      ? ChecksState.success
      : ChecksState.failure;
}

/// `GET /repos/{owner}/{repo}/commits/{ref}/status` の応答をまとめる。
ChecksState combinedStatusState(Map<String, Object?> json) {
  // status が 1 件も無いと state は pending で返るので、件数を先に見る。
  if ((_nullableInt(json['total_count']) ?? 0) == 0) {
    return ChecksState.noChecks;
  }
  return switch (json['state']) {
    'success' => ChecksState.success,
    'failure' || 'error' => ChecksState.failure,
    _ => ChecksState.pending,
  };
}

String _string(Object? value) => value is String ? value : '';

String? _nullableString(Object? value) => value is String ? value : null;

int? _nullableInt(Object? value) => value is int ? value : null;

/// 空白だけの文字列を null にする。
String? _presence(String? value) =>
    value == null || value.trim().isEmpty ? null : value;
