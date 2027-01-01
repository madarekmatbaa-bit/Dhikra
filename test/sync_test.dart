import 'dart:convert';
import 'dart:io';

import 'package:dhikra/db/user_db.dart' show newRowId;
import 'package:dhikra/services/sync/sync_merge.dart';
import 'package:dhikra/services/sync/sync_service.dart';
import 'package:dhikra/services/sync/sync_store.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

SyncSnapshot snap({Map<String, List<Map<String, dynamic>>> tables = const {}, Map<String, dynamic> prefs = const {}}) =>
    jsonDecode(jsonEncode({
      'tables': {
        for (final t in const ['wird_plans', 'wird_logs', 'progress', 'benefits', 'benefit_tag_names', 'books', 'book_logs', 'quran_logs', 'quran_notes'])
          t: tables[t] ?? const [],
        for (final e in tables.entries) e.key: e.value,
      },
      'prefs': prefs,
    })) as Map<String, dynamic>;

Map<String, dynamic> benefit(int id, String body) =>
    {'id': id, 'title': '', 'body': body, 'source_type': 'free', 'source_ref': null, 'pinned': 0, 'created_at': '2027-01-01'};

List rows(SyncSnapshot s, String t) => (s['tables'] as Map)[t] as List;

/// حساب في الذاكرة بدل Google Drive.
class MemoryStore implements SyncStore {
  Map<String, dynamic>? body;
  int writes = 0;
  @override
  bool get configured => true;
  @override
  Future<String?> restore() async => 'a@example.com';
  @override
  Future<String> signIn() async => 'a@example.com';
  @override
  Future<void> signOut() async {}
  @override
  Future<RemoteData?> read() async => body == null ? null : RemoteData(jsonDecode(jsonEncode(body)) as Map<String, dynamic>);
  @override
  Future<void> write(Map<String, dynamic> b) async {
    writes++;
    body = jsonDecode(jsonEncode(b)) as Map<String, dynamic>;
  }

  @override
  Future<void> deleteAll() async => body = null;
}

/// هاتف: بياناته لقطة في الذاكرة، وخدمة مزامنة خاصة به.
class Phone {
  SyncSnapshot data;
  final SyncService sync;
  Phone._(this.data, this.sync);

  static Future<Phone> create(MemoryStore store, SyncSnapshot data, SharedPreferences prefs, String name) async {
    final dir = await Directory.systemTemp.createTemp('sync_$name');
    late Phone p;
    final s = SyncService(
      store: store,
      prefs: () => prefs,
      snapshot: () async => jsonDecode(jsonEncode(p.data)) as Map<String, dynamic>,
      apply: (x) async => p.data = jsonDecode(jsonEncode(x)) as Map<String, dynamic>,
      baseFile: () async => File('${dir.path}/base.json'),
    );
    p = Phone._(data, s);
    return p;
  }
}

