import 'dart:async';

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../state/app_state.dart';
import '../state/library.dart';
import '../state/text_book.dart';
import '../theme.dart';
import '../util/arabic.dart';
import 'text_book_reader.dart';

/// البحث في نصوص الكتب: في كتاب واحد إن مُرِّر [book]، وإلا في كل كتب المكتبة النصية.
class LibrarySearchScreen extends StatefulWidget {
  final Book? book;
  const LibrarySearchScreen({super.key, this.book});

  @override
  State<LibrarySearchScreen> createState() => _LibrarySearchScreenState();
}

class _LibrarySearchScreenState extends State<LibrarySearchScreen> {
  final _ctl = TextEditingController();
  Timer? _debounce;
  int _run = 0;
  String query = '';
  bool searching = false;
  List<Book> titleHits = const [];
  final results = <(Book, List<TextHit>)>[];

  @override
  void dispose() {
    _debounce?.cancel();
    _ctl.dispose();
    super.dispose();
  }

  void _changed(String v) {
    _debounce?.cancel();
    _debounce = Timer(const Duration(milliseconds: 450), () => _search(v));
  }

  Future<void> _search(String v) async {
    final run = ++_run;
    final q = v.trim();
    final lib = context.read<AppState>().library;
    setState(() {
      query = q;
      results.clear();
      titleHits = const [];
    });
    if (searchWords(q).isEmpty) {
      setState(() => searching = false);
      return;
    }
    final nq = normalizeArabic(q);
    final books = widget.book != null ? [widget.book!] : lib.books.where((b) => b.isText && b.fileExists).toList();
    setState(() {
      searching = true;
      if (widget.book == null) {
        titleHits = lib.books
            .where((b) => normalizeArabic('${b.title} ${b.author ?? ''}').contains(nq))
            .toList();
      }
    });
    var total = 0;
    for (final b in books) {
      if (run != _run || !mounted) return;
      final hits = await TextBookFile.search(b.filePath, q, limit: widget.book != null ? 200 : 30);
      if (run != _run || !mounted) return;
      if (hits.isNotEmpty) {
        setState(() => results.add((b, hits)));
        total += hits.length;
        if (total > 400) break;
      }
    }
    if (run == _run && mounted) setState(() => searching = false);
  }

  void _open(Book b, TextHit h) {
    if (widget.book != null) {
      Navigator.pop(context, (h.n, query));
    } else {
      openBook(context, b, page: h.n, highlight: query);
    }
  }

  @override
  Widget build(BuildContext context) {
    final pal = Palette.of(context);
    final lib = context.watch<AppState>().library;
    final scoped = widget.book != null;
    final hasPdf = !scoped && lib.books.any((b) => !b.isText);
    final count = results.fold<int>(0, (a, r) => a + r.$2.length);
    return Scaffold(
      appBar: AppBar(
        title: TextField(
          controller: _ctl,
          autofocus: true,
          textInputAction: TextInputAction.search,
          onChanged: _changed,
          onSubmitted: _search,
          decoration: InputDecoration(
            hintText: scoped ? 'ابحث في «${widget.book!.title}»' : 'ابحث في كتب المكتبة',
            border: InputBorder.none,
          ),
        ),
        actions: [
          if (_ctl.text.isNotEmpty)
            IconButton(
              icon: const Icon(Icons.close),
              onPressed: () {
                _ctl.clear();
                _search('');
              },
            ),
        ],
      ),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(12, 8, 12, 40),
        children: [
          if (searching) const LinearProgressIndicator(minHeight: 2),
          if (query.isEmpty)
            Padding(
              padding: const EdgeInsets.all(24),
              child: Text(
                [
                  'اكتب كلمة أو عبارة، بالتشكيل أو بدونه. يُبحث عن الصفحات التي فيها كل الكلمات.',
                  if (hasPdf) 'البحث في نصوص الكتب المستوردة من الشاملة وملفات EPUB، أما كتب PDF فيُبحث في أسمائها فقط.',
                ].join('\n\n'),
                textAlign: TextAlign.center,
                style: TextStyle(color: pal.muted, fontSize: 15, height: 1.7),
              ),
            ),
          if (query.isNotEmpty && !searching && results.isEmpty && titleHits.isEmpty)
            Padding(
              padding: const EdgeInsets.all(24),
              child: Text('لا نتائج لـ«$query».', textAlign: TextAlign.center, style: TextStyle(color: pal.muted)),
            ),
          if (titleHits.isNotEmpty) ...[
            _head(context, 'كتب بهذا الاسم', titleHits.length),
            for (final b in titleHits)
              Card(
                child: ListTile(
                  leading: Icon(b.isText ? Icons.menu_book_outlined : Icons.picture_as_pdf_outlined, color: AppColors.olive),
                  title: Text(b.title),
                  subtitle: b.author == null ? null : Text(b.author!),
                  onTap: () => openBook(context, b),
                ),
              ),
          ],
          if (results.isNotEmpty && !scoped) _head(context, 'في نصوص الكتب', count),
          if (results.isNotEmpty && scoped) _head(context, 'النتائج', count),
          for (final (b, hits) in results) ...[
            if (!scoped)
              Padding(
                padding: const EdgeInsets.fromLTRB(6, 14, 6, 4),
                child: Text(
                  '${b.title} · ${hits.length}${hits.length >= 30 ? '+' : ''}',
                  style: const TextStyle(fontFamily: readingFont, fontSize: 17, fontWeight: FontWeight.w700, height: 1.45),
                ),
              ),
            for (final h in hits)
              Card(
                child: InkWell(
                  borderRadius: BorderRadius.circular(12),
                  onTap: () => _open(b, h),
                  child: Padding(
                    padding: const EdgeInsets.fromLTRB(14, 10, 14, 12),
                    child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                      Text(h.label, style: TextStyle(color: pal.muted, fontSize: 12)),
                      const SizedBox(height: 4),
                      Text(h.snippet, style: const TextStyle(fontFamily: readingFont, fontSize: 16, height: 1.7)),
                    ]),
                  ),
                ),
              ),
          ],
        ],
      ),
    );
  }

  Widget _head(BuildContext context, String title, int n) => Padding(
        padding: const EdgeInsets.fromLTRB(6, 12, 6, 4),
        child: Text('$title · $n', style: TextStyle(color: Palette.of(context).muted, fontSize: 13)),
      );
}
