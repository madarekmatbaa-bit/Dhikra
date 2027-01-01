import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

import '../state/text_book.dart';
import '../util/epub_import.dart';
import '../util/shamela.dart';

Future<String> booksDir() async {
  final dir = Directory(p.join((await getApplicationDocumentsDirectory()).path, 'books'));
  await dir.create(recursive: true);
  return dir.path;
}

class ImportCancelled implements Exception {
  const ImportCancelled();
}

/// تنزيل كتاب من موقع المكتبة الشاملة صفحةً صفحة إلى ملف نصي على الهاتف.
/// التنزيل يُستأنف: الصفحات المحفوظة لا تُنزَّل مرة ثانية إن انقطع.
class ShamelaImport {
  final int id;
  ShamelaImport(this.id);

  static const _parallel = 4;
  final _client = HttpClient()
    ..connectionTimeout = const Duration(seconds: 20)
    ..userAgent = 'Mozilla/5.0 (Linux; Android 14) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/120 Mobile Safari/537.36';
  bool _cancelled = false;

  ShamelaInfo? info;
  int total = 0;

  /// عدد الصفحات المحفوظة حتى الآن، وعددها الكلي.
  final progress = StreamController<(int, int)>.broadcast();

  void cancel() => _cancelled = true;

  Future<String> _get(String url) async {
    Object? last;
    for (var attempt = 0; attempt < 5; attempt++) {
      if (_cancelled) throw const ImportCancelled();
      try {
        final req = await _client.getUrl(Uri.parse(url));
        req.headers.set(HttpHeaders.acceptLanguageHeader, 'ar');
        final res = await req.close().timeout(const Duration(seconds: 40));
        final body = await res.transform(utf8.decoder).join().timeout(const Duration(seconds: 60));
        if (res.statusCode == 200) return body;
        if (res.statusCode == 404) throw HttpException('404', uri: Uri.parse(url));
        last = HttpException('HTTP ${res.statusCode}', uri: Uri.parse(url));
        // الموقع يطلب التمهّل أحياناً.
        if (res.statusCode == 429 || res.statusCode >= 500) {
          await Future.delayed(Duration(seconds: 3 * (attempt + 1)));
          continue;
        }
      } on HttpException catch (e) {
        if (e.message == '404') rethrow;
        last = e;
      } catch (e) {
        last = e;
      }
      await Future.delayed(Duration(milliseconds: 800 * (attempt + 1)));
    }
    throw last ?? const HttpException('تعذر الاتصال');
  }

  /// صفحة المؤلف وقائمة كتبه.
  Future<ShamelaAuthor> fetchAuthor(int authorId) async =>
      parseShamelaAuthor(await _get(shamelaAuthorUrl(authorId)));

  /// بطاقة الكتاب: العنوان والمؤلف والقسم.
  Future<ShamelaInfo> fetchInfo() async {
    final i = parseShamelaInfo(await _get(shamelaBookUrl(id)));
    info = i;
    return i;
  }

  static Future<String> pathFor(int id) async => p.join(await booksDir(), 'shamela_$id.sqlite');

  /// ينزّل الكتاب كله إلى [path] ويعيد عدد صفحاته.
  Future<int> download(String path) async {
    final i = info ?? await fetchInfo();
    final first = parseShamelaPage(await _get(shamelaPageUrl(id, 1)), id);
    total = first.lastPage < 1 ? 1 : first.lastPage;
    await TextBookFile.setMeta(path, {
      'source': 'shamela:$id',
      'title': i.title,
      'author': i.author,
      'category': i.category,
      'card': i.card,
      'total': '$total',
    });
    if (first.toc.isNotEmpty) await TextBookFile.setToc(path, first.toc);
    final have = await TextBookFile.pageNumbers(path);
    if (!have.contains(1)) {
      await TextBookFile.putPages(path, [_toPage(1, first)]);
      have.add(1);
    }
    final todo = [for (var n = 2; n <= total; n++) if (!have.contains(n)) n];
    var done = have.length;
    progress.add((done, total));
    var next = 0;
    final pending = <TextPage>[];
    Future<void> flush() async {
      if (pending.isEmpty) return;
      final batch = [...pending];
      pending.clear();
      await TextBookFile.putPages(path, batch);
    }

    Future<void> worker() async {
      while (next < todo.length) {
        if (_cancelled) throw const ImportCancelled();
        final n = todo[next++];
        try {
          pending.add(_toPage(n, parseShamelaPage(await _get(shamelaPageUrl(id, n)), id)));
        } on HttpException catch (e) {
          // صفحة غير موجودة في الموقع: نحفظها فارغة كي لا يتوقف الكتاب عندها.
          if (e.message != '404') rethrow;
          pending.add(TextPage(n, null, null, '', ''));
        }
        done++;
        if (pending.length >= 25) await flush();
        progress.add((done, total));
      }
    }

    try {
      await Future.wait([for (var k = 0; k < _parallel; k++) worker()]);
    } finally {
      await flush();
    }
    return total;
  }

  TextPage _toPage(int n, ShamelaPage s) => TextPage(n, s.part, s.printed, s.body, s.notes);

  void dispose() {
    _client.close(force: true);
    progress.close();
  }
}

/// يحفظ كتاب EPUB في ملف نصي ويعيد عدد صفحاته.
Future<int> writeEpub(EpubBook book, String path, {String? source}) async {
  await TextBookFile.setMeta(path, {
    'source': source ?? 'epub',
    'title': book.title,
    'author': book.author,
    'total': '${book.pages.length}',
  });
  for (var i = 0; i < book.pages.length; i += 200) {
    await TextBookFile.putPages(path, book.pages.sublist(i, (i + 200).clamp(0, book.pages.length)));
  }
  await TextBookFile.setToc(path, book.toc);
  return book.pages.length;
}