void main() {
  test('أرقام الصفوف الجديدة فريدة ومتزايدة', () {
    final ids = [for (var i = 0; i < 500; i++) newRowId()];
    expect(ids.toSet().length, 500);
    for (var i = 1; i < ids.length; i++) {
      expect(ids[i], greaterThan(ids[i - 1]));
    }
    expect(ids.first, lessThan(1 << 53));
  });

  group('الدمج الثلاثي', () {
    test('إضافات من الهاتفين تجتمع', () {
      final base = snap();
      final l = snap(tables: {'benefits': [benefit(1, 'هنا')]});
      final r = snap(tables: {'benefits': [benefit(2, 'هناك')]});
      final m = mergeSnapshots(base, l, r, localWins: true);
      expect(rows(m, 'benefits').map((b) => b['body']), ['هنا', 'هناك']);
    });

    test('الحذف في هاتف يُحترم', () {
      final base = snap(tables: {'benefits': [benefit(1, 'أ'), benefit(2, 'ب')]});
      final l = snap(tables: {'benefits': [benefit(1, 'أ')]});
      final r = snap(tables: {'benefits': [benefit(1, 'أ'), benefit(2, 'ب'), benefit(3, 'ج')]});
      final m = mergeSnapshots(base, l, r, localWins: false);
      expect(rows(m, 'benefits').map((b) => b['id']), [1, 3]);
    });

    test('التعديل أولى من الحذف', () {
      final base = snap(tables: {'benefits': [benefit(1, 'أ')]});
      final l = snap();
      final r = snap(tables: {'benefits': [benefit(1, 'أ معدلة')]});
      final m = mergeSnapshots(base, l, r, localWins: true);
      expect(rows(m, 'benefits').single['body'], 'أ معدلة');
    });

    test('تعديل الجهتين: يفوز الأحدث', () {
      final base = snap(tables: {'benefits': [benefit(1, 'أ')]});
      final l = snap(tables: {'benefits': [benefit(1, 'هنا')]});
      final r = snap(tables: {'benefits': [benefit(1, 'هناك')]});
      expect(rows(mergeSnapshots(base, l, r, localWins: true), 'benefits').single['body'], 'هنا');
      expect(rows(mergeSnapshots(base, l, r, localWins: false), 'benefits').single['body'], 'هناك');
    });

    test('سجل اليوم نفسه من هاتفين: يؤخذ الأكثر قراءة', () {
      Map<String, dynamic> log(int count, int done) =>
          {'plan_id': 7, 'date': '2027-01-01', 'from_pos': 1, 'to_pos': 10, 'read_count': count, 'done': done, 'excused': 0};
      final plan = {'id': 7, 'kind': 'bukhari'};
      final base = snap(tables: {'wird_plans': [plan]});
      final l = snap(tables: {'wird_plans': [plan], 'wird_logs': [log(10, 1)]});
      final r = snap(tables: {'wird_plans': [plan], 'wird_logs': [log(3, 0)]});
      final m = mergeSnapshots(base, l, r, localWins: false);
      expect(rows(m, 'wird_logs').single['read_count'], 10);
      expect(rows(m, 'wird_logs').single['done'], 1);
    });

    test('سجلات كتاب محذوف تُحذف معه', () {
      final book = {'id': 5, 'title': 'كتاب'};
      final lg = {'book_id': 5, 'date': '2027-01-02', 'read_count': 1, 'done': 0};
      final base = snap(tables: {'books': [book]});
      final l = snap(); // حذفه هنا
      final r = snap(tables: {'books': [book], 'book_logs': [lg]}); // وقرأ فيه هناك
      final m = mergeSnapshots(base, l, r, localWins: true);
      expect(rows(m, 'books'), isEmpty);
      expect(rows(m, 'book_logs'), isEmpty);
    });

    test('إنجاز مكرر من هاتفين في اليوم نفسه يبقى مرة واحدة', () {
      Map<String, dynamic> a(int id, String at) => {'id': id, 'kind': 'book', 'ref': '12', 'finished_at': at};
      final base = snap();
      final l = snap(tables: {'achievements': [a(100, '2027-01-03T10:00:00')]});
      final r = snap(tables: {'achievements': [a(200, '2027-01-03T18:00:00'), a(300, '2027-02-01T09:00:00')]});
      final m = mergeSnapshots(base, l, r, localWins: true);
      expect(rows(m, 'achievements').map((x) => x['id']), [100, 300]);
    });

    test('الإعدادات تُدمج مفتاحاً مفتاحاً', () {
      final base = snap(prefs: {'fontSize': 20.0, 'theme': 'light'});
      final l = snap(prefs: {'fontSize': 24.0, 'theme': 'light'});
      final r = snap(prefs: {'fontSize': 20.0, 'theme': 'dark', 'q_zoom_font': 1.2});
      final m = mergeSnapshots(base, l, r, localWins: false);
      expect(m['prefs'], {'fontSize': 24.0, 'q_zoom_font': 1.2, 'theme': 'dark'});
    });
  });

  group('المزامنة بين هاتفين', () {
    late MemoryStore store;
    setUp(() {
      store = MemoryStore();
      SharedPreferences.setMockInitialValues({});
    });

    Future<SharedPreferences> freshPrefs() async {
      // لكل هاتف إعداداته؛ SharedPreferences في الاختبار واحدة، فنفصل بالبادئة عبر نسخة جديدة.
      SharedPreferences.setMockInitialValues({});
      return SharedPreferences.getInstance();
    }

    test('هاتف جديد يأخذ بيانات الحساب، ثم تنتقل التغييرات في الاتجاهين', () async {
      final p1 = await Phone.create(store, snap(tables: {'benefits': [benefit(1, 'أولى')]}), await freshPrefs(), 'a');
      await p1.sync.signIn();
      expect(rows(store.body!['snapshot'] as Map<String, dynamic>, 'benefits').length, 1);

      // الهاتف الثاني فارغ: يأخذ ما في الحساب دون سؤال.
      final prefs2 = _IsolatedPrefs();
      final p2 = await Phone.create(store, snap(), prefs2, 'b');
      await p2.sync.signIn();
      expect(rows(p2.data, 'benefits').single['body'], 'أولى');

      // تعديلان في الهاتفين قبل المزامنة.
      p1.data = snap(tables: {'benefits': [benefit(1, 'أولى'), benefit(2, 'من الأول')]});
      p2.data = snap(tables: {'benefits': [benefit(1, 'أولى'), benefit(3, 'من الثاني')]});
      await p1.sync.syncNow();
      await p2.sync.syncNow();
      await p1.sync.syncNow();
      expect(rows(p1.data, 'benefits').map((b) => b['id']), [1, 2, 3]);
      expect(rows(p2.data, 'benefits').map((b) => b['id']), [1, 2, 3]);

      // حذف في الثاني يصل إلى الأول.
      p2.data = snap(tables: {'benefits': [benefit(2, 'من الأول'), benefit(3, 'من الثاني')]});
      await p2.sync.syncNow();
      await p1.sync.syncNow();
      expect(rows(p1.data, 'benefits').map((b) => b['id']), [2, 3]);
      expect(p1.sync.error, isNull);
    });

    test('هاتف فيه بيانات والحساب فيه غيرها: يُسأل المستخدم', () async {
      final p1 = await Phone.create(store, snap(tables: {'benefits': [benefit(1, 'الأول')]}), await freshPrefs(), 'c');
      await p1.sync.signIn();
      final p2 = await Phone.create(store, snap(tables: {'benefits': [benefit(9, 'الثاني')]}), _IsolatedPrefs(), 'd');
      await expectLater(p2.sync.signIn(), throwsA(isA<SyncNeedsChoice>()));
      await p2.sync.resolveFirstLink(useAccount: true);
      expect(rows(p2.data, 'benefits').single['body'], 'الأول');
    });

    test('جداول من نسخة أحدث لا تمحوها النسخة الأقدم', () async {
      final p1 = await Phone.create(store, snap(), await freshPrefs(), 'e');
      await p1.sync.signIn();
      final body = store.body!;
      (body['snapshot']['tables'] as Map)['achievements'] = [
        {'id': 1, 'title': 'ختم'}
      ];
      (body['snapshot']['tables'] as Map)['benefits'] = [benefit(4, 'جديدة')];
      store.body = body;
      await p1.sync.syncNow();
      expect(rows(p1.data, 'benefits').single['id'], 4);
      p1.data = snap(tables: {'benefits': [benefit(4, 'جديدة'), benefit(5, 'أخرى')]});
      await p1.sync.syncNow();
      expect((store.body!['snapshot']['tables'] as Map)['achievements'], isNotEmpty);
      expect(rows(store.body!['snapshot'] as Map<String, dynamic>, 'benefits').length, 2);
    });
  });
}

/// إعدادات منفصلة لهاتف ثانٍ في الاختبار نفسه.
class _IsolatedPrefs implements SharedPreferences {
  final _m = <String, Object>{};
  @override
  String? getString(String key) => _m[key] as String?;
  @override
  Future<bool> setString(String key, String value) async {
    _m[key] = value;
    return true;
  }

  @override
  Future<bool> remove(String key) async {
    _m.remove(key);
    return true;
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}
