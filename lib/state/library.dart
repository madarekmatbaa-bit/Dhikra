import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:flutter/material.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:pdfrx/pdfrx.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite/sqflite.dart';

import '../services/notifications.dart';
import '../util/arabic.dart';
import 'achievements.dart';
import 'text_book.dart';

class Book {
  final int id;
  final String title;
  final String filePath;
  final int pages;
  final int perDay;
  final int position; // أول صفحة لم تُقرأ بعد
  final int lastPage; // آخر صفحة فُتحت
  final String addedAt;
  final String? shelf;
  final String? finishedAt;
  final String? kind; // null أو 'pdf' لملفات PDF، و'text' للكتب النصية (الشاملة وEPUB)
  final String? author;
  final String? source; // 'shamela:1681' أو 'epub'
  const Book(this.id, this.title, this.filePath, this.pages, this.perDay, this.position, this.lastPage, this.addedAt,
      {this.shelf, this.finishedAt, this.kind, this.author, this.source});

  bool get isText => kind == 'text';
  /// ورد يومي بعدد صفحات، أو قراءة حرة (perDay = 0) تحفظ أين وصل فقط.
  bool get hasWird => perDay > 0;
  int? get shamelaId => source != null && source!.startsWith('shamela:') ? int.tryParse(source!.substring(8)) : null;

  bool get finished => position > pages;
  bool get fileExists => File(filePath).existsSync();
  double get progress => pages == 0 ? 0 : ((position - 1) / pages).clamp(0, 1).toDouble();

  factory Book.fromRow(Map<String, Object?> r) => Book(
        r['id'] as int,
        r['title'] as String,
        r['file_path'] as String,
        r['pages'] as int,
        r['per_day'] as int,
        r['position'] as int,
        r['last_page'] as int,
        r['added_at'] as String,
        shelf: r['shelf'] as String?,
        finishedAt: r['finished_at'] as String?,
        kind: r['kind'] as String?,
        author: r['author'] as String?,
        source: r['source'] as String?,
      );
}

class BookLog {
  final String date;
  final int fromPos;
  final int toPos;
  final int readCount;
  final bool done;
  const BookLog(this.date, this.fromPos, this.toPos, this.readCount, this.done);
  int get target => toPos - fromPos + 1;

  factory BookLog.fromRow(Map<String, Object?> r) => BookLog(
        r['date'] as String,
        r['from_pos'] as int,
        r['to_pos'] as int,
        r['read_count'] as int,
        r['done'] == 1,
      );
}

/// المكتبة: كتب PDF يرفعها المستخدم، لكل كتاب ورد يومي بالصفحات.
class Library {
  final Database Function() userDb;
  final SharedPreferences Function() prefs;
  final DateTime Function() clock;
  final VoidCallback changed;
  final Future<void> Function() reschedule;
  Library({
    required this.userDb,
    required this.prefs,
    required this.clock,
    required this.changed,
    required this.reschedule,
  });

  List<Book> books = [];
  final Map<int, List<BookLog>> _logs = {};

  String get _today => dateKey(clock());

  Future<void> load() async {
    books = (await userDb().query('books', orderBy: 'added_at')).map(Book.fromRow).toList();
    _logs.clear();
    for (final r in await userDb().query('book_logs', orderBy: 'date')) {
      final id = r['book_id'] as int;
      _logs.putIfAbsent(id, () => []).add(BookLog.fromRow(r));
    }
    await ensureToday(notify: false);
  }

  /// الكتب التي لها ورد اليوم.
  List<Book> get wirdBooks => books.where((b) => !b.finished && b.hasWird).toList();

  Book? byId(int id) => books.where((b) => b.id == id).firstOrNull;
  List<BookLog> logsOf(int id) => _logs[id] ?? const [];

  BookLog? todayOf(int id) {
    for (final l in logsOf(id).reversed) {
      if (l.date == _today) return l;
    }
    return null;
  }

