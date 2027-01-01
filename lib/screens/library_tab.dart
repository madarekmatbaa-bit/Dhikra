import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:path/path.dart' as p;
import 'package:provider/provider.dart';
import 'package:wakelock_plus/wakelock_plus.dart';

import '../services/book_import.dart';
import '../services/notifications.dart';
import '../state/app_state.dart';
import '../state/library.dart';
import '../state/text_book.dart';
import '../util/epub_import.dart';
import '../util/shamela.dart';
import '../theme.dart';
import '../util/arabic.dart';
import '../widgets/brand.dart';
import '../widgets/ornaments.dart';
import 'achievements.dart';
import 'home_shell.dart';
import 'library_search.dart';
import 'text_book_reader.dart';

class LibraryTab extends StatefulWidget {
  const LibraryTab({super.key});

  @override
  State<LibraryTab> createState() => _LibraryTabState();
}

/// قيم خاصة لمرشّح الرفوف.
const _all = '\u0000all', _none = '\u0000none', _read = '\u0000read';

class _LibraryTabState extends State<LibraryTab> {
  String filter = _all;

  @override
  Widget build(BuildContext context) {
    final s = context.watch<AppState>();
    final lib = s.library;
    final pal = Palette.of(context);
    final shelves = lib.shelves;
    final read = lib.books.where((b) => b.finished).toList();
    final unshelved = lib.books.where((b) => b.shelf == null).toList();
    if (filter != _all && filter != _none && filter != _read && !shelves.contains(filter)) filter = _all;

    Widget chip(String value, String label, int count) => Padding(
      padding: const EdgeInsetsDirectional.only(end: 8),
      child: ChoiceChip(
        label: Text(count > 0 ? '$label · $count' : label),
        selected: filter == value,
        showCheckmark: false,
        onSelected: (_) => setState(() => filter = value),
      ),
    );

    List<Widget> section(String title, List<Book> list) => [
      Padding(
        padding: const EdgeInsets.only(top: 18, bottom: 2),
        child: SectionHead(title, trailing: '${list.length}'),
      ),
      if (list.isEmpty)
        Padding(
          padding: const EdgeInsets.fromLTRB(4, 0, 4, 4),
          child: Text('فارغ', style: TextStyle(color: pal.muted, fontSize: 13)),
        )
      else
        GridView.count(
          crossAxisCount: 2,
          shrinkWrap: true,
          physics: const NeverScrollableScrollPhysics(),
          mainAxisSpacing: 12,
          crossAxisSpacing: 12,
          childAspectRatio: 0.86,
          children: [for (final b in list) BookCard(book: b)],
        ),
    ];

    final body = <Widget>[];
    if (filter == _all) {
      for (final sh in shelves) {
        body.addAll(section(sh, lib.books.where((b) => b.shelf == sh && !b.finished).toList()));
      }
      final rest = unshelved.where((b) => !b.finished).toList();
      if (rest.isNotEmpty || shelves.isEmpty) {
        body.addAll(section(shelves.isEmpty ? 'كتبي' : 'بلا رف', rest));
      }
      if (read.isNotEmpty) body.addAll(section('قرأتها', read));
    } else if (filter == _read) {
      body.addAll(section('قرأتها', read));
    } else if (filter == _none) {
      body.addAll(section('بلا رف', unshelved));
    } else {
      body.addAll(section(filter, lib.books.where((b) => b.shelf == filter).toList()));
    }

    return Scaffold(
      floatingActionButton: FloatingActionButton(
        tooltip: 'أضف كتاباً',
        onPressed: () => addBookFlow(context, shelf: shelves.contains(filter) ? filter : null),
        child: const Icon(Icons.add),
      ),
      body: SafeArea(
        child: ListView(
          padding: const EdgeInsets.fromLTRB(16, 8, 16, 96),
          children: [
            _LibraryHeader(
              books: lib.books.length,
              shelves: shelves.length,
              actions: [
                if (lib.books.isNotEmpty)
                  HeadAction(Icons.search, 'ابحث في الكتب',
                      () => Navigator.push(context, MaterialPageRoute(builder: (_) => const LibrarySearchScreen()))),
                HeadAction(Icons.emoji_events_outlined, 'الإنجازات', () => openAchievementsPage(context)),
                HeadAction(Icons.shelves, 'الرفوف',
                    () => Navigator.push(context, MaterialPageRoute(builder: (_) => const ShelvesScreen()))),
                HeadAction(lib.reminder == null ? Icons.notifications_none : Icons.notifications_active_outlined,
                    'تذكير ورد الكتب', () => _reminder(context)),
              ],
            ),
            const SizedBox(height: 14),
            if (lib.books.isEmpty && shelves.isEmpty)
              SectionCard(
                color: pal.soft,
                onTap: () => addBookFlow(context),
                child: const Text(
                  'اضغط + لتضيف كتاباً من المكتبة الشاملة، أو ملف PDF أو EPUB من هاتفك.',
                  style: TextStyle(fontSize: 15, height: 1.6),
                ),
              )
            else ...[
              SingleChildScrollView(
                scrollDirection: Axis.horizontal,
                child: Row(
                  children: [
                    chip(_all, 'الكل', 0),
                    for (final sh in shelves) chip(sh, sh, lib.books.where((b) => b.shelf == sh).length),
                    if (shelves.isNotEmpty && unshelved.isNotEmpty) chip(_none, 'بلا رف', unshelved.length),
                    if (read.isNotEmpty) chip(_read, 'قرأتها', read.length),
                  ],
                ),
              ),
              ...body,
            ],
          ],
        ),
      ),
    );
  }

  Future<void> _reminder(BuildContext context) async {
    final lib = context.read<AppState>().library;
    if (lib.reminder != null) {
      final off = await showDialog<bool>(
        context: context,
        builder: (c) => AlertDialog(
          title: const Text('تذكير ورد الكتب'),
          content: Text('التذكير مضبوط على ${formatTime(lib.reminder!)}.'),
          actions: [
            TextButton(onPressed: () => Navigator.pop(c, true), child: const Text('أطفئه')),
            FilledButton(onPressed: () => Navigator.pop(c, false), child: const Text('غيّر الوقت')),
          ],
        ),
      );
      if (off == null || !context.mounted) return;
      if (off) {
        await lib.setReminder(null);
        return;
      }
    }
    if (!context.mounted) return;
    final t = await showTimePicker(context: context, initialTime: lib.reminder ?? const TimeOfDay(hour: 21, minute: 0));
    if (t != null) await lib.setReminder(t);
  }
}

