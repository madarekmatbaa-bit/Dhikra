import 'dart:convert';

import 'package:dhikra/db/quran_db.dart';
import 'package:dhikra/state/quran_review.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late SharedPreferences prefs;
  late DateTime now;
  late QuranReview q;

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    prefs = await SharedPreferences.getInstance();
    now = DateTime(2026, 12, 8, 9);
    q = QuranReview(
      db: QuranDb(),
      userDb: () => throw UnimplementedError(),
      prefs: () => prefs,
      clock: () => now,
      changed: () {},
      reschedule: () async {},
    );
  });

  test('ورد الصباح وورد المساء: لكل منهما بدايته ونهايته', () async {
    final m = await q.saveWird(name: 'ورد الصباح', perDay: 10, start: 21);
    final e = await q.saveWird(name: 'ورد المساء', perDay: 5, start: 600, reminder: () => '17:30');
    expect(q.todays.map((w) => w.name), ['ورد الصباح', 'ورد المساء']);
    expect((q.wird(m.id)!.from, q.wird(m.id)!.to), (21, 30));
    // المساء يقف عند آخر المصحف
    expect((q.wird(e.id)!.from, q.wird(e.id)!.to), (600, 604));
    expect(q.reminders.single.$3, 'ورد المساء');

    await q.notePage(m.id, 25);
    expect(q.wird(m.id)!.readCount, 5);
    await q.markDone(m.id, true);
    await q.markDone(e.id, true);
    expect(q.wird(e.id)!.khatmas, 1);

    // اليوم التالي: الصباح من 31، والمساء من أول المصحف
    now = now.add(const Duration(days: 1));
    await q.ensureToday();
    expect((q.wird(m.id)!.from, q.wird(m.id)!.to), (31, 40));
    expect((q.wird(e.id)!.from, q.wird(e.id)!.to), (1, 5));

    // ورد لم يتمّه يبقى كما هو في اليوم الذي بعده
    now = now.add(const Duration(days: 1));
    await q.ensureToday();
    expect(q.wird(m.id)!.from, 31);

    // ما وصل إليه في ورد لم يتمّه يبقى محفوظاً في الأيام التالية
    await q.notePage(m.id, 35);
    now = now.add(const Duration(days: 1));
    await q.ensureToday();
    expect((q.wird(m.id)!.from, q.wird(m.id)!.reached, q.wird(m.id)!.readCount), (31, 35, 5));

    // التعديل يحفظ الموضع، والحذف يرفع الورد
    await q.saveWird(id: m.id, name: 'ورد الفجر', perDay: 20);
    expect((q.wird(m.id)!.name, q.wird(m.id)!.from, q.wird(m.id)!.to, q.wird(m.id)!.reached), ('ورد الفجر', 31, 50, 35));
    // تغيير موضع البدء يبدأ الورد من جديد
    await q.saveWird(id: m.id, name: 'ورد الفجر', perDay: 20, start: 30);
    expect((q.wird(m.id)!.from, q.wird(m.id)!.reached), (30, 0));
    await q.saveWird(id: m.id, name: 'ورد الفجر', perDay: 20, start: 31);
    await q.deleteWird(e.id);
    expect(q.wirds.length, 1);
    expect(prefs.getString('q_wirds'), contains('ورد الفجر'));
  });

  test('ترتيب الأوراد', () async {
    await q.saveWird(name: 'أ', perDay: 1);
    await q.saveWird(name: 'ب', perDay: 1);
    await q.saveWird(name: 'ج', perDay: 1);
    await q.reorder(2, 0);
    expect(q.wirds.map((w) => w.name), ['ج', 'أ', 'ب']);
  });

  test('الورد يُحفظ ويُقرأ كما هو', () {
    const w = QuranWird(id: 3, name: 'ورد الليل', perDay: 4, next: 9, reminder: '21:00', date: '2026-12-08', from: 5, to: 8, reached: 6);
    final b = QuranWird.fromJson(w.toJson());
    expect((b.name, b.perDay, b.next, b.reminder, b.from, b.to, b.readCount), ('ورد الليل', 4, 9, '21:00', 5, 8, 2));
    expect(b.daysToKhatma, 150);
  });

  test('تعذّر جدولة التذكير لا يمنع حفظ تعديل الورد', () async {
    final q2 = QuranReview(
      db: QuranDb(),
      userDb: () => throw UnimplementedError(),
      prefs: () => prefs,
      clock: () => now,
      changed: () {},
      reschedule: () async => throw Exception('alarm'),
    );
    final w = await q2.saveWird(name: 'ورد القرآن', perDay: 20, start: 1);
    expect(q2.scheduleFailed, isTrue);
    await q2.saveWird(id: w.id, name: 'ورد القرآن', perDay: 10, start: 72, reminder: () => '07:30');
    final saved = QuranWird.fromJson(Map<String, dynamic>.from((jsonDecode(prefs.getString('q_wirds')!) as List).first as Map));
    expect((saved.perDay, saved.from, saved.to, saved.reminder), (10, 72, 81, '07:30'));
  });
}