  Future<void> _putLog(int bookId, BookLog l) async {
    await userDb().insert(
      'book_logs',
      {
        'book_id': bookId,
        'date': l.date,
        'from_pos': l.fromPos,
        'to_pos': l.toPos,
        'read_count': l.readCount,
        'done': l.done ? 1 : 0,
      },
      conflictAlgorithm: ConflictAlgorithm.replace,
    );
    final list = _logs.putIfAbsent(bookId, () => [])..removeWhere((x) => x.date == l.date);
    list
      ..add(l)
      ..sort((a, b) => a.date.compareTo(b.date));
  }

  Future<void> ensureToday({bool notify = true}) async {
    var added = false;
    for (final b in books) {
      if (b.finished || !b.hasWird || todayOf(b.id) != null) continue;
      await _putLog(b.id, BookLog(_today, b.position, min(b.position + b.perDay - 1, b.pages), 0, false));
      added = true;
    }
    if (added && notify) changed();
  }

  /// ينسخ ملف PDF إلى مجلد التطبيق ويضيفه للمكتبة.
  Future<Book> addBook(String sourcePath, String title, {int perDay = 10, String? shelf, bool alreadyRead = false}) async {
    final dir = Directory(p.join((await getApplicationDocumentsDirectory()).path, 'books'));
    await dir.create(recursive: true);
    final dest = p.join(dir.path, 'book_${DateTime.now().millisecondsSinceEpoch}.pdf');
    await File(sourcePath).copy(dest);
    final pages = await countPages(dest);
    final id = await userDb().insert('books', {
      'title': title,
      'file_path': dest,
      'pages': pages,
      'per_day': perDay,
      'position': alreadyRead ? pages + 1 : 1,
      'last_page': 1,
      'added_at': clock().toIso8601String(),
      'shelf': shelf,
      'finished_at': alreadyRead ? clock().toIso8601String() : null,
    });
    await load();
    changed();
    return byId(id)!;
  }

  /// يضيف كتاباً نصياً جاهزاً في [path] (من الشاملة أو EPUB).
  Future<Book> addTextBook(String path, String title, int pages,
      {String? author, String? source, int perDay = 10, String? shelf, bool alreadyRead = false}) async {
    final id = await userDb().insert('books', {
      'title': title,
      'file_path': path,
      'pages': pages,
      'per_day': perDay,
      'position': alreadyRead ? pages + 1 : 1,
      'last_page': 1,
      'added_at': clock().toIso8601String(),
      'shelf': shelf,
      'finished_at': alreadyRead ? clock().toIso8601String() : null,
      'kind': 'text',
      'author': author,
      'source': source,
    });
    await load();
    changed();
    return byId(id)!;
  }

  Book? bySource(String source) => books.where((b) => b.source == source).firstOrNull;

  /// يربط كتاباً نصياً بملف جديد بعد تنزيله من جديد.
  Future<void> relinkText(Book b, String path, int pages) async {
    await userDb().update('books', {'file_path': path, 'pages': pages}, where: 'id = ?', whereArgs: [b.id]);
    await load();
    changed();
  }

  static Future<int> countPages(String path) async {
    await pdfrxFlutterInitialize();
    final doc = await PdfDocument.openFile(path);
    try {
      return doc.pages.length;
    } finally {
      await doc.dispose();
    }
  }

  /// يربط الكتاب بملف جديد (مثلاً بعد استعادة نسخة احتياطية على هاتف آخر).
  Future<void> relink(Book b, String sourcePath) async {
    final dir = Directory(p.join((await getApplicationDocumentsDirectory()).path, 'books'));
    await dir.create(recursive: true);
    final dest = p.join(dir.path, 'book_${DateTime.now().millisecondsSinceEpoch}.pdf');
    await File(sourcePath).copy(dest);
    final pages = await countPages(dest);
    await userDb().update('books', {'file_path': dest, 'pages': pages}, where: 'id = ?', whereArgs: [b.id]);
    await load();
    changed();
  }

