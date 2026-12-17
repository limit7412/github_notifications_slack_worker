/// 休日（土日と国民の祝日）の判定。
library;

import 'dart:convert';

import '../http.dart';
import 'jst_date.dart';

/// 祝日データを取得できなかったことを表す例外。
class HolidayException implements Exception {
  const HolidayException(this.message);

  final String message;

  @override
  String toString() => 'HolidayException: $message';
}

/// Holidays JP API の祝日データの URL。
///
/// 内閣府が公開する祝日データをもとにした JSON で、キーが `YYYY-MM-DD` の
/// 日付、値が祝日名である。前年から翌年までの 3 年分が入っている。
/// 振替休日と国民の休日も含まれる。
/// https://holidays-jp.github.io/
final holidaysJpUrl = Uri.https('holidays-jp.github.io', '/api/v1/date.json');

/// 祝日の日付（`YYYY-MM-DD`）の集合を取得する。
Future<Set<String>> fetchHolidayDates(HttpGet get) async {
  final res = await get(holidaysJpUrl, headers: const {});
  if (res.status != 200) {
    throw HolidayException('holidays-jp api returned HTTP ${res.status}');
  }
  return parseHolidayDates(res.body);
}

/// 祝日データの本文から、日付の集合を取り出す。
Set<String> parseHolidayDates(String body) {
  final Object? json;
  try {
    json = jsonDecode(body);
  } on FormatException {
    throw const HolidayException('holidays-jp api returned a non-JSON body');
  }
  if (json is! Map<String, Object?>) {
    throw const HolidayException('holidays-jp api returned an unexpected body');
  }
  return json.keys.toSet();
}

/// [today] が休日（土日または国民の祝日）かを判定する。
///
/// 土日は曜日だけで決まるので、[fetchDates] を呼ばない。
///
/// 祝日データを取得できなかった場合は、例外にせず平日として扱い、
/// [onWarning] に内容を渡す。休日かどうかで変わるのはメンションの有無だけで、
/// その判定の失敗で通知そのものを止めるわけにはいかないためである。
/// 平日として扱うのは、祝日にメンションが付く害よりも、平日のレビュー依頼に
/// メンションが付かない害のほうが大きいためである。
///
/// 取得したデータに [today] の年が 1 日も無い場合も、取得の失敗として扱う。
/// データの更新が止まって今日の年が範囲から外れると、どの日も「祝日ではない」
/// と判定され、正常な応答と区別できなくなるためである。
Future<bool> isHoliday(
  JstDate today, {
  required Future<Set<String>> Function() fetchDates,
  required void Function(String message) onWarning,
}) async {
  if (today.isWeekend) return true;
  try {
    final dates = await fetchDates();
    if (!dates.any((date) => date.startsWith('${today.year}-'))) {
      throw HolidayException('holidays-jp api has no data for ${today.year}');
    }
    return dates.contains(today.date);
  } catch (error) {
    onWarning('holiday check failed, treating today as a weekday: $error');
    return false;
  }
}
