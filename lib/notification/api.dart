/// 通知の API と、通知の表示に使う API の呼び出し。
library;

import 'dart:convert';

import '../github/client.dart';
import '../http.dart';
import 'models.dart';

/// 本文を取得できなかったときに、本文の代わりに表示する文言。
const detailFetchFailed = '（本文を取得できませんでした）';

/// 通知を読み、既読にするクライアント。
class NotificationApi {
  NotificationApi({
    required this._token,
    required this._get,
    required this._put,
    required this._log,
  });

  /// `GET /notifications` の 1 ページあたりの件数。API の上限である。
  ///
  /// 上限を超える値を指定すると 50 件に丸められる。そうなると、件数が
  /// [perPage] 未満なら最後のページとみなす判定が 1 ページ目で成り立ち、
  /// 2 ページ目以降を読まないまま既読にしてしまう。
  static const perPage = 50;

  /// 未読通知を読むページ数の上限。
  ///
  /// 1 ページが外部へのリクエスト 1 件になるので、Lambda 版の 40 より
  /// 小さくしてある（`usecase.dart` の `subrequestLimit`）。
  static const maxPages = 20;

  /// チェックの状態を見るときに 1 度に読む件数。
  ///
  /// これより多いチェックのある PR は一部しか見えないが、ページを送ってまでは
  /// 読まない。
  static const checksPerPage = 100;

  static const _host = 'api.github.com';

  final String _token;
  final HttpGet _get;
  final HttpPut _put;
  final void Function(String message) _log;

  /// [before] より前に更新された未読通知をすべて返す。
  ///
  /// 一部のページだけを読んだ状態で既読にすると、読んでいない古い通知まで
  /// 既読になり、投稿されないまま消える。そのため全ページを読む。
  /// ページを送る間に新しい通知が入ると位置がずれるので、[before] で
  /// 対象を固定する。[before] より新しい通知は次の実行で読む。
  ///
  /// 一時的な失敗（5xx と 401）では null を返す。呼び出し側はその実行を
  /// 何もせずに終え、次の実行に任せる。GitHub は断続的に 401 を返すことがある。
  /// トークンの失効による 401 も同じ扱いになり、アラートは出ない。
  ///
  /// [maxPages] ページを読んでも続きがある場合は [GithubApiException] を
  /// 投げる。未読が減らないかぎり解消せず、放置すると通知が止まったままに
  /// なるためである。
  Future<List<Notification>?> listUnread(DateTime before) async {
    final notifications = <Notification>[];
    for (var page = 1; page <= maxPages; page++) {
      final res = await _get(
        Uri.https(_host, '/notifications', {
          'per_page': '$perPage',
          'page': '$page',
          'before': formatTime(before),
        }),
        headers: githubHeaders(_token),
      );
      if (res.status >= 500 || res.status == 401) {
        _log('notifications: list returned HTTP ${res.status}, skip');
        return null;
      }
      if (res.status != 200) {
        throw GithubApiException('notifications returned HTTP ${res.status}');
      }

      final Object? json;
      try {
        json = jsonDecode(res.body);
      } on FormatException {
        throw const GithubApiException(
          'notifications returned a non-JSON body',
        );
      }
      if (json is! List<Object?>) {
        throw const GithubApiException(
          'notifications returned an unexpected body',
        );
      }
      try {
        notifications.addAll([
          for (final item in json)
            if (item is Map<String, Object?>) Notification.fromJson(item),
        ]);
      } on FormatException catch (error) {
        throw GithubApiException(
          'notifications returned an unexpected item: ${error.message}',
        );
      }
      if (json.length < perPage) return notifications;
    }
    throw const GithubApiException(
      'unread notifications exceed ${maxPages * perPage}; '
      'reduce them on GitHub to resume',
    );
  }

  /// 本文の表示に使う応答を [url] から取得する。
  ///
  /// [url] が空なら、本文の無い [Detail] を返す。取得に失敗した場合は、
  /// 本文を [detailFetchFailed] にした [Detail] を返す。1 件の失敗で
  /// ほかの通知の投稿を止めないためである。
  Future<Detail> findDetail(String url) async {
    if (url.trim().isEmpty) return const Detail();
    final json = await _getObject(Uri.tryParse(url), 'detail');
    if (json == null) return const Detail(body: detailFetchFailed);
    return Detail.fromJson(json);
  }

