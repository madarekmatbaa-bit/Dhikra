import 'package:sqflite/sqflite.dart';

import '../util/arabic.dart';

/// إنجاز واحد: كتاب أتمّه، أو ختمة قرآن، أو كتاب حديث ختمه.
/// يُحفظ العنوان مع الإنجاز، فيبقى في السجل ولو حُذف الكتاب من المكتبة أو أُعيدت قراءته.
class Achievement {
  final int? id;
  final String kind; // 'book' | 'quran' | 'hadith'
  final String? ref; // رقم الكتاب، أو رقم ورد القرآن، أو اسم كتاب الحديث
  final String title;
  final String? subtitle; // المؤلف، أو اسم الورد
  final int amount; // عدد الصفحات أو الأحاديث
  final String? startedAt;
  final String finishedAt;
  final String? note;
  const Achievement({
    this.id,
    required this.kind,
    this.ref,
    required this.title,
    this.subtitle,
    this.amount = 0,
    this.startedAt,
    required this.finishedAt,
    this.note,
  });

  DateTime get finished => DateTime.parse(finishedAt);
  DateTime? get started => startedAt == null ? null : DateTime.tryParse(startedAt!);

  /// عدد الأيام من البدء إلى الإتمام، إن عُرف البدء.
  int? get days {
    final s = started;
    if (s == null) return null;
    final d = dateOnly(finished).difference(dateOnly(s)).inDays + 1;
    return d < 1 ? 1 : d;
  }

  String get unitWord => kind == 'hadith' ? hadithWord(amount) : pagesWord(amount);

  Map<String, Object?> toRow() => {
        'kind': kind,
        'ref': ref,
        'title': title,
        'subtitle': subtitle,
        'amount': amount,
        'started_at': startedAt,
        'finished_at': finishedAt,
        'note': note,
      };

  factory Achievement.fromRow(Map<String, Object?> r) => Achievement(
        id: r['id'] as int?,
        kind: r['kind'] as String,
        ref: r['ref'] as String?,
        title: r['title'] as String,
        subtitle: r['subtitle'] as String?,
        amount: (r['amount'] as int?) ?? 0,
        startedAt: r['started_at'] as String?,
        finishedAt: r['finished_at'] as String,
        note: r['note'] as String?,
      );
}

String pagesWord(int n) {
  if (n == 1) return 'صفحة واحدة';
  if (n == 2) return 'صفحتان';
  if (n >= 3 && n <= 10) return '$n صفحات';
  return '$n صفحة';
}

String booksWord(int n) {
  if (n == 0) return 'لا كتب';
  if (n == 1) return 'كتاب واحد';
  if (n == 2) return 'كتابان';
  if (n >= 3 && n <= 10) return '$n كتب';
  return '$n كتاباً';
}

String khatmasWord(int n) {
  if (n == 1) return 'ختمة واحدة';
  if (n == 2) return 'ختمتان';
  if (n >= 3 && n <= 10) return '$n ختمات';
  return '$n ختمة';
}

/// سجل الإنجازات في قاعدة بيانات المستخدم (جدول achievements).
class AchievementLog {
  static const table = 'achievements';

  static Future<void> createTable(DatabaseExecutor db) => db.execute('''CREATE TABLE IF NOT EXISTS $table(
      id INTEGER PRIMARY KEY AUTOINCREMENT, kind TEXT NOT NULL, ref TEXT, title TEXT NOT NULL, subtitle TEXT,
      amount INTEGER NOT NULL DEFAULT 0, started_at TEXT, finished_at TEXT NOT NULL, note TEXT)''');

  /// يملأ السجل أول مرة بالكتب التي أُتمّت قبل وجوده، ثم بختمات الحديث المحفوظة عدداً فقط.
  static Future<void> backfillBooks(DatabaseExecutor db) async {
    final rows = await db.query('books', where: 'finished_at IS NOT NULL');
    for (final r in rows) {
      final id = r['id'] as int;
      final seen = await db.query(table, where: "kind = 'book' AND ref = ?", whereArgs: ['$id'], limit: 1);
      if (seen.isNotEmpty) continue;
      // ما أُضيف «مقروءاً سابقاً» يحمل تاريخ إضافته، فلا يُعدّ إنجازاً في ذلك اليوم.
      final fin = r['finished_at'] as String, added = r['added_at'] as String;
      if (fin.length >= 16 && added.length >= 16 && fin.substring(0, 16) == added.substring(0, 16)) continue;
      await db.insert(table, {
        'kind': 'book',
        'ref': '$id',
        'title': r['title'],
        'subtitle': r['author'],
        'amount': r['pages'],
        'started_at': await _firstLog(db, id) ?? r['added_at'],
        'finished_at': r['finished_at'],
      });
    }
  }

