/// 日本時間での日付。
library;

/// 日本時間での 1 日。
class JstDate {
  const JstDate(this.date, {required this.isWeekend});

  /// [instant] が日本時間で何日にあたるかを求める。
  ///
  /// 日本時間は UTC+9 で固定されていて夏時間が無いので、9 時間を足した
  /// UTC の日付がそのまま日本時間の日付になる。Workers のタイムゾーンは
  /// UTC であり、`toLocal()` では日本時間にならない。
  factory JstDate.from(DateTime instant) {
    final jst = instant.toUtc().add(const Duration(hours: 9));
    String pad(int value, int width) => value.toString().padLeft(width, '0');
    return JstDate(
      '${pad(jst.year, 4)}-${pad(jst.month, 2)}-${pad(jst.day, 2)}',
      isWeekend:
          jst.weekday == DateTime.saturday || jst.weekday == DateTime.sunday,
    );
  }

  /// `YYYY-MM-DD` 形式の日付。祝日データのキーと同じ形式である。
  final String date;

  /// 土曜か日曜か。
  final bool isWeekend;

  /// 日付の年の部分（`YYYY`）。
  String get year => date.substring(0, 4);

  @override
  bool operator ==(Object other) =>
      other is JstDate && other.date == date && other.isWeekend == isWeekend;

  @override
  int get hashCode => Object.hash(date, isWeekend);

  @override
  String toString() => 'JstDate($date, isWeekend: $isWeekend)';
}
