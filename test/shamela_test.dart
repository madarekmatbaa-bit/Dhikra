import 'dart:convert';

import 'package:archive/archive.dart';
import 'package:dhikra/state/text_book.dart';
import 'package:dhikra/util/arabic.dart';
import 'package:dhikra/util/epub_import.dart';
import 'package:dhikra/util/shamela.dart';
import 'package:flutter_test/flutter_test.dart';

const _page = '''
<html><body>
<div class="s-nav">
  <div class="s-nav-head">فهرس الموضوعات</div>
  <ul>
    <li><a href="https://shamela.ws/book/1681/1">المقدمة</a></li>
    <li><a href="javascript:;">+</a><a href="https://shamela.ws/book/1681/5">كتاب الطهارة</a>
      <ul><li><a href="https://shamela.ws/book/1681/6">باب المياه</a></li></ul>
    </li>
  </ul>
</div>
<div id="fld_part_top"></div><div><button>2</button></div>
<div class="nass margin-top-10">
  <p>قَالَ الشَّيْخُ <span>رَحِمَهُ اللهُ</span>:<a class="btn_tag">نسخ</a></p>
  <p>العِلْمُ نُورٌ<br>والجَهْلُ ظُلْمَةٌ (١)</p>
  <p class="hamesh">(١) رواه فلان.<br>(٢) حاشية ثانية.</p>
</div>
<input id="fld_goto_bottom" value="45"><a href="https://shamela.ws/book/1681/8">التالي</a><a href="https://shamela.ws/book/1681/2058">الأخيرة</a>
</body></html>''';

const _info = '''
<html><body>
<a href="/category/12">العقيدة</a>
<h1><a href="/book/1681">كتاب التوحيد</a></h1>
<div><a href="/author/5">محمد بن عبد الوهاب</a></div>
<div class="nass"><p>الناشر: دار كذا</p><div class="betaka-index">فهرس</div></div>
</body></html>''';

void main() {
  test('رقم كتاب الشاملة من الرابط أو الرقم', () {
    expect(parseShamelaId('https://shamela.ws/book/1681/25#p1'), 1681);
    expect(parseShamelaId('shamela.ws/book/96'), 96);
    expect(parseShamelaId(' ١٦٨١ '), 1681);
    expect(parseShamelaId('كتاب'), isNull);
    expect(parseShamelaId('https://example.com/book/5'), isNull);
  });

  test('قراءة صفحة من الشاملة', () {
    final p = parseShamelaPage(_page, 1681);
    expect(p.printed, '45');
    expect(p.part, '2');
    expect(p.lastPage, 2058);
    expect(p.body, 'قَالَ الشَّيْخُ رَحِمَهُ اللهُ:\nالعِلْمُ نُورٌ\nوالجَهْلُ ظُلْمَةٌ (١)');
    expect(p.notes, '(١) رواه فلان.\n(٢) حاشية ثانية.');
    expect(p.toc.map((e) => (e.level, e.title, e.page)).toList(), [
      (0, 'المقدمة', 1),
      (0, 'كتاب الطهارة', 5),
      (1, 'باب المياه', 6),
    ]);
  });

  test('زر «اذهب» ليس جزءاً', () {
    expect(cleanPart('اذهب'), isNull);
    expect(cleanPart('2'), '2');
    expect(const TextPage(1, 'اذهب', '4', '', '').label, 'ص 4');
    expect(const TextPage(1, '٣', '4', '', '').label, 'ج ٣ · ص 4');
  });

  test('بطاقة الكتاب من الشاملة', () {
    final i = parseShamelaInfo(_info);
    expect(i.title, 'كتاب التوحيد');
    expect(i.author, 'محمد بن عبد الوهاب');
    expect(i.category, 'العقيدة');
    expect(i.card, 'الناشر: دار كذا');
  });

  test('البحث يتجاوز الحركات والهمزات', () {
    final re = looseArabicPattern('العلم نور')!;
    expect(re.hasMatch('العِلْمُ نُورٌ'), isTrue);
    expect(looseArabicPattern('امام')!.hasMatch('الإِمَام'), isTrue);
    expect(searchWords('العِلْمُ و نور'), ['العلم', 'نور']);
    expect(snippetAround('a b c العلم d e', 'العلم', radius: 4), '…b c العلم d e');
  });

  test('تقسيم النص الطويل إلى صفحات', () {
    final text = List.filled(10, 'سطر طويل من الكلام').join('\n');
    final pages = splitIntoPages(text, 60);
    expect(pages.length, greaterThan(2));
    expect(pages.join('\n'), text);
  });

  test('كتب المؤلف من صفحته في الشاملة', () {
    expect(parseShamelaAuthorId('https://shamela.ws/author/208'), 208);
    expect(parseShamelaAuthorId('https://shamela.ws/book/208'), isNull);
    const page = '''<html><body><h1>مساعد الطيار</h1>
<div class="side"><ul><li><a href="/book/9">كتاب جانبي</a></li></ul></div>
<div class="list">
  <div class="row"><a href="https://shamela.ws/book/101">أنواع التصنيف</a></div>
  <div class="row"><a href="https://shamela.ws/book/102">شرح مقدمة التفسير</a></div>
  <div class="row"><a href="https://shamela.ws/book/103">فصول في أصول التفسير</a></div>
  <div class="row"><a href="https://shamela.ws/book/103">فصول في أصول التفسير</a></div>
</div></body></html>''';
    final a = parseShamelaAuthor(page);
    expect(a.name, 'مساعد الطيار');
    expect(a.books.map((b) => b.$1).toList(), [101, 102, 103]);
  });

  test('قراءة EPUB من shamela2epub', () {
    final a = Archive();
    void add(String name, String s) {
      final b = utf8.encode(s);
      a.addFile(ArchiveFile(name, b.length, b));
    }

    add('META-INF/container.xml', '<container><rootfiles><rootfile full-path="EPUB/content.opf"/></rootfiles></container>');
    add('EPUB/content.opf', '''<package><metadata><dc:title>الأربعون</dc:title><dc:creator>النووي</dc:creator></metadata>
<manifest><item id="nav" href="nav.xhtml" media-type="application/xhtml+xml" properties="nav"/>
<item id="p1" href="page_1.xhtml" media-type="application/xhtml+xml"/>
<item id="p2" href="page_2.xhtml" media-type="application/xhtml+xml"/></manifest>
<spine><itemref idref="nav"/><itemref idref="p1"/><itemref idref="p2"/></spine></package>''');
    add('EPUB/nav.xhtml', '<html><body><nav epub:type="toc"><ol><li><a href="page_2.xhtml">الحديث الأول</a></li></ol></nav></body></html>');
    add('EPUB/page_1.xhtml', '<html><body><p>المقدمة</p><div class="text-center">الجزء: 1 - الصفحة: 3</div></body></html>');
    add('EPUB/page_2.xhtml',
        '<html><body><p>إنما الأعمال بالنيات</p><div class="hamesh"><aside>(١) متفق عليه</aside></div><div class="text-center">الجزء: 1 - الصفحة: 4</div></body></html>');
    final book = parseEpub(ZipEncoder().encode(a));
    expect(book.title, 'الأربعون');
    expect(book.author, 'النووي');
    expect(book.pages.length, 2);
    expect(book.pages[1].label, 'ج 1 · ص 4');
    expect(book.pages[1].body, 'إنما الأعمال بالنيات');
    expect(book.pages[1].notes, '(١) متفق عليه');
    expect(book.toc.single.page, 2);
  });
}