  static Future<String?> _firstLog(DatabaseExecutor db, int bookId) async {
    final r = await db.rawQuery(
        'SELECT MIN(date) AS d FROM book_logs WHERE book_id = ? AND read_count > 0', [bookId]);
    return r.isEmpty ? null : r.first['d'] as String?;
  }

  static Future<List<Achievement>> all(DatabaseExecutor db) async =>
      (await db.query(table, orderBy: 'finished_at DESC, id DESC')).map(Achievement.fromRow).toList();

  static Future<int> add(DatabaseExecutor db, Achievement a) => db.insert(table, a.toRow());

  static Future<void> update(DatabaseExecutor db, Achievement a) =>
      db.update(table, a.toRow(), where: 'id = ?', whereArgs: [a.id]);

  static Future<void> delete(DatabaseExecutor db, int id) => db.delete(table, where: 'id = ?', whereArgs: [id]);

  /// يسجّل إتمام كتاب من المكتبة. البدء هو أول يوم قرأ فيه منه بعد آخر إتمام له.
  static Future<void> bookFinished(DatabaseExecutor db, Map<String, Object?> book, String at) async {
    final id = book['id'] as int;
    final last = await db.query(table,
        where: "kind = 'book' AND ref = ?", whereArgs: ['$id'], orderBy: 'finished_at DESC', limit: 1);
    final lastAt = last.isEmpty ? null : last.first['finished_at'] as String;
    // نقرتان متتاليتان على «قرأته» أو إعادة فتح آخر صفحة لا تسجّلان الكتاب مرتين في اليوم نفسه.
    if (lastAt != null && lastAt.substring(0, 10) == at.substring(0, 10)) return;
    final r = await db.rawQuery(
        'SELECT MIN(date) AS d FROM book_logs WHERE book_id = ? AND read_count > 0 AND date > ?',
        [id, lastAt == null ? '' : lastAt.substring(0, 10)]);
    final started = (r.isEmpty ? null : r.first['d'] as String?) ?? (lastAt == null ? book['added_at'] as String? : null);
    await add(
      db,
      Achievement(
        kind: 'book',
        ref: '$id',
        title: book['title'] as String,
        subtitle: book['author'] as String?,
        amount: book['pages'] as int,
        startedAt: started,
        finishedAt: at,
      ),
    );
  }

  /// يسجّل ختمة قرآن أو كتاب حديث. البدء هو [startedAt]، أو الختمة السابقة للمصدر نفسه إن كانت بعده.
  static Future<void> khatma(DatabaseExecutor db,
      {required String kind, required String ref, required String title, String? subtitle, required int amount,
      String? startedAt, required String at}) async {
    var started = startedAt;
    final last = await db.query(table,
        where: 'kind = ? AND ref = ?', whereArgs: [kind, ref], orderBy: 'finished_at DESC', limit: 1);
    if (last.isNotEmpty) {
      final prev = last.first['finished_at'] as String;
      if (started == null || prev.compareTo(started) > 0) started = prev;
    }
    await add(
      db,
      Achievement(kind: kind, ref: ref, title: title, subtitle: subtitle, amount: amount, startedAt: started, finishedAt: at),
    );
  }

  /// يلغي آخر ختمة سُجّلت اليوم لمصدر ما (حين يلغي المستخدم «قرأت الورد»).
  static Future<void> undoToday(DatabaseExecutor db, String kind, String ref, String today) async {
    final r = await db.query(table,
        where: 'kind = ? AND ref = ? AND substr(finished_at, 1, 10) = ?',
        whereArgs: [kind, ref, today],
        orderBy: 'id DESC',
        limit: 1);
    if (r.isNotEmpty) await delete(db, r.first['id'] as int);
  }
}
