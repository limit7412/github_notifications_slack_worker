import 'package:github_notifications_slack_worker/holiday/jst_date.dart';
import 'package:test/test.dart';

void main() {
  JstDate at(String utc) => JstDate.from(DateTime.parse(utc));

  group('JstDate.from', () {
    test('UNIX 時刻 0 は日本時間の 1970-01-01（木）', () {
      expect(
        JstDate.from(DateTime.fromMillisecondsSinceEpoch(0, isUtc: true)),
        const JstDate('1970-01-01', isWeekend: false),
      );
    });

    test('UTC の 15 時に日本時間の日付が変わる', () {
      expect(
        at('2026-12-13T14:59:59Z'),
        const JstDate('2026-12-13', isWeekend: true),
      );
      expect(
        at('2026-12-13T15:00:00Z'),
        const JstDate('2026-12-14', isWeekend: false),
      );
    });

    test('土曜と日曜を週末と判定する', () {
      expect(
        at('2026-12-12T08:00:00Z'),
        const JstDate('2026-12-12', isWeekend: true),
      );
      expect(
        at('2026-12-11T08:00:00Z'),
        const JstDate('2026-12-11', isWeekend: false),
      );
    });

    test('閏日と年またぎを正しく変換する', () {
      expect(
        at('2028-02-29T08:00:00Z'),
        const JstDate('2028-02-29', isWeekend: false),
      );
      expect(
        at('2026-12-31T15:00:00Z'),
        const JstDate('2027-01-01', isWeekend: false),
      );
    });

    test('年を取り出す', () {
      expect(at('2026-12-31T15:00:00Z').year, '2027');
    });
  });
}
