import 'dart:io';

import 'package:flutter/services.dart';
import 'package:path/path.dart' as p;
import 'package:sqflite/sqflite.dart';

import '../util/arabic.dart';

const quranPages = 604;

class Sura {
  final int id;
  final String name;
  final int ayat;
  final int firstPage;
  const Sura(this.id, this.name, this.ayat, this.firstPage);
}

class Aya {
  final int id;
  final int sura;
  final int aya;
  final int page;
  final int juz;
  final String text;

  /// النص الإملائي المجرد من التشكيل، للبحث.
  final String plain;

  /// النص الإملائي المشكول (Tanzil) بالكتابة التي يخرجها نموذج التسميع، لمتابعة التلاوة.
  final String voweled;

  /// أصوات الآية كما تُتلى (وصلاً، وآخرها وقفاً): كلمة صوتية لكل كلمة معروضة، لمتابعة التلاوة.
  final String phon;
  const Aya(this.id, this.sura, this.aya, this.page, this.juz, this.text,
      {this.plain = '', this.voweled = '', this.phon = ''});
}

/// سطر من صفحة مصحف المدينة: ترويسة سورة، أو بسملة، أو مدى من كلمات الآيات.
///
/// الكلمات مرقّمة في كل آية من 0، ورقم الآية نفسه «كلمة» أخيرة رقمها عدد كلماتها،
/// فقد يقع رقم الآية وحده أول السطر التالي كما في المصحف المطبوع.
class MushafLine {
  final int line;

  /// h ترويسة، b بسملة، t نص.
  final String kind;
  final int sura;
  final int fromAya, fromWord, toAya, toWord;
  const MushafLine(this.line, this.kind,
      {this.sura = 0, this.fromAya = 0, this.fromWord = 0, this.toAya = 0, this.toWord = 0});

  bool get isText => kind == 't';
}

/// نص المصحف من مجمع الملك فهد لطباعة المصحف الشريف (رواية حفص، الإصدار 18).
/// يُنسخ من ملفات التطبيق عند أول تشغيل، وهو للقراءة فقط.
class QuranDb {
  static const _version = 4;
  late final Database _db;
  late final List<Sura> suras;
  late final String source;

  /// أول صفحة في كل جزء، juzStart[0] للجزء الأول.
  late final List<int> juzStart;

  /// نص البسملة كما في أول الفاتحة، دون رقم الآية.
  late final String basmala;
  late final String basmalaPlain;
  late final String basmalaVoweled;
  late final String basmalaPhon;

  final _pageCache = <int, List<Aya>>{};

  Future<void> open() async {
    final dir = await getDatabasesPath();
    final path = p.join(dir, 'quran_v$_version.db');
    for (var v = 1; v < _version; v++) {
      final old = File(p.join(dir, 'quran_v$v.db'));
      if (old.existsSync()) await old.delete();
    }
    if (!File(path).existsSync()) {
      await Directory(dir).create(recursive: true);
      final data = await rootBundle.load('assets/data/quran.db');
      final tmp = '$path.tmp';
      await File(tmp).writeAsBytes(data.buffer.asUint8List(data.offsetInBytes, data.lengthInBytes), flush: true);
      await File(tmp).rename(path);
    }
    _db = await openDatabase(path, readOnly: true);
    final rows = await _db.query('suras', orderBy: 'id');
    suras = [
      for (final r in rows) Sura(r['id'] as int, r['name'] as String, r['ayat'] as int, r['first_page'] as int),
    ];
    final j = await _db.rawQuery('SELECT juz, MIN(page) AS p FROM ayat GROUP BY juz ORDER BY juz');
    juzStart = [for (final r in j) r['p'] as int];
    final m = await _db.query('meta', where: 'key = ?', whereArgs: ['source']);
    source = m.isEmpty ? 'مجمع الملك فهد لطباعة المصحف الشريف' : m.first['value'] as String;
    final b = await _db.query('ayat', columns: ['text', 'plain'], where: 'id = 1');
    basmala = stripNumber(b.first['text'] as String);
    basmalaPlain = b.first['plain'] as String;
    basmalaVoweled = (await _db.query('voweled', where: 'id = 1')).first['text'] as String;
    basmalaPhon = (await _db.query('phon', where: 'id = 1')).first['words'] as String;
  }

  static String stripNumber(String t) => t.replaceFirst(RegExp(r'[  ]*[٠-٩]+$'), '');

