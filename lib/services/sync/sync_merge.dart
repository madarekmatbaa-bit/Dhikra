import 'dart:convert';

/// لقطة مزامنة: جداول بيانات المستخدم وإعداداته، بصيغة تصلح للمقارنة والدمج.
///
/// {'tables': {اسم الجدول: [صفوف]}, 'prefs': {مفتاح: قيمة}}
typedef SyncSnapshot = Map<String, dynamic>;

/// مفتاح كل صف في جدوله. الجداول التي لها عمود id تُعرف به، وأرقام الصفوف
/// الجديدة فريدة بين الأجهزة (انظر newRowId)، فلا يتصادم صفّان من هاتفين.
String rowKey(String table, Map row) => switch (table) {
      'wird_logs' => '${row['plan_id']}|${row['date']}',
      'progress' => '${row['plan_id']}',
      'book_logs' => '${row['book_id']}|${row['date']}',
      'quran_logs' => '${row['date']}',
      'benefit_tag_names' => '${row['benefit_id']}|${row['name']}',
      _ => row.containsKey('id') ? '${row['id']}' : canonicalJson(row),
    };

/// الجداول التابعة: يُحذف الصف إن حُذف أصله في الهاتف الآخر.
const _parents = <String, (String, String)>{
  'wird_logs': ('plan_id', 'wird_plans'),
  'progress': ('plan_id', 'wird_plans'),
  'book_logs': ('book_id', 'books'),
  'benefit_tag_names': ('benefit_id', 'benefits'),
};

/// سجلات الأيام: إن قرأ في الهاتفين في اليوم نفسه يُحفظ الأكثر.
const _logTables = {'wird_logs', 'book_logs', 'quran_logs'};

String canonicalJson(Object? v) => jsonEncode(_sorted(v));

Object? _sorted(Object? v) {
  if (v is Map) {
    final keys = v.keys.map((k) => '$k').toList()..sort();
    return {for (final k in keys) k: _sorted(v[k])};
  }
  if (v is List) return v.map(_sorted).toList();
  return v;
}

bool sameSnapshot(SyncSnapshot a, SyncSnapshot b) => canonicalJson(a) == canonicalJson(b);

/// دمج ثلاثي: [base] آخر ما اتفق عليه الهاتفان، و[local] ما في هذا الهاتف الآن،
/// و[remote] ما في الحساب الآن. ما تغيّر في جهة واحدة يؤخذ منها، وما تغيّر في
/// الجهتين يُحسم لصالح [localWins]، إلا سجلات الأيام فيؤخذ منها الأكثر قراءة.
/// الحذف في جهة يُقبل ما لم تعدّل الجهة الأخرى الصف نفسه.
SyncSnapshot mergeSnapshots(SyncSnapshot base, SyncSnapshot local, SyncSnapshot remote, {required bool localWins}) {
  final bt = _tables(base), lt = _tables(local), rt = _tables(remote);
  final names = {...bt.keys, ...lt.keys, ...rt.keys}.toList()..sort();
  final out = <String, List<Map<String, dynamic>>>{};
  for (final t in names) {
    final b = _index(t, bt[t]), l = _index(t, lt[t]), r = _index(t, rt[t]);
    final keys = <String>{...l.keys, ...r.keys, ...b.keys};
    final rows = <Map<String, dynamic>>[];
    for (final k in keys) {
      final v = _pick(b[k], l[k], r[k], localWins, (x, y) => _resolveRow(t, x, y, localWins));
      if (v != null) rows.add(v);
    }
    rows.sort((x, y) => rowKey(t, x).compareTo(rowKey(t, y)));
    out[t] = rows;
  }
  // حذف الصفوف التي بقيت بلا أصل.
  for (final e in _parents.entries) {
    final rows = out[e.key];
    final parent = out[e.value.$2];
    if (rows == null || parent == null) continue;
    final ids = {for (final p in parent) '${p['id']}'};
    rows.removeWhere((r) => !ids.contains('${r[e.value.$1]}'));
  }

  // إنجاز سُجّل في الهاتفين لليوم نفسه (ختم الكتاب نفسه مثلاً): يبقى الأقدم رقماً.
  final ach = out['achievements'];
  if (ach != null) {
    final seen = <String>{};
    ach.removeWhere((r) => !seen.add('${r['kind']}|${r['ref']}|${'${r['finished_at'] ?? ''}'.padRight(10).substring(0, 10)}'));
  }

  final bp = _prefs(base), lp = _prefs(local), rp = _prefs(remote);
  final prefs = <String, dynamic>{};
  for (final k in {...lp.keys, ...rp.keys, ...bp.keys}) {
    final v = _pick(bp[k], lp[k], rp[k], localWins, (x, y) => localWins ? x : y);
    if (v != null) prefs[k] = v;
  }
  final sortedPrefs = {for (final k in prefs.keys.toList()..sort()) k: prefs[k]};
  return {'tables': out, 'prefs': sortedPrefs};
}

T? _pick<T>(T? b, T? l, T? r, bool localWins, T Function(T, T) resolve) {
  final cb = canonicalJson(b), cl = canonicalJson(l), cr = canonicalJson(r);
  if (cl == cr) return l;
  if (cl == cb) return r; // لم يتغير هنا: خذ ما في الحساب (قد يكون حذفاً).
  if (cr == cb) return l; // لم يتغير في الحساب: خذ ما هنا.
  // تغيّر في الجهتين.
  if (l == null) return r; // حُذف هنا وعُدّل هناك: التعديل أولى.
  if (r == null) return l;
  return resolve(l, r);
}

Map<String, dynamic> _resolveRow(String table, Map<String, dynamic> l, Map<String, dynamic> r, bool localWins) {
  final win = Map<String, dynamic>.from(localWins ? l : r);
  if (_logTables.contains(table)) {
    for (final k in win.keys.toList()) {
      final a = l[k], b = r[k];
      if (k.endsWith('count') || k.endsWith('done') || k == 'excused') {
        if (a is num && b is num) win[k] = a > b ? a : b;
      }
    }
  }
  return win;
}

Map<String, List> _tables(SyncSnapshot s) =>
    Map<String, List>.from((s['tables'] as Map?)?.map((k, v) => MapEntry('$k', v as List)) ?? const {});

Map<String, dynamic> _prefs(SyncSnapshot s) => Map<String, dynamic>.from((s['prefs'] as Map?) ?? const {});

Map<String, Map<String, dynamic>> _index(String table, List? rows) => {
      for (final r in rows ?? const []) rowKey(table, r as Map): Map<String, dynamic>.from(r),
    };