Future<String?> _pickPdf() async {
  final files = await FilePicker.pickFiles(type: FileType.custom, allowedExtensions: const ['pdf']);
  if (files.isEmpty) return null;
  return files.first.path;
}

/// «أضف كتاباً»: من المكتبة الشاملة، أو ملف PDF، أو ملف EPUB.
Future<void> addBookFlow(BuildContext context, {String? shelf}) async {
  final v = await showModalBottomSheet<String>(
    context: context,
    showDragHandle: true,
    builder: (c) => SafeArea(
      child: Column(mainAxisSize: MainAxisSize.min, children: [
        ListTile(
          leading: const Icon(Icons.travel_explore, color: AppColors.olive),
          title: const Text('من المكتبة الشاملة'),
          subtitle: const Text('برابط الكتاب في shamela.ws أو رقمه، ويصير نصاً تبحث فيه'),
          onTap: () => Navigator.pop(c, 'shamela'),
        ),
        ListTile(
          leading: const Icon(Icons.picture_as_pdf_outlined, color: AppColors.olive),
          title: const Text('ملف PDF من الهاتف'),
          onTap: () => Navigator.pop(c, 'pdf'),
        ),
        ListTile(
          leading: const Icon(Icons.menu_book_outlined, color: AppColors.olive),
          title: const Text('ملف EPUB من الهاتف'),
          subtitle: const Text('ومنها كتب الشاملة المحوّلة إلى EPUB'),
          onTap: () => Navigator.pop(c, 'epub'),
        ),
        const SizedBox(height: 8),
      ]),
    ),
  );
  if (v == null || !context.mounted) return;
  switch (v) {
    case 'shamela':
      await _addShamela(context, shelf: shelf);
    case 'pdf':
      await _addPdf(context, shelf: shelf);
    case 'epub':
      await _addEpub(context, shelf: shelf);
  }
}

Future<void> _addPdf(BuildContext context, {String? shelf}) async {
  final lib = context.read<AppState>().library;
  final path = await _pickPdf();
  if (path == null || !context.mounted) return;
  final res = await showDialog<_BookResult>(
    context: context,
    builder: (c) => _BookDialog(title: p.basenameWithoutExtension(path), perDay: 10, shelf: shelf),
  );
  if (res == null || !context.mounted) return;
  try {
    if (res.shelf != null) await lib.addShelf(res.shelf!);
    final b = await lib.addBook(path, res.title, perDay: res.perDay, shelf: res.shelf, alreadyRead: res.alreadyRead);
    if (context.mounted) toast(context, 'أُضيف «${b.title}» · ${b.pages} صفحة');
  } catch (_) {
    if (context.mounted) toast(context, 'تعذر فتح الملف. تأكد أنه PDF سليم.');
  }
}

Future<String?> _pickEpub() async {
  final files = await FilePicker.pickFiles(type: FileType.custom, allowedExtensions: const ['epub']);
  if (files.isEmpty) return null;
  return files.first.path;
}

Future<void> _addEpub(BuildContext context, {String? shelf}) async {
  final lib = context.read<AppState>().library;
  final src = await _pickEpub();
  if (src == null || !context.mounted) return;
  EpubBook book;
  try {
    book = parseEpub(await File(src).readAsBytes());
    if (book.pages.isEmpty) throw const FormatException();
  } catch (_) {
    if (context.mounted) toast(context, 'تعذر قراءة الملف. تأكد أنه EPUB سليم.');
    return;
  }
  if (!context.mounted) return;
  final res = await showDialog<_BookResult>(
    context: context,
    builder: (c) => _BookDialog(
      title: book.title.isNotEmpty ? book.title : p.basenameWithoutExtension(src),
      perDay: 10,
      shelf: shelf,
    ),
  );
  if (res == null || !context.mounted) return;
  final path = p.join(await booksDir(), 'epub_${DateTime.now().millisecondsSinceEpoch}.sqlite');
  try {
    final pages = await writeEpub(book, path);
    if (res.shelf != null) await lib.addShelf(res.shelf!);
    final b = await lib.addTextBook(path, res.title, pages,
        author: book.author.isEmpty ? null : book.author,
        source: 'epub',
        perDay: res.perDay,
        shelf: res.shelf,
        alreadyRead: res.alreadyRead);
    if (context.mounted) toast(context, 'أُضيف «${b.title}» · ${b.pages} صفحة');
  } catch (_) {
    await TextBookFile.delete(path);
    if (context.mounted) toast(context, 'تعذر حفظ الكتاب.');
  }
}

Future<(bool, int)?> _askShamelaId(BuildContext context) {
  final ctl = TextEditingController();
  String? error;
  return showDialog<(bool, int)>(
    context: context,
    builder: (c) => StatefulBuilder(
      builder: (c, set) {
        void submit() {
          final author = parseShamelaAuthorId(ctl.text);
          if (author != null) {
            Navigator.pop(c, (true, author));
            return;
          }
          final id = parseShamelaId(ctl.text);
          if (id == null) {
            set(() => error = 'الصق رابط كتاب أو مؤلف من shamela.ws، أو اكتب رقم الكتاب');
            return;
          }
          Navigator.pop(c, (false, id));
        }

        return AlertDialog(
          title: const Text('كتاب من المكتبة الشاملة'),
          content: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
            const Text(
              'افتح الكتاب في موقع shamela.ws وانسخ رابطه، ثم الصقه هنا. أو اكتب رقم الكتاب، وهو الرقم بعد book/ في الرابط.\n\nولتنزيل كل كتب مؤلف على رف باسمه، الصق رابط صفحة المؤلف (فيه author/).',
              style: TextStyle(fontSize: 14, height: 1.6),
            ),
            const SizedBox(height: 12),
            TextField(
              controller: ctl,
              autofocus: true,
              textDirection: TextDirection.ltr,
              decoration: InputDecoration(hintText: 'https://shamela.ws/book/1681', errorText: error),
              onSubmitted: (_) => submit(),
            ),
          ]),
          actions: [
            TextButton(onPressed: () => Navigator.pop(c), child: const Text('إلغاء')),
            FilledButton(onPressed: submit, child: const Text('التالي')),
          ],
        );
      },
    ),
  );
}

