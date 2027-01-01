import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';

import '../state/app_state.dart';
import '../state/library.dart';
import '../state/text_book.dart';
import '../theme.dart';
import '../util/arabic.dart';
import '../util/shamela.dart';
import 'benefit_edit.dart';
import 'book_reader.dart';
import 'library_search.dart';

/// يفتح الكتاب في القارئ المناسب لنوعه.
void openBook(BuildContext context, Book b, {int? page, String? highlight}) => Navigator.push(
      context,
      MaterialPageRoute(
        builder: (_) => b.isText ? TextBookReader(book: b, page: page, highlight: highlight) : BookReader(book: b),
      ),
    );

/// قارئ الكتب النصية (الشاملة وEPUB): الجزء والصفحة كما في المطبوع، والحواشي، والفهرس، والبحث.
class TextBookReader extends StatefulWidget {
  final Book book;
  final int? page;
  final String? highlight;
  const TextBookReader({super.key, required this.book, this.page, this.highlight});

  @override
  State<TextBookReader> createState() => _TextBookReaderState();
}

class _TextBookReaderState extends State<TextBookReader> {
  late PageController _pages;
  final _cache = <int, Future<TextPage?>>{};
  late int page;
  String? highlight;
  TextPage? current;
  List<TocEntry> toc = const [];

  @override
  void initState() {
    super.initState();
    final b = widget.book;
    highlight = widget.highlight;
    page = widget.page ??
        (b.hasWird && (b.lastPage < b.position - 1 || b.lastPage > b.position + b.perDay * 3) ? b.position : b.lastPage);
    page = page.clamp(1, b.pages);
    _pages = PageController(initialPage: page - 1);
    _load(page).then((p) {
      if (mounted) setState(() => current = p);
    });
    TextBookFile.toc(b.filePath).then((t) {
      if (mounted) setState(() => toc = t);
    });
  }

  @override
  void dispose() {
    _pages.dispose();
    super.dispose();
  }

  Future<TextPage?> _load(int n) {
    if (_cache.length > 40) _cache.clear();
    return _cache.putIfAbsent(n, () => TextBookFile.page(widget.book.filePath, n));
  }

  void _pageChanged(int n) {
    setState(() => page = n);
    _load(n).then((p) {
      if (mounted && page == n) setState(() => current = p);
    });
    context.read<AppState>().library.pageViewed(widget.book, n);
  }

  void _goTo(int n, {String? mark}) {
    setState(() => highlight = mark);
    _pages.jumpToPage(n.clamp(1, widget.book.pages) - 1);
  }

  /// العنوان الذي تقع فيه الصفحة الحالية.
  TocEntry? get chapter {
    TocEntry? c;
    for (final e in toc) {
      if (e.page <= page) {
        c = e;
      } else {
        break;
      }
    }
    return c;
  }

  void _saveBenefit(String body) => Navigator.push(
        context,
        MaterialPageRoute(
          builder: (_) => BenefitEditScreen(
            initialBody: body,
            sourceType: 'book',
            sourceRef: '${widget.book.title} · ${current?.label ?? 'صفحة $page'}',
          ),
        ),
      );

  Future<void> _search() async {
    final r = await Navigator.push<(int, String)>(
      context,
      MaterialPageRoute(builder: (_) => LibrarySearchScreen(book: widget.book)),
    );
    if (r != null) _goTo(r.$1, mark: r.$2);
  }

  Future<void> _showToc() async {
    final pal = Palette.of(context);
    final cur = chapter;
    final labels = await TextBookFile.labels(widget.book.filePath);
    if (!mounted) return;
    final n = await showModalBottomSheet<int>(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      builder: (c) => DraggableScrollableSheet(
        expand: false,
        initialChildSize: 0.75,
        maxChildSize: 0.95,
        builder: (c, scroll) => toc.isEmpty
            ? Center(child: Text('لا فهرس لهذا الكتاب', style: TextStyle(color: pal.muted)))
            : ListView.builder(
                controller: scroll,
                itemCount: toc.length,
                itemBuilder: (c, i) {
                  final e = toc[i];
                  final here = identical(e, cur);
                  return ListTile(
                    dense: true,
                    selected: here,
                    contentPadding: EdgeInsetsDirectional.only(start: 16.0 + 18 * e.level.clamp(0, 5), end: 16),
                    title: Text(
                      e.title,
                      style: TextStyle(fontSize: e.level == 0 ? 16 : 15, fontWeight: e.level == 0 ? FontWeight.w500 : null),
                    ),
                    trailing: Text(labels[e.page] ?? '${e.page}', style: TextStyle(color: pal.muted, fontSize: 12)),
                    onTap: () => Navigator.pop(c, e.page),
                  );
                },
              ),
      ),
    );
    if (n != null) _goTo(n);
  }

