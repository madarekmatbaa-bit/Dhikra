import 'package:html/dom.dart';
import 'package:html/parser.dart' as html;

/// قراءة صفحات موقع المكتبة الشاملة (shamela.ws) وتحويلها إلى نص.
/// بنية الصفحات مأخوذة من مشروع shamela2epub المفتوح: النص في ‎.nass‎، والحواشي في ‎.hamesh‎،
/// ورقم الصفحة المطبوع في ‎input#fld_goto_bottom‎، والجزء في زر بجانب ‎#fld_part_top‎.

const shamelaHost = 'shamela.ws';

String shamelaBookUrl(int id) => 'https://$shamelaHost/book/$id';
String shamelaPageUrl(int id, int n) => 'https://$shamelaHost/book/$id/$n';

/// يقبل رقم الكتاب وحده أو رابطاً من الموقع مثل ‎https://shamela.ws/book/1681/25‎.
int? parseShamelaId(String input) {
  final s = _westernDigits(input.trim());
  final m = RegExp(r'shamela\.ws/+book/+(\d+)').firstMatch(s);
  if (m != null) return int.tryParse(m.group(1)!);
  if (RegExp(r'^\d{1,7}$').hasMatch(s)) {
    final n = int.parse(s);
    return n > 0 ? n : null;
  }
  return null;
}

String _westernDigits(String s) {
  const east = '٠١٢٣٤٥٦٧٨٩', persian = '۰۱۲۳۴۵۶۷۸۹';
  final b = StringBuffer();
  for (final ch in s.split('')) {
    final i = east.indexOf(ch), j = persian.indexOf(ch);
    b.write(i >= 0 ? '$i' : j >= 0 ? '$j' : ch);
  }
  return b.toString();
}

class ShamelaInfo {
  final String title;
  final String author;
  final String? category;
  final String card; // بطاقة الكتاب نصاً
  const ShamelaInfo(this.title, this.author, this.category, this.card);
}

class TocEntry {
  final int level; // 0 للعناوين العليا
  final String title;
  final int page; // رقم الصفحة المتسلسل في الكتاب (من 1)
  const TocEntry(this.level, this.title, this.page);
}

class ShamelaPage {
  final int? seq; // رقم الصفحة في رابط الموقع
  final String? part; // الجزء كما يظهر في الموقع
  final String? printed; // رقم الصفحة المطبوع
  final String body;
  final String notes; // الحواشي
  final int lastPage; // أكبر رقم صفحة ظهر في روابط الصفحة
  final List<TocEntry> toc;
  const ShamelaPage({
    this.seq,
    this.part,
    this.printed,
    required this.body,
    required this.notes,
    required this.lastPage,
    this.toc = const [],
  });
}

ShamelaInfo parseShamelaInfo(String source) {
  final doc = html.parse(source);
  final h1 = doc.querySelector('h1');
  var title = _clean(h1?.querySelector('a')?.text ?? h1?.text ?? '');
  var author = '';
  // المؤلف في أول رابط بعد العنوان.
  var sib = h1?.nextElementSibling;
  for (var i = 0; i < 3 && author.isEmpty; i++) {
    if (sib == null) break;
    author = _clean(sib.querySelector('a')?.text ?? '');
    sib = sib.nextElementSibling;
  }
  if (title.isEmpty) title = _clean(doc.querySelector('title')?.text.split(' - ').first ?? '');
  String? category;
  for (final a in doc.querySelectorAll('a')) {
    if ((a.attributes['href'] ?? '').contains('/category/')) {
      final t = _clean(a.text);
      if (t.isNotEmpty) category = t;
    }
  }
  final nass = doc.querySelector('.nass');
  var card = '';
  if (nass != null) {
    nass.querySelectorAll('.betaka-index, .text-left, script, style, button, input').forEach((e) => e.remove());
    card = blockText(nass);
  }
  return ShamelaInfo(title, author, category, card);
}

ShamelaPage parseShamelaPage(String source, int bookId) {
  final doc = html.parse(source);
  final linkRe = RegExp('/book/$bookId/(\\d+)');
  var last = 0;
  for (final a in doc.querySelectorAll('a')) {
    final m = linkRe.firstMatch(a.attributes['href'] ?? '');
    if (m != null) {
      final n = int.parse(m.group(1)!);
      if (n > last) last = n;
    }
  }
  final goto = doc.querySelector('#fld_goto_bottom') ?? doc.querySelector('#fld_goto_top');
  final printed = _clean(goto?.attributes['value'] ?? '');
  String? part;
  final partTop = doc.querySelector('#fld_part_top');
  if (partTop != null) {
    var e = partTop.nextElementSibling;
    while (e != null && part == null) {
      final b = e.localName == 'button' ? e : e.querySelector('button');
      if (b != null) part = _clean(b.text);
      e = e.nextElementSibling;
    }
  }
  part = cleanPart(part);

  final nass = doc.querySelector('.nass');
  var body = '', notes = '';
  if (nass != null) {
    nass.querySelectorAll('a.btn_tag, script, style, button, input').forEach((e) => e.remove());
    final hamesh = nass.querySelectorAll('.hamesh');
    notes = hamesh.map(blockText).where((t) => t.isNotEmpty).join('\n');
    for (final h in hamesh) {
      h.remove();
    }
    body = blockText(nass);
  }
  return ShamelaPage(
    printed: printed.isEmpty ? null : printed,
    part: part,
    body: body,
    notes: notes,
    lastPage: last,
    toc: _parseToc(doc, linkRe),
  );
}