Future<void> _addShamela(BuildContext context, {String? shelf}) async {
  final lib = context.read<AppState>().library;
  final ask = await _askShamelaId(context);
  if (ask == null || !context.mounted) return;
  if (ask.$1) return _addAuthor(context, ask.$2);
  final id = ask.$2;
  final existing = lib.bySource('shamela:$id');
  if (existing != null) {
    toast(context, '«${existing.title}» في مكتبتك من قبل');
    return;
  }
  final job = ShamelaImport(id);
  final fetching = job.fetchInfo();
  showDialog<void>(
    context: context,
    barrierDismissible: false,
    builder: (c) => const AlertDialog(
      content: Row(children: [
        SizedBox(width: 22, height: 22, child: CircularProgressIndicator(strokeWidth: 2.5)),
        SizedBox(width: 16),
        Expanded(child: Text('أجلب بطاقة الكتاب من الشاملة…')),
      ]),
    ),
  );
  ShamelaInfo? info;
  try {
    info = await fetching;
  } catch (_) {}
  if (!context.mounted) {
    job.dispose();
    return;
  }
  Navigator.of(context, rootNavigator: true).pop();
  if (info == null || info.title.isEmpty) {
    job.dispose();
    toast(context, 'تعذر الوصول إلى الكتاب. تأكد من الاتصال بالإنترنت ومن رقم الكتاب.');
    return;
  }
  final meta = info;
  // القسم في الشاملة يُقترح رفاً للكتاب.
  final res = await showDialog<_BookResult>(
    context: context,
    builder: (c) => _BookDialog(
      title: meta.title,
      subtitle: meta.author.isEmpty ? null : meta.author,
      perDay: 10,
      shelf: shelf ?? meta.category,
    ),
  );
  if (res == null || !context.mounted) {
    job.dispose();
    return;
  }
  final path = await ShamelaImport.pathFor(id);
  if (!context.mounted) {
    job.dispose();
    return;
  }
  final pages = await Navigator.push<int>(
    context,
    MaterialPageRoute(fullscreenDialog: true, builder: (_) => _DownloadScreen(job: job, path: path, title: res.title)),
  );
  job.dispose();
  if (pages == null || !context.mounted) return;
  if (res.shelf != null) await lib.addShelf(res.shelf!);
  final b = await lib.addTextBook(path, res.title, pages,
      author: meta.author.isEmpty ? null : meta.author,
      source: 'shamela:$id',
      perDay: res.perDay,
      shelf: res.shelf,
      alreadyRead: res.alreadyRead);
  if (context.mounted) toast(context, 'أُضيف «${b.title}» · ${b.pages} صفحة');
}

/// كل كتب مؤلف من الشاملة: يختار المستخدم منها، وتنزل على رف باسم المؤلف.
Future<void> _addAuthor(BuildContext context, int authorId) async {
  final fetcher = ShamelaImport(0);
  final fetching = fetcher.fetchAuthor(authorId);
  showDialog<void>(
    context: context,
    barrierDismissible: false,
    builder: (c) => const AlertDialog(
      content: Row(children: [
        SizedBox(width: 22, height: 22, child: CircularProgressIndicator(strokeWidth: 2.5)),
        SizedBox(width: 16),
        Expanded(child: Text('أجلب قائمة كتب المؤلف من الشاملة…')),
      ]),
    ),
  );
  ShamelaAuthor? author;
  try {
    author = await fetching;
  } catch (_) {}
  fetcher.dispose();
  if (!context.mounted) return;
  Navigator.of(context, rootNavigator: true).pop();
  if (author == null || author.books.isEmpty) {
    toast(context, 'تعذر جلب كتب المؤلف. تأكد من الاتصال بالإنترنت ومن الرابط.');
    return;
  }
  final a = author;
  final plan = await showDialog<_AuthorPlan>(context: context, builder: (c) => _AuthorDialog(author: a));
  if (plan == null || plan.books.isEmpty || !context.mounted) return;
  await context.read<AppState>().library.addShelf(plan.shelf);
  if (!context.mounted) return;
  await Navigator.push<void>(
    context,
    MaterialPageRoute(fullscreenDialog: true, builder: (_) => _AuthorDownloadScreen(plan: plan)),
  );
}

class _AuthorPlan {
  final String shelf;
  final int perDay;
  final List<(int, String)> books;
  const _AuthorPlan(this.shelf, this.perDay, this.books);
}

class _AuthorDialog extends StatefulWidget {
  final ShamelaAuthor author;
  const _AuthorDialog({required this.author});

  @override
  State<_AuthorDialog> createState() => _AuthorDialogState();
}

class _AuthorDialogState extends State<_AuthorDialog> {
  late final shelf = TextEditingController(text: widget.author.name);
  late final Set<int> chosen;
  int perDay = 10;

  @override
  void initState() {
    super.initState();
    final lib = context.read<AppState>().library;
    chosen = {for (final b in widget.author.books) if (lib.bySource('shamela:${b.$1}') == null) b.$1};
  }

  @override
  void dispose() {
    shelf.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final lib = context.watch<AppState>().library;
    final pal = Palette.of(context);
    final books = widget.author.books;
    final available = books.where((b) => lib.bySource('shamela:${b.$1}') == null).toList();
    return AlertDialog(
      title: Text(widget.author.name.isEmpty ? 'كتب المؤلف' : widget.author.name),
      content: SizedBox(
        width: double.maxFinite,
        child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
          TextField(controller: shelf, decoration: const InputDecoration(labelText: 'اسم الرف')),
          const SizedBox(height: 10),
          Row(children: [
            Expanded(child: Text('${books.length} كتاباً · اخترت ${chosen.length}', style: const TextStyle(fontSize: 14))),
            TextButton(
              onPressed: () => setState(() {
                if (chosen.length == available.length) {
                  chosen.clear();
                } else {
                  chosen.addAll(available.map((b) => b.$1));
                }
              }),
              child: Text(chosen.length == available.length ? 'لا شيء' : 'الكل'),
            ),
          ]),
          Flexible(
            child: ListView(
              shrinkWrap: true,
              children: [
                for (final b in books)
                  if (lib.bySource('shamela:${b.$1}') != null)
                    ListTile(
                      dense: true,
                      contentPadding: EdgeInsets.zero,
                      leading: const Icon(Icons.check_circle, color: AppColors.sage),
                      title: Text(b.$2),
                      subtitle: Text('في مكتبتك', style: TextStyle(color: pal.muted, fontSize: 12)),
                    )
                  else
                    CheckboxListTile(
                      dense: true,
                      contentPadding: EdgeInsets.zero,
                      controlAffinity: ListTileControlAffinity.leading,
                      value: chosen.contains(b.$1),
                      onChanged: (v) => setState(() => v == true ? chosen.add(b.$1) : chosen.remove(b.$1)),
                      title: Text(b.$2),
                    ),
              ],
            ),
          ),
          const SizedBox(height: 8),
          Row(children: [
            const Expanded(child: Text('صفحات كل يوم لكل كتاب')),
            for (final n in const [5, 10, 20])
              Padding(
                padding: const EdgeInsetsDirectional.only(start: 4),
                child: ChoiceChip(label: Text('$n'), selected: perDay == n, onSelected: (_) => setState(() => perDay = n)),
              ),
          ]),
        ]),
      ),
      actions: [
        TextButton(onPressed: () => Navigator.pop(context), child: const Text('إلغاء')),
        FilledButton(
          onPressed: chosen.isEmpty || shelf.text.trim().isEmpty
              ? null
              : () => Navigator.pop(
                    context,
                    _AuthorPlan(shelf.text.trim(), perDay, [for (final b in books) if (chosen.contains(b.$1)) b]),
                  ),
          child: Text('نزّل ${chosen.length}'),
        ),
      ],
    );
  }
}