  Future<void> update(Book b, {String? title, int? perDay, int? position}) async {
    await userDb().update(
      'books',
      {'title': ?title, 'per_day': ?perDay, 'position': ?position},
      where: 'id = ?',
      whereArgs: [b.id],
    );
    await load();
    final nb = byId(b.id)!;
    final t = todayOf(b.id);
    if (t != null && !t.done && nb.hasWird && (perDay != null || position != null)) {
      final from = position ?? t.fromPos;
      await _putLog(b.id, BookLog(t.date, from, min(from + nb.perDay - 1, nb.pages), t.readCount, false));
    } else if (t != null && !nb.hasWird) {
      // صار قراءة حرة: لا ورد اليوم.
      await userDb().delete('book_logs', where: 'book_id = ? AND date = ?', whereArgs: [b.id, t.date]);
      _logs[b.id]?.removeWhere((l) => l.date == t.date);
    } else if (t == null) {
      await ensureToday(notify: false);
    }
    changed();
  }

  Future<void> remove(Book b) async {
    await userDb().delete('book_logs', where: 'book_id = ?', whereArgs: [b.id]);
    await userDb().delete('books', where: 'id = ?', whereArgs: [b.id]);
    if (b.isText) {
      await TextBookFile.delete(b.filePath);
    } else {
      try {
        final f = File(b.filePath);
        if (f.existsSync()) await f.delete();
      } catch (_) {}
    }
    await load();
    changed();
  }

  /// يُستدعى كلما تغيّرت الصفحة في القارئ. الوصول إلى صفحة بعد الموضع يعني قراءة ما قبلها.
  Future<void> pageViewed(Book b, int page) async {
    final cur = byId(b.id);
    if (cur == null) return;
    final values = <String, Object?>{'last_page': page};
    // نعدّ الصفحة مقروءة حين ينتقل القارئ إلى التي بعدها، أو حين يصل إلى آخر الكتاب.
    final readUpTo = page >= cur.pages ? cur.pages : page - 1;
    var newPos = cur.position;
    if (readUpTo >= cur.position && readUpTo - cur.position < 50) newPos = readUpTo + 1;
    if (newPos != cur.position) values['position'] = newPos;
    final finishing = newPos > cur.pages && cur.finishedAt == null;
    if (finishing) values['finished_at'] = clock().toIso8601String();
    await userDb().update('books', values, where: 'id = ?', whereArgs: [b.id]);
    if (newPos != cur.position) {
      await ensureToday(notify: false);
      final t = todayOf(b.id);
      if (t != null) {
        final read = t.readCount + (newPos - cur.position);
        await _putLog(b.id, BookLog(t.date, t.fromPos, t.toPos, read, t.done || newPos > t.toPos));
      }
    }
    if (finishing) await _recordFinish(cur, values['finished_at'] as String);
    books = (await userDb().query('books', orderBy: 'added_at')).map(Book.fromRow).toList();
    if (newPos != cur.position) changed();
  }

  /// «قرأت ورد اليوم» يدوياً، لمن يقرأ من نسخة ورقية.
  Future<void> markTodayDone(Book b) async {
    final t = todayOf(b.id);
    if (t == null) return;
    final newPos = max(b.position, t.toPos + 1);
    final finishing = newPos > b.pages && b.finishedAt == null;
    final at = clock().toIso8601String();
    await userDb().update('books', {'position': newPos, 'finished_at': ?(finishing ? at : null)},
        where: 'id = ?', whereArgs: [b.id]);
    await _putLog(b.id, BookLog(t.date, t.fromPos, t.toPos, max(t.readCount, t.target), true));
    if (finishing) await _recordFinish(b, at);
    books = (await userDb().query('books', orderBy: 'added_at')).map(Book.fromRow).toList();
    changed();
  }

  int streakOf(int id) {
    final ok = {for (final l in logsOf(id)) if (l.done) l.date};
    var d = dateOnly(clock());
    if (!ok.contains(dateKey(d))) d = d.subtract(const Duration(days: 1));
    var n = 0;
    while (ok.contains(dateKey(d))) {
      n++;
      d = d.subtract(const Duration(days: 1));
    }
    return n;
  }

  DateTime? finishDate(Book b) {
    if (b.finished || !b.hasWird) return null;
    final left = b.pages - b.position + 1;
    return dateOnly(clock()).add(Duration(days: (left / max(1, b.perDay)).ceil() - 1));
  }

  // ---------- الرفوف ----------

