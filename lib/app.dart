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
import 'slack/client.dart';

/// ログを 1 行出力する関数の型。
typedef Log = void Function(String message);

/// 未レビュー PR の集計を起動する cron 式。日本時間の 17 時にあたる。
///
/// `wrangler.jsonc` の `triggers.crons` と揃える。
const noReviewCron = '0 8 * * *';

/// 処理が実行環境から受け取るもの。
class Runtime {
  const Runtime({
    required this.secrets,
    required this.get,
    required this.post,
    required this.now,
  });

  /// Secret の名前から値への対応。未登録の名前は含めない。
  final Map<String, String> secrets;

  final HttpGet get;
  final HttpPost post;

  /// 起動が予定されていた時刻。
  final DateTime now;
}

/// Cron Triggers で起動されたときの処理。
///
/// [cron] には起動した cron 式が入る。[noReviewCron] なら未レビュー PR を
/// 集計して通知する。それ以外の cron 式の処理は未実装で、ログを出すだけである。
Future<void> runScheduled(
  String cron,
  Runtime runtime, {
  Log log = print,
}) async {
  log('scheduled: cron=$cron');
  if (cron == noReviewCron) {
    await _runNoReview(runtime, log);
  }
}

Future<void> _runNoReview(Runtime runtime, Log log) async {
  // 設定の誤りはアラートにできない。アラートの投稿先も設定から読むためである。
  // 例外は Workers のログに残る。
  final config = Config.fromSecrets(runtime.secrets);
  final slack = SlackClient(token: config.slackBotToken, post: runtime.post);
  try {
    await notifyNoReview(
      config: config,
      get: runtime.get,
      slack: slack,
      now: runtime.now,
      log: log,
    );
  } catch (error) {
    log('no_review: failed: $error');
    await sendAlert(
      slack: slack,
      channel: config.slackAlertChannelId,
      job: '未レビュー PR の通知',
      error: error,
      log: log,
    );
    // アラートを送ったあとも例外を投げ直し、Workers に実行の失敗として記録させる。
    rethrow;
  }
}