/// ينزّل كتب المؤلف واحداً بعد الآخر. كل كتاب يكتمل يدخل المكتبة فوراً،
/// فإن انقطع التنزيل بقي ما نزل، وما لم يكتمل يكمل من حيث وقف في المرة القادمة.
class _AuthorDownloadScreen extends StatefulWidget {
  final _AuthorPlan plan;
  const _AuthorDownloadScreen({required this.plan});

  @override
  State<_AuthorDownloadScreen> createState() => _AuthorDownloadScreenState();
}

class _AuthorDownloadScreenState extends State<_AuthorDownloadScreen> {
  int index = 0, done = 0, total = 0;
  final added = <String>[];
  final failed = <(int, String)>[];
  ShamelaImport? job;
  bool running = true, cancelled = false;

  @override
  void initState() {
    super.initState();
    _run(widget.plan.books);
  }

  Future<void> _run(List<(int, String)> books) async {
    final lib = context.read<AppState>().library;
    setState(() => running = true);
    await WakelockPlus.enable();
    for (final (i, b) in books.indexed) {
      if (cancelled || !mounted) break;
      if (lib.bySource('shamela:${b.$1}') != null) continue;
      setState(() {
        index = i;
        done = 0;
        total = 0;
      });
      final j = job = ShamelaImport(b.$1);
      j.progress.stream.listen((e) {
        if (!mounted) return;
        setState(() {
          done = e.$1;
          total = e.$2;
        });
      });
      try {
        final info = await j.fetchInfo();
        final path = await ShamelaImport.pathFor(b.$1);
        final pages = await j.download(path);
        final title = info.title.isEmpty ? b.$2 : info.title;
        await lib.addTextBook(path, title, pages,
            author: info.author.isEmpty ? null : info.author,
            source: 'shamela:${b.$1}',
            perDay: widget.plan.perDay,
            shelf: widget.plan.shelf);
        added.add(title);
      } on ImportCancelled {
        break;
      } catch (_) {
        failed.add(b);
      } finally {
        j.dispose();
        job = null;
      }
    }
    await WakelockPlus.disable();
    if (mounted) setState(() => running = false);
  }

  void _cancel() {
    cancelled = true;
    job?.cancel();
    if (!running && mounted) Navigator.pop(context);
  }

  @override
  Widget build(BuildContext context) {
    final pal = Palette.of(context);
    final books = widget.plan.books;
    final current = books[index.clamp(0, books.length - 1)];
    return PopScope(
      canPop: !running,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) _cancel();
      },
      child: Scaffold(
        appBar: AppBar(
          title: Text('رف «${widget.plan.shelf}»'),
          leading: IconButton(icon: const Icon(Icons.close), onPressed: running ? _cancel : () => Navigator.pop(context)),
        ),
        body: ListView(
          padding: const EdgeInsets.all(24),
          children: [
            if (running) ...[
              Text('الكتاب ${index + 1} من ${books.length}', style: TextStyle(color: pal.muted, fontSize: 13)),
              const SizedBox(height: 6),
              Text(current.$2,
                  style: const TextStyle(fontFamily: readingFont, fontSize: 19, fontWeight: FontWeight.w700, height: 1.45)),
              const SizedBox(height: 16),
              LinearProgressIndicator(
                value: total == 0 ? null : done / total,
                minHeight: 8,
                borderRadius: BorderRadius.circular(6),
              ),
              const SizedBox(height: 8),
              Text(total == 0 ? 'أبدأ…' : 'نُزّلت $done من $total صفحة', style: const TextStyle(fontSize: 14)),
              const SizedBox(height: 8),
              LinearProgressIndicator(
                value: books.isEmpty ? 0 : (index + (total == 0 ? 0 : done / total)) / books.length,
                minHeight: 4,
                borderRadius: BorderRadius.circular(4),
              ),
              const SizedBox(height: 16),
              Text(
                'يبقى التطبيق مفتوحاً أثناء التنزيل. كل كتاب يكتمل يدخل الرف فوراً، وإن أوقفت التنزيل بقي ما نزل.',
                style: TextStyle(color: pal.muted, fontSize: 13, height: 1.6),
              ),
            ] else ...[
              Text(
                cancelled ? 'أوقفت التنزيل.' : 'انتهى التنزيل.',
                style: const TextStyle(fontFamily: readingFont, fontSize: 19, fontWeight: FontWeight.w700, height: 1.45),
              ),
              const SizedBox(height: 8),
              Text('أُضيف ${added.length} كتاباً إلى رف «${widget.plan.shelf}».', style: const TextStyle(fontSize: 15)),
              if (failed.isNotEmpty) ...[
                const SizedBox(height: 16),
                Text('تعذر تنزيل ${failed.length}:', style: TextStyle(color: Theme.of(context).colorScheme.error)),
                for (final f in failed) Text('• ${f.$2}', style: const TextStyle(fontSize: 14, height: 1.6)),
                const SizedBox(height: 12),
                FilledButton.tonal(
                  onPressed: () {
                    final retry = [...failed];
                    failed.clear();
                    cancelled = false;
                    _run(retry);
                  },
                  child: const Text('أعد المحاولة'),
                ),
              ],
              const SizedBox(height: 16),
              FilledButton(onPressed: () => Navigator.pop(context), child: const Text('تم')),
            ],
          ],
        ),
      ),
    );
  }
}

/// ينزّل كتاب الشاملة ويعرض التقدم. يعيد عدد الصفحات، أو null إن أُلغي أو فشل.
class _DownloadScreen extends StatefulWidget {
  final ShamelaImport job;
  final String path;
  final String title;
  const _DownloadScreen({required this.job, required this.path, required this.title});

  @override
  State<_DownloadScreen> createState() => _DownloadScreenState();
}

class _DownloadScreenState extends State<_DownloadScreen> {
  int done = 0, total = 0;
  String? error;
  bool running = false;