  /// 通知の対象に付いているラベル名（小文字）を返す。
  ///
  /// ラベルを持たない type と、取得できなかった場合は空の集合を返す。
  /// 空ならメンションの対象から外れないので、取得の失敗でメンションが
  /// 消えることはない。
  Future<Set<String>> findLabels(Notification notification) async {
    final subject = notification.subject;
    if (!subject.isLabeled || subject.url.trim().isEmpty) return const {};
    final json = await _getObject(Uri.tryParse(subject.url), 'labels');
    final labels = json?['labels'];
    return labels is List<Object?> ? labelNames(labels) : const {};
  }

  /// PR の自動チェックの状態を返す。
  ///
  /// check runs と commit status は別の系統で、片方にしか結果が出ないことが
  /// あるので、両方を見て厳しいほうを採る。
  ///
  /// [headSha] に PR の head の SHA を渡すと、PR を読む 1 件を省く。
  /// 取得できなかった場合は [ChecksState.unknown] を返す。
  Future<ChecksState> findChecksState(
    Notification notification, {
    String? headSha,
  }) async {
    final repo = notification.repoFullName;
    final number = notification.subject.number;
    if (number == null) return ChecksState.unknown;

    final sha = headSha ?? await _findHeadSha(repo, number);
    if (sha == null) return ChecksState.unknown;

    final query = {'per_page': '$checksPerPage'};
    final runs = await _getObject(
      Uri.https(_host, '/repos/$repo/commits/$sha/check-runs', query),
      'check runs',
    );
    final status = await _getObject(
      Uri.https(_host, '/repos/$repo/commits/$sha/status', query),
      'combined status',
    );
    return (runs == null ? ChecksState.unknown : checkRunsState(runs)).merge(
      status == null ? ChecksState.unknown : combinedStatusState(status),
    );
  }

  Future<String?> _findHeadSha(String repo, String number) async {
    final json = await _getObject(
      Uri.https(_host, '/repos/$repo/pulls/$number'),
      'pull request',
    );
    return json == null ? null : Detail.fromJson(json).headSha;
  }

  /// [repo] の通知のうち、[lastReadAt] より前に更新されたものを既読にする。
  ///
  /// 既読にできなかった場合は [GithubApiException] を投げる。投稿済みの通知が
  /// 未読のまま残った状態で次の投稿に進むと、あとの失敗でその通知だけが
  /// 次の実行で重複して投稿されるためである。
  Future<void> markRepoRead(String repo, String lastReadAt) async {
    final res = await _put(
      Uri.https(_host, '/repos/$repo/notifications'),
      headers: {
        ...githubHeaders(_token),
        // 無いと本文が解釈されず、last_read_at が無視されるおそれがある。
        'Content-Type': 'application/json',
      },
      body: jsonEncode({'last_read_at': lastReadAt}),
    );
    if (res.status < 200 || res.status >= 300) {
      // リポジトリの名前は載せない。例外の内容はアラートに出るためである。
      throw GithubApiException('mark as read returned HTTP ${res.status}');
    }
  }

  /// [url] を GET し、JSON のオブジェクトとして返す。
  ///
  /// 表示を補う情報の取得に使う。失敗で通知の全体を止めないよう、例外も
  /// エラーの応答もログに残すだけにして null を返す。
  ///
  /// GitHub の API 以外の URL には送らない。通知の応答に入っていた URL を
  /// そのまま使うので、トークンを別のホストに送らないようにするためである。
  Future<Map<String, Object?>?> _getObject(Uri? url, String label) async {
    if (url == null || url.scheme != 'https' || url.host != _host) {
      _log('notifications: $label has an unexpected url');
      return null;
    }
    try {
      final res = await _get(url, headers: githubHeaders(_token));
      if (res.status != 200) {
        _log('notifications: $label returned HTTP ${res.status}');
        return null;
      }
      final json = jsonDecode(res.body);
      if (json is Map<String, Object?>) return json;
      _log('notifications: $label returned an unexpected body');
    } catch (error) {
      _log('notifications: failed to get $label: $error');
    }
    return null;
  }
}

/// [time] を秒までの RFC 3339（UTC）にする。
String formatTime(DateTime time) =>
    '${time.toUtc().toIso8601String().substring(0, 19)}Z';