  Future<void> _jump() async {
    final ctl = TextEditingController();
    final n = await showDialog<int>(
      context: context,
      builder: (c) => AlertDialog(
        title: const Text('اذهب إلى صفحة'),
        content: TextField(
          controller: ctl,
          autofocus: true,
          keyboardType: TextInputType.number,
          decoration: InputDecoration(hintText: 'ترتيبها في الكتاب، من 1 إلى ${widget.book.pages}'),
          onSubmitted: (v) => Navigator.pop(c, int.tryParse(v)),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(c), child: const Text('إلغاء')),
          FilledButton(onPressed: () => Navigator.pop(c, int.tryParse(ctl.text)), child: const Text('اذهب')),
        ],
      ),
    );
    if (n != null) _goTo(n);
  }

  Future<void> _card() async {
    final m = await TextBookFile.meta(widget.book.filePath);
    if (!mounted) return;
    final id = widget.book.shamelaId;
    showDialog<void>(
      context: context,
      builder: (c) => AlertDialog(
        title: const Text('بطاقة الكتاب'),
        content: SingleChildScrollView(
          child: SelectableText(
            [
              m['title'] ?? widget.book.title,
              if ((m['author'] ?? '').isNotEmpty) 'المؤلف: ${m['author']}',
              if ((m['category'] ?? '').isNotEmpty) 'القسم: ${m['category']}',
              if ((m['card'] ?? '').isNotEmpty) m['card']!,
              if (id != null) 'المصدر: المكتبة الشاملة، ${shamelaBookUrl(id)}',
              'عدد الصفحات: ${widget.book.pages}',
            ].join('\n\n'),
            style: const TextStyle(fontSize: 15, height: 1.7),
          ),
        ),
        actions: [TextButton(onPressed: () => Navigator.pop(c), child: const Text('إغلاق'))],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final s = context.watch<AppState>();
    final b = s.library.byId(widget.book.id) ?? widget.book;
    final pal = Palette.of(context);
    final ch = chapter;
    final bw = readerBlackWhite(context);
    return Scaffold(
      backgroundColor: bw.bg,
      appBar: AppBar(
        backgroundColor: bw.bg,
        surfaceTintColor: Colors.transparent,
        title: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text(b.title, style: const TextStyle(fontSize: 16), maxLines: 1, overflow: TextOverflow.ellipsis),
          Text(
            [current?.printed != null ? current!.label : 'صفحة $page من ${b.pages}', ?ch?.title].join(' · '),
            style: TextStyle(fontSize: 12, color: pal.muted),
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
          ),
        ]),
        actions: [
          IconButton(tooltip: 'الفهرس', icon: const Icon(Icons.toc), onPressed: _showToc),
          IconButton(tooltip: 'ابحث في الكتاب', icon: const Icon(Icons.search), onPressed: _search),
          PopupMenuButton<String>(
            onSelected: (v) {
              switch (v) {
                case 'bigger':
                  if (s.fontSize < 34) s.setFontSize(s.fontSize + 1);
                case 'smaller':
                  if (s.fontSize > 15) s.setFontSize(s.fontSize - 1);
                case 'jump':
                  _jump();
                case 'benefit':
                  _saveBenefit('');
                case 'card':
                  _card();
              }
            },
            itemBuilder: (_) => const [
              PopupMenuItem(value: 'bigger', child: Text('تكبير الخط')),
              PopupMenuItem(value: 'smaller', child: Text('تصغير الخط')),
              PopupMenuItem(value: 'jump', child: Text('اذهب إلى صفحة')),
              PopupMenuItem(value: 'benefit', child: Text('فائدة من هذه الصفحة')),
              PopupMenuItem(value: 'card', child: Text('بطاقة الكتاب')),
            ],
          ),
        ],
      ),
      body: PageView.builder(
        controller: _pages,
        itemCount: b.pages,
        onPageChanged: (i) => _pageChanged(i + 1),
        itemBuilder: (c, i) => _PageView(
          page: _load(i + 1),
          number: i + 1,
          total: b.pages,
          highlight: highlight,
          onSave: _saveBenefit,
        ),
      ),
      bottomNavigationBar: BookWirdBar(book: b),
    );
  }
}