  @override
  void initState() {
    super.initState();
    widget.job.progress.stream.listen((e) {
      if (!mounted) return;
      setState(() {
        done = e.$1;
        total = e.$2;
      });
    });
    _start();
  }

  Future<void> _start() async {
    setState(() {
      running = true;
      error = null;
    });
    await WakelockPlus.enable();
    try {
      final n = await widget.job.download(widget.path);
      await WakelockPlus.disable();
      if (mounted) Navigator.pop(context, n);
    } on ImportCancelled {
      await WakelockPlus.disable();
    } catch (_) {
      await WakelockPlus.disable();
      if (mounted) {
        setState(() {
          running = false;
          error = 'انقطع التنزيل. ما نُزّل محفوظ، وتكمل من حيث وقفت.';
        });
      }
    }
  }

  Future<void> _cancel() async {
    widget.job.cancel();
    await WakelockPlus.disable();
    if (mounted) Navigator.pop(context);
  }

  @override
  Widget build(BuildContext context) {
    final pal = Palette.of(context);
    final value = total == 0 ? null : done / total;
    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) _cancel();
      },
      child: Scaffold(
        appBar: AppBar(
          title: const Text('تنزيل من الشاملة'),
          leading: IconButton(icon: const Icon(Icons.close), onPressed: _cancel),
        ),
        body: Padding(
          padding: const EdgeInsets.all(24),
          child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            Text(widget.title,
                style: const TextStyle(fontFamily: readingFont, fontSize: 20, fontWeight: FontWeight.w700, height: 1.45)),
            const SizedBox(height: 24),
            LinearProgressIndicator(value: value, minHeight: 8, borderRadius: BorderRadius.circular(6)),
            const SizedBox(height: 12),
            Text(
              total == 0 ? 'أبدأ التنزيل…' : 'نُزّلت $done من $total صفحة (${((value ?? 0) * 100).round()}٪)',
              style: const TextStyle(fontSize: 15),
            ),
            const SizedBox(height: 16),
            Text(
              'يبقى التطبيق مفتوحاً أثناء التنزيل. الكتب الكبيرة تأخذ دقائق، وبعدها يُقرأ الكتاب بلا إنترنت.',
              style: TextStyle(color: pal.muted, fontSize: 13, height: 1.6),
            ),
            if (error != null) ...[
              const SizedBox(height: 20),
              Text(error!, style: TextStyle(color: Theme.of(context).colorScheme.error)),
              const SizedBox(height: 12),
              FilledButton(onPressed: running ? null : _start, child: const Text('أعد المحاولة')),
            ],
          ]),
        ),
      ),
    );
  }
}

class _BookResult {
  final String title;
  final int perDay;
  final String? shelf;
  final bool alreadyRead;
  const _BookResult(this.title, this.perDay, this.shelf, this.alreadyRead);
}

class _BookDialog extends StatefulWidget {
  final String title;
  final int perDay;
  final String? shelf;
  final String? subtitle;
  final bool editing;
  const _BookDialog({required this.title, required this.perDay, this.shelf, this.subtitle, this.editing = false});

  @override
  State<_BookDialog> createState() => _BookDialogState();
}

class _BookDialogState extends State<_BookDialog> {
  late final TextEditingController title = TextEditingController(text: widget.title);
  late int perDay = widget.perDay > 0 ? widget.perDay : 10;
  late bool wird = widget.perDay > 0;
  late String? shelf = widget.shelf;
  bool alreadyRead = false;

  @override
  void dispose() {
    title.dispose();
    super.dispose();
  }

  Future<void> _newShelf() async {
    final n = await askShelfName(context);
    if (n != null) setState(() => shelf = n);
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: Text(widget.editing ? 'تعديل الكتاب' : 'كتاب جديد'),
      content: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            TextField(
              controller: title,
              decoration: InputDecoration(labelText: 'اسم الكتاب', helperText: widget.subtitle),
            ),
            if (!widget.editing) ...[
              const SizedBox(height: 16),
              const Text('الرف'),
              const SizedBox(height: 6),
              Wrap(
                spacing: 6,
                runSpacing: 6,
                children: [
                  ChoiceChip(
                    label: const Text('بلا رف'),
                    selected: shelf == null,
                    onSelected: (_) => setState(() => shelf = null),
                  ),
                  for (final sh in {...context.read<AppState>().library.shelves, ?shelf})
                    ChoiceChip(label: Text(sh), selected: shelf == sh, onSelected: (_) => setState(() => shelf = sh)),
                  ActionChip(
                    avatar: const Icon(Icons.add, size: 16),
                    label: const Text('رف جديد'),
                    onPressed: _newShelf,
                  ),
                ],
              ),
              CheckboxListTile(
                contentPadding: EdgeInsets.zero,
                value: alreadyRead,
                onChanged: (v) => setState(() => alreadyRead = v ?? false),
                title: const Text('قرأته من قبل'),
              ),
            ],
            if (!alreadyRead) ...[
              const SizedBox(height: 12),
              SizedBox(
                width: double.infinity,
                child: SegmentedButton<bool>(
                  segments: const [
                    ButtonSegment(value: true, label: Text('ورد يومي')),
                    ButtonSegment(value: false, label: Text('قراءة حرة')),
                  ],
                  selected: {wird},
                  showSelectedIcon: false,
                  onSelectionChanged: (v) => setState(() => wird = v.first),
                ),
              ),
              if (!wird)
                Padding(
                  padding: const EdgeInsets.only(top: 8),
                  child: Text('يحفظ أين وصلت فقط، بلا ورد.', style: TextStyle(color: Palette.of(context).muted, fontSize: 13)),
                ),
            ],
            if (!alreadyRead && wird) ...[
              const SizedBox(height: 8),
              Row(
                children: [
                  const Expanded(child: Text('صفحات كل يوم')),
                  IconButton(
                    onPressed: perDay > 1 ? () => setState(() => perDay--) : null,
                    icon: const Icon(Icons.remove),
                  ),
                  Text('$perDay', style: const TextStyle(fontFamily: readingFont, fontSize: 19, fontWeight: FontWeight.w700, height: 1.45)),
                  IconButton(onPressed: () => setState(() => perDay++), icon: const Icon(Icons.add)),
                ],
              ),
              Wrap(
                spacing: 6,
                children: [
                  for (final n in const [5, 10, 20, 30])
                    ChoiceChip(label: Text('$n'), selected: perDay == n, onSelected: (_) => setState(() => perDay = n)),
                ],
              ),
            ],
          ],
        ),
      ),
      actions: [
        TextButton(onPressed: () => Navigator.pop(context), child: const Text('إلغاء')),
        FilledButton(
          onPressed: () {
            final t = title.text.trim();
            if (t.isEmpty) return;
            Navigator.pop(context, _BookResult(t, wird ? perDay : 0, shelf, alreadyRead));
          },
          child: const Text('حفظ'),
        ),
      ],
    );
  }
}

