/// 未読通知の転送。
library;

import '../config.dart';
import '../http.dart';
import '../slack/client.dart';
import 'api.dart';
import 'message.dart';
import 'models.dart';

/// 1 回の実行で外部に送れるリクエストの数。Workers の無料プランの上限である。
///
/// 上限を超えた fetch は例外になる。本文やチェックの取得は失敗しても通知を
/// 続けるので、上限に達したまま進めると、本文の無い通知やメンションの判定を
/// 誤った通知を投稿してしまう。そこで、上限に収まる件数だけを 1 回の実行で
/// 処理し、残りは次の実行に回す。
const subrequestLimit = 50;

/// 見積もりを超えて使うリクエストのための余裕。
///
/// Slack への再送と、失敗したときのアラートの投稿にあてる。再送がこの余裕を
/// 超える場合は、既読化とアラートの分を残して実行を失敗にする
/// （[RequestBudgetException]）。
const subrequestReserve = 5;

/// 1 回の投稿に入れる attachment の数の上限。`chat.postMessage` の上限である。
const maxAttachments = 100;

/// 既読化とアラートに要るリクエストを残すために、投稿を止めたことを表す例外。
class RequestBudgetException implements Exception {
  const RequestBudgetException();

  @override
  String toString() =>
      'RequestBudgetException: no requests left for posting to Slack';
}

/// 未読通知を通知用のチャンネルに投稿し、投稿したものを既読にする。
///
/// [now] は実行の時刻で、この時刻より前に更新された通知を対象にする。
Future<void> forwardNotifications({
  required Config config,
  required HttpGet get,
  required HttpSend send,
  required HttpPost post,
  required DateTime now,
  required void Function(String message) log,
}) async {
  final counter = _RequestCounter(get: get, send: send, post: post);
  final api = NotificationApi(
    token: config.githubToken,
    get: counter.get,
    send: counter.send,
    log: log,
  );
  final builder = MessageBuilder(api: api, excludeLabels: config.excludeLabels);
  final slack = SlackClient(token: config.slackBotToken, post: counter.post);

  // 通知を読む範囲と、すべて投稿したあとに既読にする範囲に、同じ時刻を使う。
  // どちらも「この時刻より前」なので、読んで投稿した通知と既読にする通知が
  // 一致する。秒に切り捨てるのは、API に渡す時刻が秒までだからである。
  final fetchedAt = DateTime.fromMillisecondsSinceEpoch(
    now.millisecondsSinceEpoch ~/ 1000 * 1000,
    isUtc: true,
  );

  final unread = await api.listUnread(fetchedAt);
  if (unread == null) return;

  // owner で絞る。対象外の通知には触れず、未読のまま残す。同じ GitHub
  // アカウントの通知を、別の owner を受け持つ通知ツールと分け合うためである。
  final targets = _sortByUpdatedAt([
    for (final notification in unread)
      if (config.allowsOwner(notification.ownerLogin)) notification,
  ]);
  if (targets.isEmpty) {
    if (unread.isNotEmpty) {
      log('notifications: unread=${unread.length} targets=0');
    }
    return;
  }

  // 上限に収まるところまで、古い順に文面を組み立てる。
  // 投稿と既読化は、通知 1 件につき多くても 1 件ずつである。投稿は連続する
  // 通知をまとめるので通知の数を超えず、既読化は通知ごとにリポジトリ単位か
  // スレッド単位のどちらか一方で行うためである。
  final messages = <NotificationMessage>[];
  for (final notification in targets) {
    final planned =
        counter.count +
        builder.maxRequests(notification) +
        2 * (messages.length + 1) +
        subrequestReserve;
    if (planned > subrequestLimit) break;
    messages.add(await builder.build(notification));
  }

  // 自分宛ての通知とそれ以外を、別の投稿に分ける。同じ投稿に混ざると、
  // メンションが付いていても、どれが自分宛てなのかは開くまで分からない。
  // 並べ替えずに区切るだけなので、投稿は更新時刻の古い順のままである。
  var sent = 0;
  for (final run in _runs(messages)) {
    final end = sent + run.length;

    // 1 つ投稿するたびに、そこまでの通知を既読にする。あとの投稿に失敗しても、
    // 投稿済みの通知は次の実行で読まれず、重複しない。
    //
    // 既読化はリポジトリごとに、時刻を境にして行う。リポジトリごとにするのは、
    // 対象外の owner の通知を未読で残すためである。PUT /notifications は
    // すべての通知を既読にしてしまう。時刻を境にするのは、通知を読んだあとに
    // 更新されたスレッドを未読で残すためである。
    //
    // last_read_at より前に更新された通知だけが既読になる。未投稿の通知が
    // 残っていれば、その先頭の更新時刻を境にする。すべて投稿したなら、
    // 通知を読んだ範囲と同じ fetchedAt を境にする。
    final boundary = end < targets.length ? targets[end].updatedAt : fetchedAt;
    final lastReadAt = end < targets.length
        ? targets[end].updatedAtRaw
        : formatTime(fetchedAt);

    // 境と同じ秒に更新された通知は、上の方法では既読にならない。未読で残すと、
    // 同じ秒の通知が 1 回の処理件数を超えて並んだときに、毎回同じ通知を投稿して
    // 先に進めなくなる。そこで、この通知だけはスレッドを指定して既読にする。
    final repos = <String>{};
    final threads = <String>[];
    for (final notification in targets.getRange(sent, end)) {
      if (notification.updatedAt.isBefore(boundary)) {
        repos.add(notification.repoFullName);
      } else {
        threads.add(notification.id);
      }
    }

    // 投稿に使ってよいリクエストは、この投稿の既読化とアラートの分を残した
    // ところまでにする。投稿したのに既読にできないと、次の実行で重複する。
    counter.postLimit = subrequestLimit - 1 - (repos.length + threads.length);
    if (counter.count >= counter.postLimit) break;

    await slack.postMessage(config.slackChannelId, {
      'attachments': [for (final message in run) message.toAttachment()],
    });
    sent = end;

    for (final repo in repos) {
      await api.markRepoRead(repo, lastReadAt);
    }
    for (final thread in threads) {
      await api.markThreadRead(thread);
    }
  }

  log(
    'notifications: unread=${unread.length} targets=${targets.length} '
    'posted=$sent requests=${counter.count}',
  );
}