/// الفهرس: قائمة متداخلة بعد ‎div.s-nav-head‎، كل عنصر فيها رابط لصفحة.
List<TocEntry> _parseToc(Document doc, RegExp linkRe) {
  final head = doc.querySelector('.s-nav-head');
  if (head == null) return const [];
  Element? ul = head.nextElementSibling;
  while (ul != null && ul.localName != 'ul') {
    ul = ul.nextElementSibling;
  }
  if (ul == null) return const [];
  final out = <TocEntry>[];
  void walk(Element list, int level) {
    for (final li in list.children.where((e) => e.localName == 'li')) {
      for (final a in li.children.where((e) => e.localName == 'a')) {
        final m = linkRe.firstMatch(a.attributes['href'] ?? '');
        final t = _clean(a.text);
        if (m != null && t.isNotEmpty) out.add(TocEntry(level, t, int.parse(m.group(1)!)));
      }
      for (final sub in li.children.where((e) => e.localName == 'ul')) {
        walk(sub, level + 1);
      }
    }
  }

  walk(ul, 0);
  return out;
}

const _blocks = {'p', 'div', 'h1', 'h2', 'h3', 'h4', 'h5', 'h6', 'li', 'tr', 'blockquote', 'section', 'article'};

/// نص عنصر مع حفظ الفقرات: كل فقرة أو ‎<br>‎ سطر جديد.
String blockText(Node root) {
  final b = StringBuffer();
  void walk(Node n) {
    if (n is Text) {
      b.write(n.text.replaceAll(RegExp(r'\s+'), ' '));
      return;
    }
    if (n is! Element) return;
    final tag = n.localName;
    if (tag == 'br') {
      b.write('\n');
      return;
    }
    final block = _blocks.contains(tag);
    if (block) b.write('\n');
    for (final c in n.nodes) {
      walk(c);
    }
    if (block) b.write('\n');
  }

  walk(root);
  return tidyLines(b.toString());
}

/// يزيل الفراغات الزائدة والأسطر الفارغة المتكررة.
String tidyLines(String s) => s
    .split('\n')
    .map((l) => l.replaceAll(RegExp(r'[ \t\u00a0]+'), ' ').trim())
    .where((l) => l.isNotEmpty)
    .join('\n');

/// الجزء رقم؛ وإن لم يكن للكتاب أجزاء فالزر المجاور يكون «اذهب» أو قائمة الأجزاء، فنتجاهله.
String? cleanPart(String? part) {
  if (part == null) return null;
  final p = part.trim();
  if (p.isEmpty || p.length > 20 || !RegExp(r'[0-9٠-٩]').hasMatch(p)) return null;
  return p;
}

String _clean(String s) => s.replaceAll(RegExp(r'\s+'), ' ').trim();

String shamelaAuthorUrl(int id) => 'https://$shamelaHost/author/$id';

/// رقم المؤلف من رابط مثل ‎https://shamela.ws/author/208‎.
int? parseShamelaAuthorId(String input) {
  final m = RegExp(r'shamela\.ws/+author/+(\d+)').firstMatch(_westernDigits(input.trim()));
  return m == null ? null : int.tryParse(m.group(1)!);
}

class ShamelaAuthor {
  final String name;
  final List<(int, String)> books; // رقم الكتاب وعنوانه
  const ShamelaAuthor(this.name, this.books);
}

/// صفحة المؤلف: اسمه وقائمة كتبه. نأخذ أكبر مجموعة روابط كتب متجاورة في الصفحة،
/// كي لا ندخل روابط الكتب الجانبية (الأحدث والأكثر قراءة) في القائمة.
ShamelaAuthor parseShamelaAuthor(String source) {
  final doc = html.parse(source);
  final h1 = doc.querySelector('h1');
  var name = _clean(h1?.text ?? '');
  if (name.isEmpty) name = _clean(doc.querySelector('title')?.text.split(' - ').first ?? '');
  final re = RegExp(r'/book/(\d+)/?(?:[?#].*)?$');
  final groups = <Element, List<(int, String)>>{};
  final order = <Element>[];
  for (final a in doc.querySelectorAll('a')) {
    final m = re.firstMatch(a.attributes['href'] ?? '');
    final t = _clean(a.text);
    if (m == null || t.isEmpty) continue;
    // الحاوية: جدّ الرابط (غالباً القائمة أو الجدول الذي فيه الكتب).
    final box = a.parent?.parent ?? a.parent ?? doc.documentElement!;
    if (!groups.containsKey(box)) order.add(box);
    groups.putIfAbsent(box, () => []).add((int.parse(m.group(1)!), t));
  }
  if (groups.isEmpty) return ShamelaAuthor(name, const []);
  // الحاويات الكبيرة المتقاربة (صفوف متعددة للقائمة نفسها) تجمع معاً إن كان لها أب واحد.
  final byParent = <Element?, List<(int, String)>>{};
  for (final box in order) {
    byParent.putIfAbsent(box.parent, () => []).addAll(groups[box]!);
  }
  final best = [...byParent.values, ...groups.values].reduce((a, b) => b.length > a.length ? b : a);
  final seen = <int>{};
  return ShamelaAuthor(name, [for (final b in best) if (seen.add(b.$1)) b]);
}