  /// الرفوف بالترتيب الذي أنشأها به المستخدم، مع أي رف عليه كتب.
  List<String> get shelves {
    List<String> saved;
    try {
      saved = (jsonDecode(prefs().getString('library_shelves') ?? '[]') as List).cast<String>();
    } catch (_) {
      saved = [];
    }
    for (final b in books) {
      if (b.shelf != null && !saved.contains(b.shelf)) saved.add(b.shelf!);
    }
    return saved;
  }

  Future<void> _saveShelves(List<String> l) => prefs().setString('library_shelves', jsonEncode(l));

  Future<void> addShelf(String name) async {
    final n = name.trim();
    if (n.isEmpty || shelves.contains(n)) return;
    await _saveShelves([...shelves, n]);
    changed();
  }

  Future<void> renameShelf(String old, String name) async {
    final n = name.trim();
    if (n.isEmpty || n == old) return;
    await _saveShelves([for (final x in shelves) if (x != n) x == old ? n : x]);
    await userDb().update('books', {'shelf': n}, where: 'shelf = ?', whereArgs: [old]);
    await load();
    changed();
  }

  /// يحذف الرف وتبقى كتبه في المكتبة بلا رف.
  Future<void> deleteShelf(String name) async {
    await userDb().update('books', {'shelf': null}, where: 'shelf = ?', whereArgs: [name]);
    await load();
    await _saveShelves([for (final x in shelves) if (x != name) x]);
    changed();
  }

  Future<void> moveShelf(String name, int delta) async {
    final l = shelves;
    final i = l.indexOf(name);
    final j = i + delta;
    if (i < 0 || j < 0 || j >= l.length) return;
    l[i] = l[j];
    l[j] = name;
    await _saveShelves(l);
    changed();
  }

  Future<void> setShelf(Book b, String? shelf) async {
    if (shelf != null) await addShelf(shelf);
    await userDb().update('books', {'shelf': shelf}, where: 'id = ?', whereArgs: [b.id]);
    await load();
    changed();
  }

  // ---------- قرأته ----------

  /// يعلّم الكتاب مقروءاً كله، فيتوقف ورده.
  Future<void> markFinished(Book b) async {
    final at = clock().toIso8601String();
    await userDb().update('books', {'position': b.pages + 1, 'finished_at': at}, where: 'id = ?', whereArgs: [b.id]);
    final t = todayOf(b.id);
    if (t != null && !t.done) {
      await _putLog(b.id, BookLog(t.date, t.fromPos, t.toPos, t.readCount, true));
    }
    if (b.finishedAt == null) await _recordFinish(b, at);
    await load();
    changed();
  }

  /// يضع الكتاب في سجل الإنجازات. يبقى فيه ولو حُذف الكتاب أو أُعيدت قراءته.
  Future<void> _recordFinish(Book b, String at) async {
    await AchievementLog.bookFinished(
        userDb(), {'id': b.id, 'title': b.title, 'author': b.author, 'pages': b.pages, 'added_at': b.addedAt}, at);
    await onAchievement?.call();
  }

  /// يُستدعى بعد تسجيل إنجاز جديد، ليحدّث من يعرض السجل.
  Future<void> Function()? onAchievement;

  /// يعيد الكتاب إلى القراءة من أوله.
  Future<void> restart(Book b) async {
    await userDb().update('books', {'position': 1, 'last_page': 1, 'finished_at': null},
        where: 'id = ?', whereArgs: [b.id]);
    await userDb().delete('book_logs', where: 'book_id = ? AND date = ?', whereArgs: [b.id, _today]);
    _logs[b.id]?.removeWhere((l) => l.date == _today);
    await load();
    changed();
  }

  /// طريقة العرض المفضلة لكل كتاب: نص مفرّغ (افتراضياً) أو صور الصفحات.
  bool textMode(int id) => prefs().getBool('book_text_$id') ?? true;
  Future<void> setTextMode(int id, bool v) => prefs().setBool('book_text_$id', v);

  TimeOfDay? get reminder => parseTime(prefs().getString('library_reminder'));

  Future<void> setReminder(TimeOfDay? t) async {
    if (t == null) {
      await prefs().remove('library_reminder');
    } else {
      await prefs().setString('library_reminder', timeKey(t));
      await Reminders.requestPermission();
    }
    changed();
    await reschedule();
  }
}
