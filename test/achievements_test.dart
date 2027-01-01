import 'package:dhikra/screens/achievements.dart';
import 'package:dhikra/state/achievements.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  const a = Achievement(
      kind: 'book', title: 'الأربعون النووية', amount: 120, startedAt: '2026-12-20', finishedAt: '2027-01-05T10:00:00');
  const b = Achievement(kind: 'quran', title: 'ختمة القرآن الكريم', amount: 604, finishedAt: '2026-12-31T22:00:00');
  const c = Achievement(kind: 'book', title: 'رياض الصالحين', finishedAt: '2025-03-01T09:00:00');

  test('مدة الإتمام بالأيام', () {
    expect(a.days, 17);
    expect(b.days, isNull);
    expect(a.unitWord, '120 صفحة');
  });

  test('إنجازات الشهر والسنة', () {
    final all = [a, b, c];
    expect(achievementsIn(all, AchievementPeriod.month, DateTime(2027, 1)), [a]);
    expect(achievementsIn(all, AchievementPeriod.month, DateTime(2026, 12)), [b]);
    expect(achievementsIn(all, AchievementPeriod.year, DateTime(2026, 5)), [b]);
    expect(achievementsIn(all, AchievementPeriod.all, DateTime(2026, 5)).length, 3);
  });

  test('صيغ العدد', () {
    expect(booksWord(1), 'كتاب واحد');
    expect(booksWord(2), 'كتابان');
    expect(booksWord(5), '5 كتب');
    expect(booksWord(12), '12 كتاباً');
    expect(khatmasWord(2), 'ختمتان');
    expect(pagesWord(3), '3 صفحات');
  });
}
