import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../state/achievements.dart';
import '../state/app_state.dart';
import '../theme.dart';
import '../util/arabic.dart';
import '../widgets/brand.dart';

void openAchievementsPage(BuildContext context) =>
    Navigator.push(context, MaterialPageRoute(builder: (_) => const AchievementsScreen()));

enum AchievementPeriod { month, year, all }

/// إنجازات فترة: ما أُتمّ في الشهر أو السنة المختارة، أو كله.
List<Achievement> achievementsIn(List<Achievement> all, AchievementPeriod period, DateTime at) => [
      for (final a in all)
        if (period == AchievementPeriod.all ||
            (a.finished.year == at.year && (period == AchievementPeriod.year || a.finished.month == at.month)))
          a,
    ];

/// سجل الإنجازات: كل كتاب أتمّه وكل ختمة، مرتبة بالتاريخ، مع خلاصة الشهر أو السنة.
class AchievementsScreen extends StatefulWidget {
  const AchievementsScreen({super.key});

  @override
  State<AchievementsScreen> createState() => _AchievementsScreenState();
}

class _AchievementsScreenState extends State<AchievementsScreen> {
  var period = AchievementPeriod.month;
  late DateTime at;

  @override
  void initState() {
    super.initState();
    final now = DateTime.now();
    at = DateTime(now.year, now.month);
  }

  void _shift(int d) => setState(() {
        at = period == AchievementPeriod.month ? DateTime(at.year, at.month + d) : DateTime(at.year + d, at.month);
      });

  String get _periodTitle => switch (period) {
        AchievementPeriod.month => '${monthNames[at.month - 1]} ${at.year}',
        AchievementPeriod.year => 'سنة ${at.year}',
        AchievementPeriod.all => 'منذ البداية',
      };

  @override
  Widget build(BuildContext context) {
    final s = context.watch<AppState>();
    final pal = Palette.of(context);
    final list = achievementsIn(s.achievements, period, at);
    final books = list.where((a) => a.kind == 'book').toList();
    final quran = list.where((a) => a.kind == 'quran').length;
    final hadith = list.where((a) => a.kind == 'hadith').length;
    final pages = books.fold(0, (m, a) => m + a.amount);
    final now = DateTime.now();
    final atEnd = period == AchievementPeriod.month
        ? at.year == now.year && at.month == now.month
        : at.year == now.year;

    return Scaffold(
      appBar: AppBar(title: const Text('إنجازاتي')),
      floatingActionButton: FloatingActionButton.extended(
        onPressed: () => editAchievement(context),
        icon: const Icon(Icons.add),
        label: const Text('أضف كتاباً قرأته'),
      ),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(16, 8, 16, 96),
        children: [
          SegmentedButton<AchievementPeriod>(
            segments: const [
              ButtonSegment(value: AchievementPeriod.month, label: Text('الشهر')),
              ButtonSegment(value: AchievementPeriod.year, label: Text('السنة')),
              ButtonSegment(value: AchievementPeriod.all, label: Text('الكل')),
            ],
            selected: {period},
            showSelectedIcon: false,
            onSelectionChanged: (v) => setState(() {
              period = v.first;
              at = DateTime(now.year, now.month);
            }),
          ),
          const SizedBox(height: 10),
          Row(children: [
            if (period != AchievementPeriod.all)
              IconButton(icon: const Icon(Icons.chevron_right), tooltip: 'السابق', onPressed: () => _shift(-1)),
            Expanded(
              child: Text(_periodTitle,
                  textAlign: TextAlign.center,
                  style: const TextStyle(fontFamily: readingFont, fontSize: 18, fontWeight: FontWeight.w700, height: 1.45)),
            ),
            if (period != AchievementPeriod.all)
              IconButton(
                  icon: const Icon(Icons.chevron_left), tooltip: 'التالي', onPressed: atEnd ? null : () => _shift(1)),
          ]),
          const SizedBox(height: 8),
          GridView.count(
            crossAxisCount: 2,
            shrinkWrap: true,
            physics: const NeverScrollableScrollPhysics(),
            mainAxisSpacing: 10,
            crossAxisSpacing: 10,
            childAspectRatio: 2.1,
            children: [
              _Num(books.isEmpty ? '0' : booksWord(books.length), 'كتب أتممتها'),
              _Num(pages == 0 ? '0' : pagesWord(pages), 'صفحات هذه الكتب'),
              _Num(quran == 0 ? '0' : khatmasWord(quran), 'ختمات القرآن'),
              _Num(hadith == 0 ? '0' : booksWord(hadith), 'كتب حديث ختمتها'),
            ],
          ),
          const SizedBox(height: 14),
          if (list.isEmpty)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 36, horizontal: 12),
              child: Text(
                period == AchievementPeriod.all
                    ? 'حين تُتمّ كتاباً من مكتبتك أو تختم القرآن يظهر هنا مع تاريخه.'
                    : 'لا إنجاز في هذه الفترة بعد.',
                textAlign: TextAlign.center,
                style: TextStyle(color: pal.muted, fontSize: 15, height: 1.6),
              ),
            )
          else
            ..._grouped(context, list),
        ],
      ),
    );
  }

  /// في السنة والكل يُقسم السجل بالأشهر.
  List<Widget> _grouped(BuildContext context, List<Achievement> list) {
    if (period == AchievementPeriod.month) return [for (final a in list) AchievementTile(a)];
    final out = <Widget>[];
    String? head;
    for (final a in list) {
      final h = period == AchievementPeriod.year
          ? monthNames[a.finished.month - 1]
          : '${monthNames[a.finished.month - 1]} ${a.finished.year}';
      if (h != head) {
        head = h;
        final n = list.where((x) => x.finished.year == a.finished.year && x.finished.month == a.finished.month).length;
        out.add(Padding(
          padding: EdgeInsets.only(top: out.isEmpty ? 0 : 12, bottom: 6, right: 4),
          child: Label('$h · $n'),
        ));
      }
      out.add(AchievementTile(a));
    }
    return out;
  }
}

