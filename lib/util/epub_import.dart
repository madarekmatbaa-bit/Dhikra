import 'dart:convert';

import 'package:archive/archive.dart';
import 'package:html/dom.dart';
import 'package:html/parser.dart' as html;
import 'package:path/path.dart' as p;

import '../state/text_book.dart';
import 'shamela.dart';

class EpubBook {
  final String title;
  final String author;
  final List<TextPage> pages;
  final List<TocEntry> toc;
  const EpubBook(this.title, this.author, this.pages, this.toc);
}

/// تذييل صفحات shamela2epub: «الجزء: ٢ - الصفحة: ٤٥» أو «الصفحة: ٤٥».
final _footerRe = RegExp(r'^(?:الجزء:\s*(.+?)\s*-\s*)?الصفحة:\s*(\S+)$');

/// يقرأ ملف EPUB. ملفات shamela2epub تحفظ كل صفحة من الشاملة في ملف، فنحفظ الجزء والصفحة كما هي؛
/// وغيرها يُقسَّم نصه إلى صفحات بطول معقول.
EpubBook parseEpub(List<int> bytes, {int pageChars = 1600}) {
  final zip = ZipDecoder().decodeBytes(bytes);
  String? read(String name) {
    final f = zip.findFile(name);
    return f == null ? null : utf8.decode(f.content, allowMalformed: true);
  }

  final container = read('META-INF/container.xml') ?? '';
  final opfPath = RegExp(r'full-path="([^"]+)"').firstMatch(container)?.group(1);
  if (opfPath == null) throw const FormatException('ليس ملف EPUB');
  final opf = read(opfPath) ?? '';
  final base = p.posix.dirname(opfPath);
  String resolve(String href) => p.posix.normalize(p.posix.join(base, Uri.decodeFull(href.split('#').first)));

  String attr(String tag, String name) => RegExp('\\b$name="([^"]*)"').firstMatch(tag)?.group(1) ?? '';
  final manifest = <String, String>{}; // id → path
  final props = <String, String>{};
  String? ncxPath;
  for (final m in RegExp(r'<(?:\w+:)?item\b[^>]*>').allMatches(opf)) {
    final t = m.group(0)!;
    final id = attr(t, 'id'), href = attr(t, 'href');
    manifest[id] = resolve(href);
    props[id] = attr(t, 'properties');
    if (attr(t, 'media-type') == 'application/x-dtbncx+xml') ncxPath = resolve(href);
  }
  String tagText(String name) {
    final m = RegExp('<(?:\\w+:)?$name\\b[^>]*>([\\s\\S]*?)</(?:\\w+:)?$name>').firstMatch(opf);
    return m == null ? '' : html.parseFragment(m.group(1)).text?.trim() ?? '';
  }

  final title = tagText('title'), author = tagText('creator');
  final spine = <String>[];
  for (final m in RegExp(r'<(?:\w+:)?itemref\b[^>]*>').allMatches(opf)) {
    final id = attr(m.group(0)!, 'idref');
    final path = manifest[id];
    if (path != null && !(props[id] ?? '').contains('nav')) spine.add(path);
  }

  // نقرأ كل ملف من ملفات النص.
  final docs = <(String, String?, String?, String, String)>[]; // path, part, printed, body, notes
  for (final path in spine) {
    final src = read(path);
    if (src == null) continue;
    final body = html.parse(src).body;
    if (body == null) continue;
    body.querySelectorAll('script, style').forEach((e) => e.remove());
    String? part, printed;
    for (final e in body.querySelectorAll('.text-center').reversed) {
      final m = _footerRe.firstMatch(e.text.trim());
      if (m != null) {
        part = m.group(1);
        printed = m.group(2);
        e.remove();
        break;
      }
    }
    final hamesh = body.querySelectorAll('.hamesh');
    final notesEls = hamesh.isNotEmpty ? hamesh : body.querySelectorAll('aside');
    final notes = notesEls.map(blockText).where((t) => t.isNotEmpty).join('\n');
    for (final e in notesEls) {
      e.remove();
    }
    docs.add((path, part, printed, blockText(body), notes));
  }

  final paged = docs.where((d) => d.$3 != null).length >= docs.length * 0.6;
  final pages = <TextPage>[];
  final firstPageOf = <String, int>{};
  for (final d in docs) {
    if (d.$4.isEmpty && d.$5.isEmpty) continue;
    firstPageOf[d.$1] = pages.length + 1;
    if (paged) {
      pages.add(TextPage(pages.length + 1, d.$2, d.$3, d.$4, d.$5));
      continue;
    }
    for (final chunk in splitIntoPages(d.$4, pageChars)) {
      pages.add(TextPage(pages.length + 1, null, null, chunk, ''));
    }
    if (d.$5.isNotEmpty) {
      final last = pages.removeLast();
      pages.add(TextPage(last.n, null, null, last.body, d.$5));
    }
  }

  // الفهرس: من nav.xhtml في EPUB3، وإلا من toc.ncx.
  String fullPath(String dir, String href) =>
      p.posix.normalize(p.posix.join(dir, Uri.decodeFull(href.split('#').first)));

  int? pageFor(String path) {
    if (firstPageOf.containsKey(path)) return firstPageOf[path];
    // ملف فارغ: أقرب صفحة بعده.
    final i = spine.indexOf(path);
    if (i < 0) return null;
    for (final s in spine.skip(i)) {
      if (firstPageOf.containsKey(s)) return firstPageOf[s];
    }
    return null;
  }

  final toc = <TocEntry>[];
  final navId = props.entries.where((e) => e.value.contains('nav')).firstOrNull?.key;
  final navSrc = navId == null ? null : read(manifest[navId]!);
  if (navSrc != null) {
    final navBase = p.posix.dirname(manifest[navId]!);
    final doc = html.parse(navSrc);
    final nav = doc.querySelectorAll('nav').where((n) => n.attributes['epub:type'] == 'toc').firstOrNull ??
        doc.querySelector('nav');
    void walk(Element ol, int level) {
      for (final li in ol.children.where((e) => e.localName == 'li')) {
        final a = li.children.where((e) => e.localName == 'a').firstOrNull;
        if (a != null) {
          final href = a.attributes['href'] ?? '';
          final n = pageFor(fullPath(navBase, href));
          final t = a.text.replaceAll(RegExp(r'\s+'), ' ').trim();
          if (n != null && t.isNotEmpty && t != 'بطاقة الكتاب' && t != 'فهرس الموضوعات') toc.add(TocEntry(level, t, n));
        }
        for (final sub in li.children.where((e) => e.localName == 'ol' || e.localName == 'ul')) {
          walk(sub, level + 1);
        }
      }
    }

    final top = nav?.children.where((e) => e.localName == 'ol' || e.localName == 'ul').firstOrNull;
    if (top != null) walk(top, 0);
  }
  if (toc.isEmpty && ncxPath != null) {
    final ncx = read(ncxPath) ?? '';
    final ncxBase = p.posix.dirname(ncxPath);
    var level = -1;
    String? label;
    for (final m in RegExp(r'<(/?)navPoint\b[^>]*>|<text>([\s\S]*?)</text>|<content\b[^>]*src="([^"]*)"').allMatches(ncx)) {
      if (m.group(0)!.startsWith('<navPoint')) {
        level++;
      } else if (m.group(1) == '/') {
        level--;
      } else if (m.group(2) != null) {
        label = html.parseFragment(m.group(2)).text?.trim();
      } else if (m.group(3) != null && label != null && level >= 0) {
        final n = pageFor(fullPath(ncxBase, m.group(3)!));
        if (n != null && label.isNotEmpty) toc.add(TocEntry(level, label, n));
        label = null;
      }
    }
  }
  return EpubBook(title, author, pages, toc);
}

/// يقسم نصاً طويلاً إلى صفحات عند نهايات الفقرات.
List<String> splitIntoPages(String text, int size) {
  if (text.length <= size * 1.3) return [text];
  final out = <String>[];
  final b = StringBuffer();
  for (final line in text.split('\n')) {
    if (b.isNotEmpty && b.length + line.length > size) {
      out.add(b.toString().trim());
      b.clear();
    }
    b
      ..write(line)
      ..write('\n');
  }
  if (b.isNotEmpty) out.add(b.toString().trim());
  return out.where((s) => s.isNotEmpty).toList();
}