/// 更新時刻の古い順に並べる。同じ時刻の通知は、元の順を保つ。
List<Notification> _sortByUpdatedAt(List<Notification> notifications) {
  final indexed = notifications.indexed.toList()
    ..sort((a, b) {
      final order = a.$2.updatedAt.compareTo(b.$2.updatedAt);
      return order != 0 ? order : a.$1.compareTo(b.$1);
    });
  return [for (final (_, notification) in indexed) notification];
}

/// 1 回の投稿にまとめる区間に分ける。
///
/// [NotificationMessage.important] が同じ値で続く通知を 1 つの区間にする。
/// 区間は [maxAttachments] 件でも区切る。
List<List<NotificationMessage>> _runs(List<NotificationMessage> messages) {
  final runs = <List<NotificationMessage>>[];
  for (final message in messages) {
    if (runs.isEmpty ||
        runs.last.last.important != message.important ||
        runs.last.length >= maxAttachments) {
      runs.add([]);
    }
    runs.last.add(message);
  }
  return runs;
}

/// 送ったリクエストを数える。
class _RequestCounter {
  _RequestCounter({
    required this._get,
    required this._send,
    required this._post,
  });

  final HttpGet _get;
  final HttpSend _send;
  final HttpPost _post;

  /// ここまでに送ったリクエストの数。
  var count = 0;

  /// [count] がこの数に達したら、[post] は送らずに例外を投げる。
  var postLimit = subrequestLimit;

  Future<HttpResponse> get(Uri url, {required Map<String, String> headers}) {
    count++;
    return _get(url, headers: headers);
  }

  Future<HttpResponse> send(
    String method,
    Uri url, {
    required Map<String, String> headers,
    required String body,
  }) {
    count++;
    return _send(method, url, headers: headers, body: body);
  }

  Future<HttpResponse> post(
    Uri url, {
    required Map<String, String> headers,
    required String body,
  }) {
    if (count >= postLimit) throw const RequestBudgetException();
    count++;
    return _post(url, headers: headers, body: body);
  }
}
