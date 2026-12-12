import 'package:github_notifications_slack_worker/platform/worker.dart';

/// `dart compile js` の入口。Worker の読み込み時に 1 度だけ実行される。
void main() {
  registerHandlers();
}