/// رأس المكتبة: العنوان وعدد الكتب، وتحته رف مرسوم عليه كتب.
class _LibraryHeader extends StatelessWidget {
  final int books;
  final int shelves;
  final List<HeadAction> actions;
  const _LibraryHeader({required this.books, required this.shelves, required this.actions});

  @override
  Widget build(BuildContext context) {
    final pal = Palette.of(context);
    final scheme = Theme.of(context).colorScheme;
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      Row(children: [
        Expanded(
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text('المكتبة',
                style: TextStyle(fontFamily: readingFont, fontSize: 26, fontWeight: FontWeight.w700, height: 1.3, color: scheme.onSurface)),
            if (books > 0)
              Text(
                [
                  books == 1 ? 'كتاب واحد' : books == 2 ? 'كتابان' : books <= 10 ? '$books كتب' : '$books كتاباً',
                  if (shelves > 0) shelves == 1 ? 'رف واحد' : shelves == 2 ? 'رفّان' : shelves <= 10 ? '$shelves رفوف' : '$shelves رفاً',
                ].join(' · '),
                style: TextStyle(color: pal.muted, fontSize: 13),
              ),
          ]),
        ),
        for (final a in actions)
          IconButton(tooltip: a.tooltip, onPressed: a.onTap, icon: Icon(a.icon, color: scheme.primary)),
      ]),
      const SizedBox(height: 6),
      SizedBox(height: 46, child: CustomPaint(painter: _ShelfPainter(plank: AppColors.wheat, dark: Theme.of(context).brightness == Brightness.dark))),
    ]);
  }
}

/// رف خشبي عليه صف من كعوب الكتب بأطوال وألوان هادئة.
class _ShelfPainter extends CustomPainter {
  final Color plank;
  final bool dark;
  const _ShelfPainter({required this.plank, required this.dark});

  static const _spines = [
    (11.0, 0.78, AppColors.olive), (8.0, 0.62, AppColors.wheat), (13.0, 0.9, AppColors.sage),
    (9.0, 0.7, Color(0xFF8A6D4B)), (12.0, 0.84, AppColors.olive), (7.0, 0.58, AppColors.sage),
    (10.0, 0.74, Color(0xFF5E6F74)), (14.0, 0.95, AppColors.wheat), (9.0, 0.66, AppColors.olive),
  ];

  @override
  void paint(Canvas canvas, Size size) {
    final base = size.height - 6;
    final alpha = dark ? 0.55 : 0.8;
    // مجموعتان من الكتب على طرفي الرف، وبينهما فراغ.
    void group(double startX, int from, int count, {bool lean = false}) {
      var x = startX;
      for (var i = 0; i < count; i++) {
        final (w, h, c) = _spines[(from + i) % _spines.length];
        final height = (base - 2) * h;
        final r = RRect.fromRectAndRadius(Rect.fromLTWH(x, base - height, w, height), const Radius.circular(2));
        canvas.drawRRect(r, Paint()..color = c.withValues(alpha: alpha));
        // شريطان على الكعب.
        final band = Paint()..color = Colors.white.withValues(alpha: dark ? 0.12 : 0.35);
        canvas.drawRect(Rect.fromLTWH(x + 1.5, base - height + height * 0.18, w - 3, 1.6), band);
        canvas.drawRect(Rect.fromLTWH(x + 1.5, base - height * 0.22, w - 3, 1.6), band);
        x += w + 2;
      }
      if (lean) {
        canvas.save();
        canvas.translate(x + 2, base);
        canvas.rotate(-0.28);
        final h = (base - 2) * 0.8;
        canvas.drawRRect(RRect.fromRectAndRadius(Rect.fromLTWH(0, -h, 11, h), const Radius.circular(2)),
            Paint()..color = const Color(0xFF8A6D4B).withValues(alpha: alpha));
        canvas.restore();
      }
    }

    group(size.width * 0.04, 0, 6, lean: true);
    group(size.width * 0.62, 3, 7);
    final plankRect = RRect.fromRectAndRadius(Rect.fromLTWH(0, base, size.width, 6), const Radius.circular(3));
    canvas.drawRRect(plankRect, Paint()..color = plank.withValues(alpha: dark ? 0.5 : 0.75));
  }

  @override
  bool shouldRepaint(covariant _ShelfPainter old) => old.plank != plank || old.dark != dark;
}

const _covers = [AppColors.olive, AppColors.sage, Color(0xFF8A6D4B), Color(0xFF5E6F74), AppColors.wheat];

/// بطاقة كتاب مربعة: العنوان والمؤلف، وحال الورد أو القراءة، والتقدم.
class BookCard extends StatelessWidget {
  final Book book;
  const BookCard({super.key, required this.book});

