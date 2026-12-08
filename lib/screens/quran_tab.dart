import 'dart:async';

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../db/quran_db.dart';
import '../state/app_state.dart';
import '../state/quran_review.dart';
import '../theme.dart';
import '../util/arabic.dart';
import '../widgets/brand.dart';
import '../widgets/ornaments.dart';
import 'quran_notes.dart';
import 'quran_reader.dart';
import 'quran_setup.dart';

export 'quran_setup.dart' show openWirdManager, openWirdEditor;

class QuranTab extends StatefulWidget {
  const QuranTab({super.key});

  @override
  State<QuranTab> createState() => _QuranTabState();
}

class _QuranTabState extends State<QuranTab> {
  final _q = TextEditingController();
  Timer? _debounce;
  List<Aya>? hits;

  @override
  void dispose() {
    _q.dispose();
    _debounce?.cancel();
    super.dispose();
  }

  void _onChanged(String v) {
    _debounce?.cancel();
    _debounce = Timer(const Duration(milliseconds: 350), () async {
      if (v.trim().length < 2) {
        if (mounted) setState(() => hits = null);
        return;
      }
      final r = await context.read<AppState>().quranDb.search(v, limit: 100);
      if (mounted && _q.text == v) setState(() => hits = r);
    });
  }

  @override
  Widget build(BuildContext context) {
    final s = context.watch<AppState>();
    final q = s.quran;
    final pal = Palette.of(context);
    return SafeArea(
      child: CustomScrollView(slivers: [
        SliverPadding(
          padding: const EdgeInsets.fromLTRB(16, 12, 16, 0),
          sliver: SliverList.list(children: [
            Headpiece(
              title: 'المصحف',
              actions: [
                HeadAction(Icons.sticky_note_2_outlined, 'الغلطات والمتشابهات',
                    () => Navigator.push(context, MaterialPageRoute(builder: (_) => const QuranNotesScreen()))),
                HeadAction(Icons.tune, 'إدارة الورد', () => openWirdManager(context)),
              ],
            ),
            const SizedBox(height: 6),
            const SizedBox(height: 10),
            if (!q.enabled)
              const _Intro()
            else ...[
              for (final w in q.todays) ...[QuranWirdCard(w), const SizedBox(height: 10)],
              Align(
                alignment: AlignmentDirectional.centerStart,
                child: TextButton.icon(
                  onPressed: () => openWirdManager(context),
                  icon: const Icon(Icons.tune, size: 19),
                  label: Text(q.wirds.length == 1 ? 'إدارة الورد: أضف ورداً آخر أو عدّله' : 'إدارة الورد'),
                ),
              ),
            ],
            const SizedBox(height: 12),
            // حيث توقفت والتسميع في لوح واحد بنصفين.
            Card(
              clipBehavior: Clip.antiAlias,
              child: IntrinsicHeight(
                child: Row(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                  Expanded(
                    child: _HalfTile(
                      icon: Icons.bookmark_outline,
                      title: 'حيث توقفت',
                      detail: 'ص ${q.lastPage} · ${s.quranDb.suraOfPage(q.lastPage).name}',
                      onTap: () => openMushaf(context, q.lastPage),
                    ),
                  ),
                  VerticalDivider(width: 1, indent: 12, endIndent: 12, color: pal.line),
                  Expanded(
                    child: _HalfTile(
                      icon: Icons.mic_none,
                      title: 'سمّع من حفظك',
                      detail: 'يتبعك وينبّهك على الخطأ',
                      onTap: () => openMushaf(context, q.lastPage, listen: true),
                    ),
                  ),
                ]),
              ),
            ),
            const SizedBox(height: 18),
            TextField(
              controller: _q,
              onChanged: (v) {
                setState(() {});
                _onChanged(v);
              },
              textInputAction: TextInputAction.search,
              decoration: InputDecoration(
                hintText: 'ابحث في القرآن بكلمة أو أكثر',
                prefixIcon: const Icon(Icons.search),
                suffixIcon: _q.text.isEmpty
                    ? null
                    : IconButton(
                        icon: const Icon(Icons.close),
                        onPressed: () {
                          _q.clear();
                          setState(() => hits = null);
                        },
                      ),
              ),
            ),
            const SizedBox(height: 18),
            SectionHead(hits == null ? 'فهرس السور' : hits!.length >= 100 ? 'أول 100 آية' : '${hits!.length} آية'),
          ]),
        ),
        if (hits != null)
          SliverPadding(
            padding: const EdgeInsets.fromLTRB(16, 0, 16, 24),
            sliver: SliverList.separated(
              itemCount: hits!.length,
              separatorBuilder: (_, _) => const SizedBox(height: 8),
              itemBuilder: (c, i) {
                final a = hits![i];
                return SectionCard(
                  padding: const EdgeInsets.fromLTRB(16, 10, 16, 10),
                  onTap: () => openMushaf(context, a.page, sura: a.sura, aya: a.aya),
                  child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    Text('سورة ${s.quranDb.suras[a.sura - 1].name} · الآية ${a.aya} · ص ${a.page}',
                        style: TextStyle(color: pal.muted, fontSize: 12.5)),
                    Text(QuranDb.stripNumber(a.text),
                        style: const TextStyle(fontFamily: quranFont, fontSize: 20, height: 1.9)),
                  ]),
                );
              },
            ),
          )
        else
        SliverPadding(
          padding: const EdgeInsets.fromLTRB(16, 0, 16, 24),
          sliver: SliverToBoxAdapter(
            child: Card(
              child: Column(children: [
                for (final sura in s.quranDb.suras) ...[
                  if (sura.id > 1) Divider(height: 1, indent: 16, endIndent: 16, color: pal.line),
                  InkWell(
                    onTap: () => openMushaf(context, sura.firstPage),
                    child: Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 7),
                      child: Row(children: [
                        Rosette('${sura.id}', size: 32),
                        const SizedBox(width: 12),
                        Expanded(
                          child: Text('سورة ${sura.name}',
                              style: const TextStyle(fontFamily: readingFont, fontSize: 17, fontWeight: FontWeight.w700, height: 1.4)),
                        ),
                        Text('${sura.ayat} آية · ص ${sura.firstPage}', style: TextStyle(color: pal.muted, fontSize: 12.5, fontFeatures: const [FontFeature.tabularFigures()])),
                      ]),
                    ),
                  ),
                ],
              ]),
            ),
          ),
        ),
      ]),
    );
  }
}

