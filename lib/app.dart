/// 実行環境に依存しない処理の入口。
///
/// このファイルと、ここから import するファイルでは `dart:js_interop` を
/// 使わない。Dart VM 上の `dart test` で検証できる状態を保つためで、
/// JS の値を扱うコードは `lib/platform/` に置く。
library;

import 'alert.dart';
import 'config.dart';
import 'http.dart';
import 'no_review/usecase.dart';
import 'notification/usecase.dart';
import 'slack/client.dart';

/// ログを 1 行出力する関数の型。
typedef Log = void Function(String message);

/// 未レビュー PR の集計を起動する cron 式。日本時間の 17 時にあたる。
///
/// `wrangler.jsonc` の `triggers.crons` と揃える。
const noReviewCron = '0 8 * * *';

/// 未読通知の転送を起動する cron 式。毎分である。
///
/// `wrangler.jsonc` の `triggers.crons` と揃える。
const notificationsCron = '* * * * *';

/// 処理が実行環境から受け取るもの。
class Runtime {
  const Runtime({
    required this.secrets,
    required this.get,
    required this.post,
    required this.send,
    required this.now,
  });

  /// Secret の名前から値への対応。未登録の名前は含めない。
  final Map<String, String> secrets;

  final HttpGet get;
  final HttpPost post;
  final HttpSend send;

  /// 起動が予定されていた時刻。
  final DateTime now;
}

/// Cron Triggers で起動されたときの処理。
///
/// [cron] には起動した cron 式が入る。[notificationsCron] なら未読通知を
/// 転送し、[noReviewCron] なら未レビュー PR を集計して通知する。
/// どちらでもない cron 式では、ログを出すだけである。
Future<void> runScheduled(
  String cron,
  Runtime runtime, {
  Log log = print,
}) async {
  log('scheduled: cron=$cron');
  switch (cron) {
    case notificationsCron:
      await _runJob(
        '未読通知の転送',
        runtime,
        log,
        (config, _) => forwardNotifications(
          config: config,
          get: runtime.get,
          send: runtime.send,
          post: runtime.post,
          now: runtime.now,
          log: log,
        ),
      );
    case noReviewCron:
      await _runJob(
        '未レビュー PR の通知',
        runtime,
        log,
        (config, slack) => notifyNoReview(
          config: config,
          get: runtime.get,
          slack: slack,
          now: runtime.now,
          log: log,
        ),
      );
  }
}

/// [job] を実行し、失敗したらアラート用のチャンネルに知らせる。
///
/// [name] は処理の名前で、アラートの見出しに入る。
Future<void> _runJob(
  String name,
  Runtime runtime,
  Log log,
  Future<void> Function(Config config, SlackClient slack) job,
) async {
  // 設定の誤りはアラートにできない。アラートの投稿先も設定から読むためである。
  // 例外は Workers のログに残る。
  final config = Config.fromSecrets(runtime.secrets);
  final slack = SlackClient(token: config.slackBotToken, post: runtime.post);
  try {
    await job(config, slack);
  } catch (error) {
    log('$name: failed: $error');
    await sendAlert(
      slack: slack,
      channel: config.slackAlertChannelId,
      job: name,
      error: error,
      log: log,
    );
    // アラートを送ったあとも例外を投げ直し、Workers に実行の失敗として記録させる。
    rethrow;
  }
}
