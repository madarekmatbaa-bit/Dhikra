import 'dart:io';

import 'package:sqflite/sqflite.dart';

import '../util/arabic.dart';
import '../util/shamela.dart';

/// صفحة من كتاب نصي (مستورد من الشاملة أو من ملف EPUB).
class TextPage {
  final int n; // الترتيب في الكتاب من 1
  final String? part;
  final String? printed;
  final String body;
  final String notes;
  const TextPage(this.n, this.part, this.printed, this.body, this.notes);

  /// «ج 2 · ص 45» أو «ص 45» أو «صفحة 12».
  String get label {
    if (printed == null) return 'صفحة $n';
    final p = cleanPart(part);
    return p == null ? 'ص $printed' : 'ج $p · ص $printed';
  }
}

class TextHit {
  final int n;
  final String label;
  final String snippet;
  const TextHit(this.n, this.label, this.snippet);
}

/// ملف الكتاب النصي: قاعدة SQLite صغيرة لكل كتاب، فيها الصفحات والفهرس وبطاقة الكتاب.
/// نُبقي نسخة مطبّعة من كل صفحة (بلا حركات، بهمزات موحدة) للبحث السريع.
class TextBookFile {
  static final _open = <String, Future<Database>>{};

  static Future<Database> open(String path) => _open.putIfAbsent(
        path,
        () => openDatabase(path, version: 1, onCreate: (db, v) async {
          final b = db.batch();
          b.execute('CREATE TABLE meta(key TEXT PRIMARY KEY, value TEXT)');
          b.execute('''CREATE TABLE pages(n INTEGER PRIMARY KEY, part TEXT, printed TEXT,
            body TEXT NOT NULL, notes TEXT NOT NULL DEFAULT '', norm TEXT NOT NULL)''');
          b.execute('CREATE TABLE toc(seq INTEGER PRIMARY KEY, level INTEGER NOT NULL, title TEXT NOT NULL, n INTEGER NOT NULL)');
          await b.commit(noResult: true);
        }),
      );

  static Future<void> close(String path) async {
    final f = _open.remove(path);
    if (f != null) {
      try {
        await (await f).close();
      } catch (_) {}
    }
  }

  /// يحذف الملف بعد إغلاقه.
  static Future<void> delete(String path) async {
    await close(path);
    for (final p in [path, '$path-journal', '$path-wal', '$path-shm']) {
      try {
        final f = File(p);
        if (f.existsSync()) await f.delete();
      } catch (_) {}
    }
  }

  static Future<void> setMeta(String path, Map<String, String?> values) async {
    final db = await open(path);
    final b = db.batch();
    values.forEach((k, v) {
      if (v == null) return;
      b.insert('meta', {'key': k, 'value': v}, conflictAlgorithm: ConflictAlgorithm.replace);
    });
    await b.commit(noResult: true);
  }

  static Future<Map<String, String>> meta(String path) async {
    final db = await open(path);
    return {for (final r in await db.query('meta')) r['key'] as String: (r['value'] as String?) ?? ''};
  }

  static Future<void> setToc(String path, List<TocEntry> toc) async {
    final db = await open(path);
    await db.transaction((tx) async {
      await tx.delete('toc');
      final b = tx.batch();
      for (final (i, e) in toc.indexed) {
        b.insert('toc', {'seq': i, 'level': e.level, 'title': e.title, 'n': e.page});
      }
      await b.commit(noResult: true);
    });
  }

  static Future<List<TocEntry>> toc(String path) async {
    final db = await open(path);
    return [
      for (final r in await db.query('toc', orderBy: 'seq'))
        TocEntry(r['level'] as int, r['title'] as String, r['n'] as int),
    ];
  }

  static Future<void> putPages(String path, List<TextPage> pages) async {
    final db = await open(path);
    final b = db.batch();
    for (final p in pages) {
      b.insert(
        'pages',
        {
          'n': p.n,
          'part': p.part,
          'printed': p.printed,
          'body': p.body,
          'notes': p.notes,
          'norm': normalizeArabic('${p.body}\n${p.notes}'),
        },
        conflictAlgorithm: ConflictAlgorithm.replace,
      );
    }
    await b.commit(noResult: true);
  }

  static Future<Set<int>> pageNumbers(String path) async {
    final db = await open(path);
    return {for (final r in await db.rawQuery('SELECT n FROM pages')) r['n'] as int};
  }

  static Future<int> pageCount(String path) async {
    final db = await open(path);
    return Sqflite.firstIntValue(await db.rawQuery('SELECT COUNT(*) FROM pages')) ?? 0;
  }

  static Future<TextPage?> page(String path, int n) async {
    final db = await open(path);
    final r = await db.query('pages', columns: ['n', 'part', 'printed', 'body', 'notes'], where: 'n = ?', whereArgs: [n]);
    if (r.isEmpty) return null;
    final x = r.first;
    return TextPage(n, x['part'] as String?, x['printed'] as String?, x['body'] as String, x['notes'] as String);
  }

  /// تسمية كل صفحة (الجزء والصفحة المطبوعة) لعرضها في الفهرس ونتائج البحث.
  static Future<Map<int, String>> labels(String path) async {
    final db = await open(path);
    return {
      for (final r in await db.query('pages', columns: ['n', 'part', 'printed']))
        r['n'] as int: TextPage(r['n'] as int, r['part'] as String?, r['printed'] as String?, '', '').label,
    };
  }

  /// بحث بكل كلمات العبارة (بلا حركات، والهمزات موحدة).
  static Future<List<TextHit>> search(String path, String query, {int limit = 40}) async {
    final words = searchWords(query);
    if (words.isEmpty) return const [];
    final db = await open(path);
    final where = List.filled(words.length, "norm LIKE ? ESCAPE '\\'").join(' AND ');
    final rows = await db.query(
      'pages',
      columns: ['n', 'part', 'printed', 'norm'],
      where: where,
      whereArgs: [for (final w in words) '%${_escapeLike(w)}%'],
      orderBy: 'n',
      limit: limit,
    );
    return [
      for (final r in rows)
        TextHit(
          r['n'] as int,
          TextPage(r['n'] as int, r['part'] as String?, r['printed'] as String?, '', '').label,
          snippetAround(r['norm'] as String, words.first),
        ),
    ];
  }
}

List<String> searchWords(String query) =>
    normalizeArabic(query).split(' ').where((w) => w.runes.length >= 2).toList();

String _escapeLike(String s) => s.replaceAll('\\', '\\\\').replaceAll('%', '\\%').replaceAll('_', '\\_');

/// مقتطف حول أول موضع للكلمة.
String snippetAround(String text, String word, {int radius = 70}) {
  final i = text.indexOf(word);
  if (i < 0) return text.length > radius * 2 ? '${text.substring(0, radius * 2)}…' : text;
  var from = (i - radius).clamp(0, text.length);
  var to = (i + word.length + radius).clamp(0, text.length);
  final sp1 = text.lastIndexOf(' ', from);
  if (from > 0 && sp1 >= 0 && i - sp1 < radius + 20) from = sp1 + 1;
  final sp2 = text.indexOf(' ', to);
  if (to < text.length && sp2 >= 0 && sp2 - to < 20) to = sp2;
  return '${from > 0 ? '…' : ''}${text.substring(from, to).replaceAll('\n', ' ')}${to < text.length ? '…' : ''}';
}
