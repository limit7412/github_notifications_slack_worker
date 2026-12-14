/// 未レビュー PR の集計と通知。
library;

import '../config.dart';
import '../github/client.dart';
import '../holiday/holiday.dart';
import '../holiday/jst_date.dart';
import '../http.dart';
import '../slack/client.dart';
import 'message.dart';

/// 本人に関わる open な PR を、区分ごとに集める。
///
/// Lambda 版はリポジトリを列挙して PR の一覧を 1 つずつ読んでいたが、
/// ここでは Search API を使う。Workers は 1 回の実行で外部に送れるリクエストの
/// 数に上限があり、リポジトリの数だけ API を呼ぶ方式では、リポジトリが多い
/// Organization で上限を超えるためである。検索なら区分ごとに 1 回で済む。
///
/// draft の PR は、まだレビューを依頼する段階にないので検索の条件で外す。
/// [Config.excludeLabels] のラベルが付いた PR と、[Config.allowsOwner] が
/// 通さない owner の PR も外す。どれも区分に分ける前に外すので、
/// 3 つの区分すべてに適用される。
Future<AssignedPulls> collectAssignedPulls({
  required GithubClient github,
  required String login,
  required Config config,
  void Function(String message)? onWarning,
}) async {
  Future<List<Pull>> search(String qualifier) async {
    final pulls = await github.searchOpenPulls(
      'draft:false $qualifier:$login',
      onWarning: onWarning,
    );
    return _groupByRepo([
      for (final pull in pulls)
        if (config.allowsOwner(pull.owner) &&
            !pull.hasAnyLabel(config.excludeLabels))
          pull,
    ]);
  }

  final reviewer = await search('user-review-requested');
  // review-requested は、本人が個人として指名された PR と、本人の所属する
  // チームが指名された PR の両方に一致する。個人として指名された PR を引いた
  // 残りが、チームだけが指名された PR である。
  final direct = {for (final pull in reviewer) pull.url};
  final teamReviewer = [
    for (final pull in await search('review-requested'))
      if (!direct.contains(pull.url)) pull,
  ];
  final assign = await search('assignee');

  return AssignedPulls(
    reviewer: reviewer,
    teamReviewer: teamReviewer,
    assign: assign,
  );
}

/// 同じリポジトリの PR が続くように並べ替える。
///
/// リポジトリの順は、そのリポジトリの PR が最初に現れた順にする。
/// リポジトリの中での順は変えない。
List<Pull> _groupByRepo(List<Pull> pulls) {
  final byRepo = <String, List<Pull>>{};
  for (final pull in pulls) {
    byRepo.putIfAbsent(pull.repo, () => []).add(pull);
  }
  return [for (final group in byRepo.values) ...group];
}

/// 未レビュー PR を集計し、通知用のチャンネルに投稿する。
///
/// [now] は実行の時刻で、休日の判定に使う。
Future<void> notifyNoReview({
  required Config config,
  required HttpGet get,
  required SlackClient slack,
  required DateTime now,
  required void Function(String message) log,
}) async {
  final github = GithubClient(token: config.githubToken, get: get);
  void warn(String message) => log('[warn] $message');

  // 省略できる設定が読めているかを、値を出さずに件数で確かめられるようにする。
  // owner の設定が読めていないと、絞り込みが黙って外れるためである。
  log(
    'no_review: config include_owners=${config.includeOwners.length} '
    'exclude_owners=${config.excludeOwners.length} '
    'exclude_labels=${config.excludeLabels.length}',
  );

  final holiday = await isHoliday(
    JstDate.from(now),
    fetchDates: () => fetchHolidayDates(get),
    onWarning: warn,
  );
  final login = await github.authenticatedLogin();
  final pulls = await collectAssignedPulls(
    github: github,
    login: login,
    config: config,
    onWarning: warn,
  );
  final message = buildMessage(login: login, isHoliday: holiday, pulls: pulls);

  await slack.postMessage(config.slackChannelId, toSlackMessage(message));
  log(
    'no_review: posted reviewer=${pulls.reviewer.length} '
    'team=${pulls.teamReviewer.length} assign=${pulls.assign.length} '
    'mention=${message.mention} holiday=$holiday',
  );
}
