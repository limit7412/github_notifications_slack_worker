/// 実行環境に依存しない処理の入口。
///
/// このファイルと、ここから import するファイルでは `dart:js_interop` を
/// 使わない。Dart VM 上の `dart test` で検証できる状態を保つためで、
/// JS の値を扱うコードは `lib/platform/` に置く。
library;

/// ログを 1 行出力する関数の型。
typedef Log = void Function(String message);

/// Cron Triggers で起動されたときの処理。
///
/// [cron] には起動した cron 式が入る。通知の処理は未実装で、
/// 起動した cron 式をログに出すだけである。
Future<void> runScheduled(String cron, {Log log = print}) async {
  log('scheduled: cron=$cron');
}