  Future<List<Aya>> page(int n) async {
    final c = _pageCache[n];
    if (c != null) return c;
    final rows = await _db.rawQuery(
        'SELECT a.*, v.text AS voweled, f.words AS phon FROM ayat a JOIN voweled v ON v.id = a.id '
        'JOIN phon f ON f.id = a.id WHERE a.page = ? ORDER BY a.id',
        [n]);
    final list = [
      for (final r in rows)
        Aya(r['id'] as int, r['sura'] as int, r['aya'] as int, r['page'] as int, r['juz'] as int, r['text'] as String,
            plain: r['plain'] as String, voweled: r['voweled'] as String, phon: r['phon'] as String),
    ];
    if (_pageCache.length > 40) _pageCache.clear();
    return _pageCache[n] = list;
  }

  final _linesCache = <int, List<MushafLine>>{};

  /// أسطر الصفحة [n] كما في مصحف المدينة (15 سطراً، و8 في أول صفحتين).
  Future<List<MushafLine>> lines(int n) async {
    final c = _linesCache[n];
    if (c != null) return c;
    final rows = await _db.query('lines', where: 'page = ?', whereArgs: [n], orderBy: 'line');
    final list = [
      for (final r in rows)
        MushafLine(r['line'] as int, r['kind'] as String,
            sura: r['sura'] as int,
            fromAya: r['from_aya'] as int,
            fromWord: r['from_word'] as int,
            toAya: r['to_aya'] as int,
            toWord: r['to_word'] as int),
    ];
    if (_linesCache.length > 40) _linesCache.clear();
    return _linesCache[n] = list;
  }

  Future<Aya?> aya(int sura, int aya) async {
    final r = await _db.query('ayat', where: 'sura = ? AND aya = ?', whereArgs: [sura, aya]);
    if (r.isEmpty) return null;
    final x = r.first;
    return Aya(x['id'] as int, sura, aya, x['page'] as int, x['juz'] as int, x['text'] as String);
  }

  int juzOfPage(int page) {
    var j = 1;
    for (var i = 0; i < juzStart.length; i++) {
      if (juzStart[i] <= page) j = i + 1;
    }
    return j;
  }

  /// صفحات الجزء [juz] (من 1 إلى 30).
  List<int> juzPages(int juz) {
    final from = juzStart[juz - 1];
    final to = juz == 30 ? quranPages : juzStart[juz] - 1;
    // الجزء قد يبدأ في منتصف صفحة؛ تلك الصفحة تُحسب للجزء الذي تبدأ فيه.
    return [for (var i = from; i <= to; i++) i];
  }

  /// اسم السورة التي تبدأ بها الصفحة أو تقع فيها.
  Sura suraOfPage(int page) {
    var s = suras.first;
    for (final x in suras) {
      if (x.firstPage <= page) s = x;
    }
    return s;
  }

  Future<Aya?> ayaById(int id) async {
    final rows = await _db.query('ayat', where: 'id = ?', whereArgs: [id]);
    if (rows.isEmpty) return null;
    final r = rows.first;
    return Aya(r['id'] as int, r['sura'] as int, r['aya'] as int, r['page'] as int, r['juz'] as int, r['text'] as String,
        plain: r['plain'] as String);
  }

  /// كل الآيات (رقمها وصفحتها ونصها المشكول بكتابة النموذج)، لمعرفة موضع القارئ من كلماته.
  Future<List<(int, int, String)>> allPlain() async {
    final rows = await _db.rawQuery('SELECT a.id, a.page, v.text FROM ayat a JOIN voweled v ON v.id = a.id ORDER BY a.id');
    return [for (final r in rows) (r['id'] as int, r['page'] as int, r['text'] as String)];
  }

  /// أصوات كل الآيات بترتيب المصحف، لمعرفة موضع القارئ مما سُمع من قراءته.
  Future<List<(int, String)>> allPhon() async {
    final rows = await _db.rawQuery('SELECT id, words FROM phon ORDER BY id');
    return [for (final r in rows) (r['id'] as int, r['words'] as String)];
  }

  /// بحث بسيط في النص المجرد من التشكيل.
  Future<List<Aya>> search(String q, {int limit = 60}) async {
    final n = normalizeArabic(q);
    if (n.length < 2) return const [];
    final rows = await _db.query('ayat', where: 'plain LIKE ?', whereArgs: ['%$n%'], limit: limit, orderBy: 'id');
    return [
      for (final r in rows)
        Aya(r['id'] as int, r['sura'] as int, r['aya'] as int, r['page'] as int, r['juz'] as int, r['text'] as String,
            plain: r['plain'] as String),
    ];
  }
}