class AchievementTile extends StatelessWidget {
  final Achievement a;
  const AchievementTile(this.a, {super.key});

  @override
  Widget build(BuildContext context) {
    final pal = Palette.of(context);
    final icon = switch (a.kind) {
      'quran' => Icons.auto_stories_outlined,
      'hadith' => Icons.format_quote_outlined,
      _ => Icons.menu_book_outlined,
    };
    final days = a.days;
    final details = [
      if (a.subtitle != null && a.subtitle!.isNotEmpty) a.subtitle!,
      if (a.amount > 0) a.unitWord,
      if (days != null) 'في ${daysWord(days)}',
    ].join(' · ');
    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: SectionCard(
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
        onTap: () => editAchievement(context, a),
        child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
          CircleAvatar(
            radius: 20,
            backgroundColor: AppColors.wheatLight,
            child: Icon(icon, color: AppColors.olive, size: 21),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(a.title,
                  style: const TextStyle(fontFamily: readingFont, fontSize: 17, fontWeight: FontWeight.w700, height: 1.45)),
              if (details.isNotEmpty) Text(details, style: TextStyle(color: pal.muted, fontSize: 13.5)),
              if (a.note != null && a.note!.isNotEmpty)
                Padding(
                  padding: const EdgeInsets.only(top: 4),
                  child: Text(a.note!, style: const TextStyle(fontSize: 14, height: 1.5)),
                ),
            ]),
          ),
          const SizedBox(width: 8),
          Column(crossAxisAlignment: CrossAxisAlignment.end, children: [
            Text('${a.finished.day} ${monthNames[a.finished.month - 1]}',
                style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w500)),
            Text('${a.finished.year}', style: TextStyle(color: pal.muted, fontSize: 12)),
          ]),
        ]),
      ),
    );
  }
}

class _Num extends StatelessWidget {
  final String value;
  final String label;
  const _Num(this.value, this.label);

  @override
  Widget build(BuildContext context) => SectionCard(
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisAlignment: MainAxisAlignment.center, children: [
          FittedBox(
              child: Text(value,
                  style: const TextStyle(fontFamily: readingFont, fontSize: 20, fontWeight: FontWeight.w700, height: 1.4))),
          Text(label,
              style: TextStyle(color: Palette.of(context).muted, fontSize: 13),
              maxLines: 1,
              overflow: TextOverflow.ellipsis),
        ]),
      );
}

