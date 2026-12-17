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

/// 件数の見積もりに入れないリクエストのための余裕。
///
/// Slack への再送（1 投稿につき 2 回まで）と、失敗したときのアラートの
/// 投稿にあてる。
const subrequestReserve = 5;

/// 未読通知を通知用のチャンネルに投稿し、投稿したものを既読にする。
///
/// [now] は実行の時刻で、この時刻より前に更新された通知を対象にする。
Future<void> forwardNotifications({
  required Config config,
  required HttpGet get,
  required HttpPut put,
  required HttpPost post,
  required DateTime now,
  required void Function(String message) log,
}) async {
  final counter = _RequestCounter(get: get, put: put, post: post);
  final api = NotificationApi(
    token: config.githubToken,
    get: counter.get,
    put: counter.put,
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
  final messages = <NotificationMessage>[];
  for (final notification in targets) {
    final planned =
        counter.count +
        builder.maxRequests(notification) +
        _sendRequests(targets, messages) +
        // この通知の投稿と既読化。直前の投稿にまとまれば実際には要らない。
        2 +
        subrequestReserve;
    if (planned > subrequestLimit) break;
    messages.add(await builder.build(notification));
  }

  // 自分宛ての通知とそれ以外を、別の投稿に分ける。同じ投稿に混ざると、
  // メンションが付いていても、どれが自分宛てなのかは開くまで分からない。
  // 並べ替えずに区切るだけなので、投稿は更新時刻の古い順のままである。
  var sent = 0;
  for (final run in _runs(messages)) {
    await slack.postMessage(config.slackChannelId, {
      'attachments': [for (final message in run) message.toAttachment()],
    });
    final repos = {
      for (final notification in targets.skip(sent).take(run.length))
        notification.repoFullName,
    };
    sent += run.length;

    // 1 つ投稿するたびに、そこまでの通知を既読にする。あとの投稿に失敗しても、
    // 投稿済みの通知は次の実行で読まれず、重複しない。
    //
    // last_read_at より前に更新された通知だけが既読になる。未投稿の通知が
    // 残っていれば、その先頭の更新時刻を境にする。先頭と同じ秒に更新された
    // 投稿済みの通知は未読で残り、次の実行で重複するが、取りこぼすよりよい。
    // すべて投稿したなら、通知を読んだ範囲と同じ fetchedAt を境にする。
    final lastReadAt = sent < targets.length
        ? targets[sent].updatedAtRaw
        : formatTime(fetchedAt);
    // 既読化をリポジトリごとに行うのは、対象外の owner の通知を未読で残す
    // ためである。PUT /notifications はすべての通知を既読にしてしまう。
    for (final repo in repos) {
      await api.markRepoRead(repo, lastReadAt);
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

/// [NotificationMessage.important] が同じ値で続く区間に分ける。
List<List<NotificationMessage>> _runs(List<NotificationMessage> messages) {
  final runs = <List<NotificationMessage>>[];
  for (final message in messages) {
    if (runs.isEmpty || runs.last.last.important != message.important) {
      runs.add([]);
    }
    runs.last.add(message);
  }
  return runs;
}

/// [messages] の投稿と既読化に送るリクエストの数を返す。
///
/// [messages] は [targets] の先頭から順に組み立てた文面である。
/// 区間ごとに投稿が 1 件、区間に含まれるリポジトリごとに既読化が 1 件になる。
int _sendRequests(
  List<Notification> targets,
  List<NotificationMessage> messages,
) {
  var count = 0;
  var offset = 0;
  for (final run in _runs(messages)) {
    final repos = {
      for (final notification in targets.skip(offset).take(run.length))
        notification.repoFullName,
    };
    count += 1 + repos.length;
    offset += run.length;
  }
  return count;
}

/// 送ったリクエストを数える。
class _RequestCounter {
  _RequestCounter({
    required this._get,
    required this._put,
    required this._post,
  });

  final HttpGet _get;
  final HttpPut _put;
  final HttpPost _post;

  /// ここまでに送ったリクエストの数。
  var count = 0;

  Future<HttpResponse> get(Uri url, {required Map<String, String> headers}) {
    count++;
    return _get(url, headers: headers);
  }

  Future<HttpResponse> put(
    Uri url, {
    required Map<String, String> headers,
    required String body,
  }) {
    count++;
    return _put(url, headers: headers, body: body);
  }

  Future<HttpResponse> post(
    Uri url, {
    required Map<String, String> headers,
    required String body,
  }) {
    count++;
    return _post(url, headers: headers, body: body);
  }
}