void openMushaf(BuildContext context, int page,
        {List<int>? portion,
        String? title,
        int? sura,
        int? aya,
        Future<void> Function()? onFinish,
        int? wirdId,
        bool listen = false}) =>
    Navigator.push(
      context,
      MaterialPageRoute(
        builder: (_) => QuranReader(
          page: page,
          portion: portion,
          portionTitle: title,
          highlightSura: sura,
          highlightAya: aya,
          onFinishPortion: onFinish,
          wirdId: wirdId,
          listenAnywhere: listen,
        ),
      ),
    );

/// يفتح ورد اليوم في المصحف من حيث وقف فيه.
void openQuranWird(BuildContext context, QuranWird w) {
  final q = context.read<AppState>().quran;
  final pages = w.pages;
  if (pages.isEmpty) return;
  final start = w.done || w.reached < w.from ? w.from : w.reached.clamp(w.from, w.to);
  openMushaf(context, start,
      portion: pages, title: w.name, wirdId: w.id, onFinish: w.done ? null : () => q.markDone(w.id, true));
}

class _Intro extends StatelessWidget {
  const _Intro();

  @override
  Widget build(BuildContext context) {
    final pal = Palette.of(context);
    return SectionCard(
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        const Text('ورد يومي من المصحف', style: TextStyle(fontFamily: readingFont, fontSize: 19, fontWeight: FontWeight.w700, height: 1.45)),
        const SizedBox(height: 6),
        Text('تحدّد من أين تبدأ وكم صفحة كل يوم أو في كم يوم تختم، ويمضي بك الورد في المصحف بالترتيب حتى تختم ثم يبدأ من جديد. ولك أن تجعل أكثر من ورد: ورد الصباح وورد المساء.',
            style: TextStyle(color: pal.muted, fontSize: 14, height: 1.6)),
        const SizedBox(height: 14),
        SizedBox(
          width: double.infinity,
          child: FilledButton(onPressed: () => openWirdEditor(context), child: const Text('حدّد وردك')),
        ),
      ]),
    );
  }
}