class _PageView extends StatelessWidget {
  final Future<TextPage?> page;
  final int number;
  final int total;
  final String? highlight;
  final ValueChanged<String> onSave;
  const _PageView({required this.page, required this.number, required this.total, this.highlight, required this.onSave});

  @override
  Widget build(BuildContext context) {
    final s = context.watch<AppState>();
    final pal = Palette.of(context);
    return FutureBuilder<TextPage?>(
      future: page,
      builder: (c, snap) {
        if (snap.connectionState != ConnectionState.done) return const Center(child: CircularProgressIndicator());
        final p = snap.data;
        final bw = readerBlackWhite(context);
        final style = TextStyle(fontFamily: readingFont, fontSize: s.fontSize, height: 1.9, color: bw.ink);
        final mark = highlight == null ? null : looseArabicPattern(highlight!);
        return ListView(
          padding: const EdgeInsets.fromLTRB(22, 18, 22, 40),
          children: [
            Row(children: [
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 5),
                decoration: BoxDecoration(color: bw.ink.withValues(alpha: 0.07), borderRadius: BorderRadius.circular(10)),
                child: Text(p?.label ?? 'صفحة $number', style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w500)),
              ),
              const Spacer(),
              Text('$number / $total', style: TextStyle(color: pal.muted, fontSize: 12)),
            ]),
            const SizedBox(height: 18),
            if (p == null || (p.body.isEmpty && p.notes.isEmpty))
              Text('لا نص في هذه الصفحة.', style: TextStyle(color: pal.muted))
            else ...[
              _Selectable(text: p.body, style: style, mark: mark, onSave: onSave),
              if (p.notes.isNotEmpty) ...[
                const SizedBox(height: 18),
                Divider(color: bw.ink.withValues(alpha: 0.3), endIndent: 180),
                const SizedBox(height: 6),
                _Selectable(
                  text: p.notes,
                  style: style.copyWith(fontSize: s.fontSize * 0.78, color: bw.ink.withValues(alpha: 0.72), height: 1.7),
                  mark: mark,
                  onSave: onSave,
                ),
              ],
            ],
          ],
        );
      },
    );
  }
}

/// نص قابل للتحديد، يُبرز مواضع البحث، ويحفظ المحدد فائدة.
class _Selectable extends StatelessWidget {
  final String text;
  final TextStyle style;
  final RegExp? mark;
  final ValueChanged<String> onSave;
  const _Selectable({required this.text, required this.style, this.mark, required this.onSave});

  @override
  Widget build(BuildContext context) {
    final spans = <TextSpan>[];
    if (mark == null) {
      spans.add(TextSpan(text: text));
    } else {
      var i = 0;
      for (final m in mark!.allMatches(text)) {
        if (m.start > i) spans.add(TextSpan(text: text.substring(i, m.start)));
        spans.add(TextSpan(
          text: m.group(0),
          style: TextStyle(backgroundColor: AppColors.wheat.withValues(alpha: 0.45)),
        ));
        i = m.end;
      }
      if (i < text.length) spans.add(TextSpan(text: text.substring(i)));
    }
    return SelectableText.rich(
      TextSpan(style: style, children: spans),
      textAlign: TextAlign.justify,
      textDirection: TextDirection.rtl,
      contextMenuBuilder: (context, state) {
        final v = state.textEditingValue;
        final selected = v.selection.textInside(v.text).trim();
        return AdaptiveTextSelectionToolbar.buttonItems(
          anchors: state.contextMenuAnchors,
          buttonItems: [
            if (selected.isNotEmpty)
              ContextMenuButtonItem(
                label: 'احفظ فائدة',
                onPressed: () {
                  ContextMenuController.removeAny();
                  onSave(selected);
                },
              ),
            if (selected.isNotEmpty)
              ContextMenuButtonItem(
                label: 'نسخ',
                onPressed: () {
                  Clipboard.setData(ClipboardData(text: selected));
                  ContextMenuController.removeAny();
                },
              ),
            ContextMenuButtonItem(
              label: 'تحديد الكل',
              onPressed: () => state.selectAll(SelectionChangedCause.toolbar),
            ),
          ],
        );
      },
    );
  }
}

/// القراءة بالأبيض والأسود: خلفية بيضاء ونص أسود، وفي الوضع الليلي العكس. أوضح للعين من الألوان المائلة.
({Color bg, Color ink}) readerBlackWhite(BuildContext context) => Theme.of(context).brightness == Brightness.dark
    ? (bg: Colors.black, ink: Colors.white)
    : (bg: Colors.white, ink: Colors.black);