  @override
  Widget build(BuildContext context) {
    final s = context.watch<AppState>();
    final lib = s.library;
    final b = lib.byId(book.id) ?? book;
    final pal = Palette.of(context);
    final scheme = Theme.of(context).colorScheme;
    final t = b.hasWird ? lib.todayOf(b.id) : null;
    final exists = b.fileExists;
    final cover = _covers[b.id % _covers.length];
    final done = t?.done ?? false;

    String status;
    IconData? icon;
    Color statusColor = pal.muted;
    if (b.finished) {
      status = 'قرأته';
      icon = Icons.check_circle;
      statusColor = AppColors.sage;
    } else if (!exists) {
      status = b.shamelaId != null ? 'نزّله من جديد' : 'اختر ملفه';
      icon = Icons.error_outline;
      statusColor = scheme.error;
    } else if (t != null) {
      final target = t.target;
      final read = t.readCount.clamp(0, target);
      status = done ? 'أتممت ورد اليوم' : 'اليوم $read من $target';
      icon = done ? Icons.check_circle : Icons.flag_outlined;
      statusColor = done ? AppColors.sage : AppColors.wheat;
    } else {
      status = b.position <= 1 ? 'لم تبدأ' : 'وصلت ص ${b.position - 1}';
      icon = Icons.bookmark_outline;
    }

    return Material(
      color: pal.card,
      borderRadius: BorderRadius.circular(14),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: exists ? () => openBook(context, b) : () => _relink(context, b),
        onLongPress: () => _showMenu(context, b),
        child: Container(
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(14),
            border: Border.all(color: pal.line),
          ),
          child: Row(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            // كعب الكتاب.
            Container(width: 7, color: cover.withValues(alpha: b.finished ? 0.35 : 0.85)),
            Expanded(
              child: Padding(
                padding: const EdgeInsetsDirectional.fromSTEB(12, 10, 4, 12),
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    Expanded(
                      child: Padding(
                        padding: const EdgeInsets.only(top: 2),
                        child: Text(
                          b.title,
                          maxLines: 3,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(fontFamily: readingFont, fontSize: 16, fontWeight: FontWeight.w700, height: 1.45),
                        ),
                      ),
                    ),
                    SizedBox(
                      width: 30,
                      height: 30,
                      child: IconButton(
                        padding: EdgeInsets.zero,
                        iconSize: 18,
                        tooltip: 'خيارات',
                        icon: Icon(Icons.more_vert, color: pal.muted),
                        onPressed: () => _showMenu(context, b),
                      ),
                    ),
                  ]),
                  if (b.author != null && b.author!.isNotEmpty)
                    Padding(
                      padding: const EdgeInsets.only(top: 2),
                      child: Text(b.author!, maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(color: pal.muted, fontSize: 12)),
                    ),
                  const Spacer(),
                  Padding(
                    padding: const EdgeInsetsDirectional.only(end: 8),
                    child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                      Row(children: [
                        Icon(icon, size: 15, color: statusColor),
                        const SizedBox(width: 5),
                        Expanded(
                          child: Text(status, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w500)),
                        ),
                        if (!b.finished)
                          Text('${(b.progress * 100).round()}٪', style: TextStyle(color: pal.muted, fontSize: 12)),
                      ]),
                      const SizedBox(height: 7),
                      LinearProgressIndicator(
                        value: b.finished ? 1 : b.progress,
                        minHeight: 5,
                        borderRadius: BorderRadius.circular(4),
                        color: b.finished ? AppColors.sage : null,
                      ),
                    ]),
                  ),
                ]),
              ),
            ),
          ]),
        ),
      ),
    );
  }

  Future<void> _relink(BuildContext context, Book b) async {
    final lib = context.read<AppState>().library;
    final sid = b.shamelaId;
    if (sid != null) {
      final job = ShamelaImport(sid);
      final path = await ShamelaImport.pathFor(sid);
      if (!context.mounted) {
        job.dispose();
        return;
      }
      final pages = await Navigator.push<int>(
        context,
        MaterialPageRoute(fullscreenDialog: true, builder: (_) => _DownloadScreen(job: job, path: path, title: b.title)),
      );
      job.dispose();
      if (pages != null) await lib.relinkText(b, path, pages);
      return;
    }
    if (b.isText) {
      final src = await _pickEpub();
      if (src == null) return;
      final path = p.join(await booksDir(), 'epub_${DateTime.now().millisecondsSinceEpoch}.sqlite');
      try {
        final pages = await writeEpub(parseEpub(await File(src).readAsBytes()), path);
        await TextBookFile.delete(b.filePath);
        await lib.relinkText(b, path, pages);
      } catch (_) {
        await TextBookFile.delete(path);
        if (context.mounted) toast(context, 'تعذر قراءة الملف.');
      }
      return;
    }
    final path = await _pickPdf();
    if (path == null) return;
    try {
      await lib.relink(b, path);
    } catch (_) {
      if (context.mounted) toast(context, 'تعذر فتح الملف.');
    }
  }

  Future<void> _showMenu(BuildContext context, Book b) async {
    final lib = context.read<AppState>().library;
    final t = b.hasWird ? lib.todayOf(b.id) : null;
    final finish = lib.finishDate(b);
    final pal = Palette.of(context);
    final v = await showModalBottomSheet<String>(
      context: context,
      showDragHandle: true,
      builder: (c) {
        Widget item(String value, IconData icon, String label) =>
            ListTile(leading: Icon(icon), title: Text(label), onTap: () => Navigator.pop(c, value));
        return SafeArea(
          child: SingleChildScrollView(
            child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(20, 0, 20, 8),
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Text(b.title, style: const TextStyle(fontFamily: readingFont, fontSize: 18, fontWeight: FontWeight.w700, height: 1.45)),
                  Text(
                    [
                      '${b.pages} صفحة',
                      b.finished ? 'قرأته' : b.hasWird ? '${b.perDay} كل يوم' : 'قراءة حرة',
                      if (finish != null) 'الختم ${gregorianFull(finish)}',
                      if (lib.streakOf(b.id) > 1) 'خطك ${daysWord(lib.streakOf(b.id))}',
                    ].join(' · '),
                    style: TextStyle(color: pal.muted, fontSize: 13),
                  ),
                ]),
              ),
              if (t != null && !t.done) item('paper', Icons.menu_book, 'قرأت ورد اليوم من نسخة ورقية'),
              item('edit', Icons.edit_outlined, 'الاسم وطريقة القراءة'),
              item('shelf', Icons.shelves, 'انقله إلى رف'),
              item('pos', Icons.bookmark_outline, 'غيّر موضع القراءة'),
              item('benefits', Icons.lightbulb_outline, 'فوائد هذا الكتاب'),
              if (b.finished)
                item('restart', Icons.replay, 'أعد قراءته من أوله')
              else
                item('finish', Icons.done_all, 'قرأته كله'),
              item('relink', b.shamelaId != null ? Icons.cloud_download_outlined : Icons.folder_open,
                  b.shamelaId != null ? 'نزّله من الشاملة من جديد' : 'اختر الملف من جديد'),
              item('del', Icons.delete_outline, 'حذف'),
            ]),
          ),
        );
      },
    );
    if (v == null || !context.mounted) return;
    switch (v) {
      case 'paper':
        await lib.markTodayDone(b);
      case 'edit':
        final res = await showDialog<_BookResult>(
          context: context,
          builder: (c) => _BookDialog(title: b.title, perDay: b.perDay, editing: true),
        );
        if (res != null) await lib.update(b, title: res.title, perDay: res.perDay);
      case 'shelf':
        await pickShelfFor(context, b);
      case 'finish':
        await lib.markFinished(b);
        if (context.mounted) toast(context, 'بارك الله لك، أُضيف «${b.title}» إلى ما قرأته');
      case 'restart':
        await lib.restart(b);
      case 'pos':
        final ctl = TextEditingController(text: '${b.position}');
        final n = await showDialog<int>(
          context: context,
          builder: (c) => AlertDialog(
            title: const Text('من أي صفحة تكمل؟'),
            content: TextField(
              controller: ctl,
              keyboardType: TextInputType.number,
              decoration: InputDecoration(hintText: 'من 1 إلى ${b.pages}'),
            ),
            actions: [
              TextButton(onPressed: () => Navigator.pop(c), child: const Text('إلغاء')),
              FilledButton(onPressed: () => Navigator.pop(c, int.tryParse(ctl.text)), child: const Text('حفظ')),
            ],
          ),
        );
        if (n != null) await lib.update(b, position: n.clamp(1, b.pages + 1));
      case 'benefits':
        openBenefitsPage(context, source: b.title);
      case 'relink':
        await _relink(context, b);
      case 'del':
        final ok = await showDialog<bool>(
          context: context,
          builder: (c) => AlertDialog(
            title: const Text('حذف الكتاب'),
            content: Text('يُحذف «${b.title}» وسجله. فوائده تبقى في الدفتر.'),
            actions: [
              TextButton(onPressed: () => Navigator.pop(c, false), child: const Text('إلغاء')),
              FilledButton(onPressed: () => Navigator.pop(c, true), child: const Text('احذف')),
            ],
          ),
        );
        if (ok == true) await lib.remove(b);
    }
  }
}