/// بطاقة ورد من أوراد القرآن لليوم: من أي صفحة إلى أي صفحة، وكم قرأ منه.
class QuranWirdCard extends StatelessWidget {
  final QuranWird w;
  const QuranWirdCard(this.w, {super.key});

  @override
  Widget build(BuildContext context) {
    final s = context.watch<AppState>();
    final q = s.quran;
    final pal = Palette.of(context);
    final read = w.readCount;
    final total = w.pages.length;
    final first = s.quranDb.suraOfPage(w.from).name;
    final last = s.quranDb.suraOfPage(w.to).name;
    return SectionCard(
      padding: const EdgeInsets.fromLTRB(18, 16, 18, 14),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Row(children: [
          Expanded(
            child: Text(w.name, style: const TextStyle(fontFamily: readingFont, fontSize: 18, fontWeight: FontWeight.w700, height: 1.45)),
          ),
          Text(t(w.done, read, total), style: TextStyle(color: w.done ? AppColors.sage : pal.muted, fontSize: 14, fontWeight: FontWeight.w500)),
        ]),
        const SizedBox(height: 2),
        Text(
          'من صفحة ${w.from} إلى صفحة ${w.to} · ${first == last ? 'سورة $first' : 'من $first إلى $last'}',
          style: TextStyle(color: pal.muted, fontSize: 13.5),
        ),
        const SizedBox(height: 12),
        LinearProgressIndicator(value: total == 0 ? 0 : read / total, minHeight: 5, borderRadius: BorderRadius.circular(4)),
        const SizedBox(height: 12),
        Row(children: [
          Expanded(
            child: FilledButton(
              onPressed: () => openQuranWird(context, w),
              child: Text(w.done ? 'اقرأ مرة أخرى' : read == 0 ? 'ابدأ من صفحة ${w.from}' : 'أكمل من صفحة ${w.reached}'),
            ),
          ),
          const SizedBox(width: 8),
          IconButton.outlined(
            tooltip: w.done ? 'إلغاء الإتمام' : 'قرأته',
            onPressed: () => q.markDone(w.id, !w.done),
            icon: Icon(w.done ? Icons.check_circle : Icons.check, color: w.done ? AppColors.sage : null),
          ),
        ]),
        Padding(
          padding: const EdgeInsets.only(top: 8),
          child: Text(
            [
              '${w.perDay} صفحة كل يوم',
              if (w.khatmas > 0) 'ختماتك: ${w.khatmas}',
              'الختم بعد ${daysWord(w.daysToKhatma)}',
            ].join(' · '),
            style: TextStyle(color: pal.muted, fontSize: 12.5),
          ),
        ),
      ]),
    );
  }

  static String t(bool done, int read, int total) => done ? 'تمّ' : '$read من $total';
}

class _HalfTile extends StatelessWidget {
  final IconData icon;
  final String title;
  final String detail;
  final VoidCallback onTap;
  const _HalfTile({required this.icon, required this.title, required this.detail, required this.onTap});

  @override
  Widget build(BuildContext context) {
    final pal = Palette.of(context);
    return InkWell(
      onTap: onTap,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(14, 14, 14, 12),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Icon(icon, color: AppColors.wheat, size: 22),
          const SizedBox(height: 6),
          Text(title, style: const TextStyle(fontFamily: readingFont, fontSize: 17, fontWeight: FontWeight.w700, height: 1.4)),
          Text(detail, maxLines: 2, style: TextStyle(color: pal.muted, fontSize: 12.5, height: 1.5)),
        ]),
      ),
    );
  }
}