/// يضيف إنجازاً (كتاباً قُرئ خارج التطبيق) أو يعدّل واحداً: العنوان والمؤلف والصفحات والتاريخ وملاحظة.
Future<void> editAchievement(BuildContext context, [Achievement? a]) async {
  final s = context.read<AppState>();
  final isBook = a == null || a.kind == 'book';
  final title = TextEditingController(text: a?.title ?? '');
  final author = TextEditingController(text: a?.subtitle ?? '');
  final pages = TextEditingController(text: a == null || a.amount == 0 ? '' : '${a.amount}');
  final note = TextEditingController(text: a?.note ?? '');
  var date = a?.finished ?? DateTime.now();

  final result = await showModalBottomSheet<String>(
    context: context,
    isScrollControlled: true,
    showDragHandle: true,
    builder: (ctx) => StatefulBuilder(
      builder: (ctx, setSheet) => Padding(
        padding: EdgeInsets.fromLTRB(18, 0, 18, MediaQuery.of(ctx).viewInsets.bottom + 18),
        child: SafeArea(
          child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            Text(a == null ? 'كتاب قرأته' : 'الإنجاز', style: Theme.of(ctx).textTheme.titleLarge),
            const SizedBox(height: 12),
            if (isBook) ...[
              TextField(controller: title, decoration: const InputDecoration(labelText: 'اسم الكتاب')),
              const SizedBox(height: 8),
              TextField(controller: author, decoration: const InputDecoration(labelText: 'المؤلف (اختياري)')),
              const SizedBox(height: 8),
              TextField(
                controller: pages,
                keyboardType: TextInputType.number,
                decoration: const InputDecoration(labelText: 'عدد الصفحات (اختياري)'),
              ),
            ] else
              Text([a.title, if (a.subtitle != null) a.subtitle!].join(' · '),
                  style: const TextStyle(fontFamily: readingFont, fontSize: 17, height: 1.45)),
            const SizedBox(height: 8),
            TextField(controller: note, maxLines: 2, decoration: const InputDecoration(labelText: 'ملاحظة (اختيارية)')),
            const SizedBox(height: 8),
            ListTile(
              contentPadding: EdgeInsets.zero,
              leading: const Icon(Icons.event_outlined),
              title: const Text('تاريخ الإتمام'),
              subtitle: Text('${gregorianFull(date)} · ${hijriLong(date)}'),
              onTap: () async {
                final d = await showDatePicker(
                    context: ctx, initialDate: date, firstDate: DateTime(1990), lastDate: DateTime.now());
                if (d != null) setSheet(() => date = DateTime(d.year, d.month, d.day, 12));
              },
            ),
            const SizedBox(height: 8),
            Row(children: [
              if (a != null)
                TextButton.icon(
                  onPressed: () => Navigator.pop(ctx, 'delete'),
                  icon: const Icon(Icons.delete_outline),
                  label: const Text('حذف من السجل'),
                ),
              const Spacer(),
              FilledButton(onPressed: () => Navigator.pop(ctx, 'save'), child: const Text('حفظ')),
            ]),
          ]),
        ),
      ),
    ),
  );

  if (result == 'delete' && a != null) {
    if (!context.mounted) return;
    final ok = await showDialog<bool>(
      context: context,
      builder: (c) => AlertDialog(
        content: Text('حذف «${a.title}» من سجل الإنجازات؟ لا يُحذف الكتاب من المكتبة.'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(c, false), child: const Text('إلغاء')),
          TextButton(onPressed: () => Navigator.pop(c, true), child: const Text('حذف')),
        ],
      ),
    );
    if (ok == true) await s.deleteAchievement(a);
    return;
  }
  if (result != 'save') return;
  if (isBook && title.text.trim().isEmpty) {
    if (context.mounted) toast(context, 'اكتب اسم الكتاب');
    return;
  }
  // يبقى الوقت من التاريخ الأصلي إن لم يتغير اليوم، حتى لا يتبدّل ترتيب ما أُتمّ في يوم واحد.
  final keep = a != null && dateOnly(a.finished) == dateOnly(date);
  final at = keep ? a.finishedAt : date.toIso8601String();
  final n = Achievement(
    id: a?.id,
    kind: a?.kind ?? 'book',
    ref: a?.ref,
    title: isBook ? title.text.trim() : a.title,
    subtitle: isBook ? (author.text.trim().isEmpty ? null : author.text.trim()) : a.subtitle,
    amount: isBook ? (int.tryParse(pages.text.trim()) ?? 0) : a.amount,
    startedAt: a?.startedAt != null && a!.startedAt!.compareTo(at) <= 0 ? a.startedAt : null,
    finishedAt: at,
    note: note.text.trim().isEmpty ? null : note.text.trim(),
  );
  if (a == null) {
    await s.addAchievement(n);
  } else {
    await s.updateAchievement(n);
  }
}