Future<String?> askShelfName(BuildContext context, {String initial = '', String title = 'رف جديد'}) {
  final ctl = TextEditingController(text: initial);
  return showDialog<String>(
    context: context,
    builder: (c) => AlertDialog(
      title: Text(title),
      content: TextField(
        controller: ctl,
        autofocus: true,
        decoration: const InputDecoration(hintText: 'مثلاً: العقيدة، الفقه، العمل'),
        onSubmitted: (v) => Navigator.pop(c, v.trim().isEmpty ? null : v.trim()),
      ),
      actions: [
        TextButton(onPressed: () => Navigator.pop(c), child: const Text('إلغاء')),
        FilledButton(
          onPressed: () => Navigator.pop(c, ctl.text.trim().isEmpty ? null : ctl.text.trim()),
          child: const Text('حفظ'),
        ),
      ],
    ),
  );
}

Future<void> pickShelfFor(BuildContext context, Book b) async {
  final lib = context.read<AppState>().library;
  const none = '\u0000none', add = '\u0000add';
  final v = await showModalBottomSheet<String>(
    context: context,
    builder: (c) => SafeArea(
      child: ListView(
        shrinkWrap: true,
        children: [
          Padding(
            padding: const EdgeInsets.all(16),
            child: Text('رف «${b.title}»', style: const TextStyle(fontFamily: readingFont, fontSize: 18, fontWeight: FontWeight.w700, height: 1.45)),
          ),
          for (final sh in lib.shelves)
            ListTile(
              leading: const Icon(Icons.shelves),
              title: Text(sh),
              trailing: b.shelf == sh ? const Icon(Icons.check, color: AppColors.sage) : null,
              onTap: () => Navigator.pop(c, sh),
            ),
          ListTile(
            leading: const Icon(Icons.inbox_outlined),
            title: const Text('بلا رف'),
            trailing: b.shelf == null ? const Icon(Icons.check, color: AppColors.sage) : null,
            onTap: () => Navigator.pop(c, none),
          ),
          ListTile(leading: const Icon(Icons.add), title: const Text('رف جديد'), onTap: () => Navigator.pop(c, add)),
        ],
      ),
    ),
  );
  if (v == null || !context.mounted) return;
  if (v == add) {
    final n = await askShelfName(context);
    if (n != null) await lib.setShelf(b, n);
  } else {
    await lib.setShelf(b, v == none ? null : v);
  }
}

/// إدارة الرفوف: إضافة، إعادة تسمية، ترتيب، حذف.
class ShelvesScreen extends StatelessWidget {
  const ShelvesScreen({super.key});

  @override
  Widget build(BuildContext context) {
    final lib = context.watch<AppState>().library;
    final pal = Palette.of(context);
    final shelves = lib.shelves;
    return Scaffold(
      appBar: AppBar(title: const Text('الرفوف')),
      floatingActionButton: FloatingActionButton.extended(
        onPressed: () async {
          final n = await askShelfName(context);
          if (n != null) await lib.addShelf(n);
        },
        icon: const Icon(Icons.add),
        label: const Text('رف جديد'),
      ),
      body: shelves.isEmpty
          ? Center(
              child: Padding(
                padding: const EdgeInsets.all(32),
                child: Text(
                  'لا رفوف بعد. أضف رفاً لكل باب: العقيدة، الفقه، الحديث، العمل…',
                  textAlign: TextAlign.center,
                  style: TextStyle(color: pal.muted, fontSize: 15, height: 1.7),
                ),
              ),
            )
          : ListView(
              padding: const EdgeInsets.fromLTRB(12, 8, 12, 96),
              children: [
                for (final (i, sh) in shelves.indexed)
                  Card(
                    child: ListTile(
                      leading: const Icon(Icons.shelves, color: AppColors.wheat),
                      title: Text(sh),
                      subtitle: Text('${lib.books.where((b) => b.shelf == sh).length} كتاب'),
                      trailing: PopupMenuButton<String>(
                        onSelected: (v) async {
                          switch (v) {
                            case 'up':
                              await lib.moveShelf(sh, -1);
                            case 'down':
                              await lib.moveShelf(sh, 1);
                            case 'rename':
                              final n = await askShelfName(context, initial: sh, title: 'إعادة تسمية الرف');
                              if (n != null) await lib.renameShelf(sh, n);
                            case 'del':
                              if (!context.mounted) return;
                              final ok = await showDialog<bool>(
                                context: context,
                                builder: (c) => AlertDialog(
                                  title: Text('حذف رف «$sh»'),
                                  content: const Text('يُحذف الرف فقط، وتبقى كتبه في المكتبة بلا رف.'),
                                  actions: [
                                    TextButton(onPressed: () => Navigator.pop(c, false), child: const Text('إلغاء')),
                                    FilledButton(onPressed: () => Navigator.pop(c, true), child: const Text('احذف')),
                                  ],
                                ),
                              );
                              if (ok == true) await lib.deleteShelf(sh);
                          }
                        },
                        itemBuilder: (_) => [
                          if (i > 0) const PopupMenuItem(value: 'up', child: Text('انقله للأعلى')),
                          if (i < shelves.length - 1) const PopupMenuItem(value: 'down', child: Text('انقله للأسفل')),
                          const PopupMenuItem(value: 'rename', child: Text('إعادة تسمية')),
                          const PopupMenuItem(value: 'del', child: Text('حذف')),
                        ],
                      ),
                    ),
                  ),
              ],
            ),
    );
  }
}
