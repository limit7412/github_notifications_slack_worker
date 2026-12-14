import 'package:github_notifications_slack_worker/holiday/holiday.dart';
import 'package:github_notifications_slack_worker/holiday/jst_date.dart';
import 'package:github_notifications_slack_worker/http.dart';
import 'package:test/test.dart';

import '../support.dart';

const dates = {'2026-11-03', '2026-11-23'};
const weekday = JstDate('2026-11-04', isWeekend: false);

void main() {
  group('isHoliday', () {
    late List<String> warnings;

    Future<bool> check(
      JstDate today, {
      Future<Set<String>> Function()? fetchDates,
    }) => isHoliday(
      today,
      fetchDates: fetchDates ?? () async => dates,
      onWarning: warnings.add,
    );

    setUp(() => warnings = []);

    test('祝日データに含まれる平日は休日', () async {
      expect(
        await check(const JstDate('2026-11-03', isWeekend: false)),
        isTrue,
      );
      expect(warnings, isEmpty);
    });

    test('祝日データに含まれない平日は休日ではない', () async {
      expect(await check(weekday), isFalse);
      expect(warnings, isEmpty);
    });

    test('土日は祝日データを取得せずに休日と判定する', () async {
      expect(
        await check(
          const JstDate('2026-11-07', isWeekend: true),
          fetchDates: () => fail('holidays must not be fetched on weekends'),
        ),
        isTrue,
      );
    });

    test('取得に失敗したら警告を出して平日として扱う', () async {
      expect(
        await check(
          weekday,
          fetchDates: () async => throw const HolidayException('boom'),
        ),
        isFalse,
      );
      expect(warnings.single, contains('boom'));
    });

    test('今日の年がデータに無ければ警告を出して平日として扱う', () async {
      expect(
        await check(const JstDate('2028-01-01', isWeekend: false)),
        isFalse,
      );
      expect(warnings.single, contains('no data for 2028'));
    });
  });

  group('fetchHolidayDates', () {
    test('API の応答から日付の集合を取り出す', () async {
      final http = FakeHttp()
        ..onGet = (url) =>
            jsonResponse({'2026-01-01': '元日', '2026-01-12': '成人の日'});

      expect(await fetchHolidayDates(http.get), {'2026-01-01', '2026-01-12'});
      expect(
        http.gets.single.toString(),
        'https://holidays-jp.github.io/api/v1/date.json',
      );
    });

    test('200 以外は例外にする', () async {
      final http = FakeHttp()
        ..onGet = (url) => const HttpResponse(status: 403, body: 'forbidden');

      await expectLater(
        fetchHolidayDates(http.get),
        throwsA(isA<HolidayException>()),
      );
    });

    test('JSON として読めない応答は例外にする', () {
      expect(
        () => parseHolidayDates('<html>403</html>'),
        throwsA(isA<HolidayException>()),
      );
    });
  });
}
