import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../db/quran_db.dart';
import '../services/notifications.dart';
import '../state/app_state.dart';
import '../state/quran_review.dart';
import '../theme.dart';
import '../util/arabic.dart';
import '../widgets/brand.dart';
import '../widgets/ornaments.dart';

/// إدارة أوراد القرآن: كل الأوراد (ورد الصباح، ورد المساء…) مع ورد اليوم من كل منها،
/// ومنها يُضاف ورد أو يُعدَّل أو يُحذف.
class WirdManageScreen extends StatelessWidget {
  const WirdManageScreen({super.key});

  @override
  Widget build(BuildContext context) {
    final s = context.watch<AppState>();
    final q = s.quran;
    final pal = Palette.of(context);
    return Scaffold(
      appBar: AppBar(title: const Text('إدارة الورد')),
      floatingActionButton: FloatingActionButton.extended(
        onPressed: () => openWirdEditor(context),
        icon: const Icon(Icons.add),
        label: Text(q.wirds.isEmpty ? 'حدّد وردك' : 'أضف ورداً'),
      ),
      body: q.wirds.isEmpty
          ? Padding(
              padding: const EdgeInsets.all(28),
              child: Center(
                child: Text(
                  'لم تحدّد ورداً بعد.\nحدّد من أين تبدأ وكم صفحة كل يوم، ولك أن تضيف أكثر من ورد: ورد الصباح وورد المساء مثلاً.',
                  textAlign: TextAlign.center,
                  style: TextStyle(color: pal.muted, fontSize: 15, height: 1.7),
                ),
              ),
            )
          : ReorderableListView(
              padding: const EdgeInsets.fromLTRB(16, 12, 16, 100),
              onReorderItem: q.reorder,
              header: Padding(
                padding: const EdgeInsets.fromLTRB(4, 0, 4, 10),
                child: Text(
                  'كل الأوراد تظهر في الصفحة الرئيسية بهذا الترتيب. اضغط على ورد لتعدّله، واسحبه لتغيّر مكانه.',
                  style: TextStyle(color: pal.muted, fontSize: 13, height: 1.6),
                ),
              ),
              children: [
                for (final w in q.wirds)
                  Padding(
                    key: ValueKey(w.id),
                    padding: const EdgeInsets.only(bottom: 10),
                    child: _WirdTile(w),
                  ),
              ],
            ),
    );
  }
}

class _WirdTile extends StatelessWidget {
  final QuranWird w;
  const _WirdTile(this.w);

  @override
  Widget build(BuildContext context) {
    final db = context.read<AppState>().quranDb;
    final pal = Palette.of(context);
    final a = db.suraOfPage(w.from > 0 ? w.from : w.next).name, b = db.suraOfPage(w.to > 0 ? w.to : w.next).name;
    return SectionCard(
      padding: const EdgeInsets.fromLTRB(16, 12, 8, 12),
      onTap: () => openWirdEditor(context, w),
      child: Row(children: [
        Expanded(
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(w.name, style: const TextStyle(fontFamily: readingFont, fontSize: 18, fontWeight: FontWeight.w700, height: 1.45)),
            Text(
              w.pages.isEmpty
                  ? 'يبدأ من صفحة ${w.next}'
                  : 'اليوم: من ص ${w.from} إلى ص ${w.to} · ${a == b ? 'سورة $a' : '$a إلى $b'}${w.done ? ' · تمّ' : ''}',
              style: TextStyle(fontSize: 13.5, color: w.done ? AppColors.sage : null),
            ),
            const SizedBox(height: 2),
            Text(
              [
                '${w.perDay} صفحة كل يوم',
                'الختم بعد ${daysWord(w.daysToKhatma)}',
                if (w.reminderTime != null) 'التذكير ${formatTime(w.reminderTime!)}',
                if (w.khatmas > 0) 'ختمات: ${w.khatmas}',
              ].join(' · '),
              style: TextStyle(color: pal.muted, fontSize: 12.5),
            ),
          ]),
        ),
        const Icon(Icons.edit_outlined, size: 20),
        const SizedBox(width: 4),
        const Icon(Icons.drag_indicator, size: 20),
      ]),
    );
  }
}

void openWirdManager(BuildContext context) =>
    Navigator.push(context, MaterialPageRoute(builder: (_) => const WirdManageScreen()));

void openWirdEditor(BuildContext context, [QuranWird? w]) =>
    Navigator.push(context, MaterialPageRoute(builder: (_) => WirdEditScreen(wird: w)));

/// إضافة ورد أو تعديله: اسمه، ومن أين يبدأ، وكم صفحة كل يوم أو في كم يوم يختم، والتذكير.
class WirdEditScreen extends StatefulWidget {
  final QuranWird? wird;
  const WirdEditScreen({super.key, this.wird});

  @override
  State<WirdEditScreen> createState() => _WirdEditScreenState();
}

class _WirdEditScreenState extends State<WirdEditScreen> {
  static const _names = ['ورد الصباح', 'ورد المساء', 'ورد الليل', 'ورد المراجعة'];
  late final TextEditingController name;
  late int perDay;
  late int start;
  bool startChanged = false;

  /// الخطة بعدد الأيام: يُحسب عدد الصفحات من المدة.
  bool byDays = false;
  int days = 30;
  TimeOfDay? reminder;

  @override
  void initState() {
    super.initState();
    final w = widget.wird;
    final q = context.read<AppState>().quran;
    name = TextEditingController(
      text: w?.name ??
          (q.wirds.isEmpty
              ? 'ورد القرآن'
              : _names.firstWhere((n) => q.wirds.every((x) => x.name != n), orElse: () => 'ورد ${q.wirds.length + 1}')),
    );
    perDay = w?.perDay ?? (q.wirds.isEmpty ? 20 : 10);
    start = w?.position ?? 1;
    reminder = w?.reminderTime;
    days = _daysFor(perDay);
  }

  @override
  void dispose() {
    name.dispose();
    super.dispose();
  }

  int get _left => quranPages - start + 1;
  int _daysFor(int n) => (_left / n).ceil();
  int get _perDay => byDays ? (_left / days).ceil().clamp(1, quranPages) : perDay;

  bool saving = false;

  Future<void> _save() async {
    if (saving) return;
    setState(() => saving = true);
    final q = context.read<AppState>().quran;
    final n = name.text.trim().isEmpty ? 'ورد القرآن' : name.text.trim();
    final isNew = widget.wird == null;
    try {
      if (reminder != null) {
        try {
          await Reminders.requestPermission();
        } catch (_) {
          // طلب الإذن لا يمنع الحفظ.
        }
      }
      await q.saveWird(
        id: widget.wird?.id,
        name: n,
        perDay: _perDay,
        start: isNew || startChanged ? start : null,
        reminder: () => reminder == null ? null : timeKey(reminder!),
      );
      if (!mounted) return;
      toast(context, '${isNew ? 'أُضيف' : 'حُفظ'} $n${q.scheduleFailed ? '، وتعذّر ضبط التذكير' : ''}');
      Navigator.pop(context);
    } catch (e) {
      if (mounted) toast(context, 'تعذّر الحفظ: $e');
    } finally {
      if (mounted) setState(() => saving = false);
    }
  }

  Future<void> _delete() async {
    final w = widget.wird!;
    final ok = await showDialog<bool>(
      context: context,
      builder: (c) => AlertDialog(
        title: Text('حذف ${w.name}؟'),
        content: const Text('يُحذف هذا الورد وموضعه. الملاحظات على الآيات تبقى.'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(c, false), child: const Text('إلغاء')),
          FilledButton(onPressed: () => Navigator.pop(c, true), child: const Text('احذف')),
        ],
      ),
    );
    if (ok != true || !mounted) return;
    await context.read<AppState>().quran.deleteWird(w.id);
    if (mounted) Navigator.pop(context);
  }

  void _setStart(int p) => setState(() {
        start = p.clamp(1, quranPages);
        startChanged = true;
      });

  Future<void> _pickStart(QuranDb db) async {
    final picked = await showModalBottomSheet<int>(
      context: context,
      isScrollControlled: true,
      builder: (c) => _StartPicker(db: db, current: start),
    );
    if (picked != null) _setStart(picked);
  }

  @override
  Widget build(BuildContext context) {
    final s = context.watch<AppState>();
    final db = s.quranDb;
    final pal = Palette.of(context);
    final n = _perDay;
    final to = (start + n - 1).clamp(1, quranPages);
    final total = _daysFor(n);
    final a = db.suraOfPage(start).name, b = db.suraOfPage(to).name;
    return Scaffold(
      appBar: AppBar(
        title: Text(widget.wird == null ? 'ورد جديد' : 'تعديل الورد'),
        actions: [
          if (widget.wird != null) IconButton(tooltip: 'حذف الورد', icon: const Icon(Icons.delete_outline), onPressed: _delete),
        ],
      ),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(18, 6, 18, 16),
        children: [
          const _Head('اسم الورد'),
          TextField(controller: name, decoration: const InputDecoration(hintText: 'ورد الصباح')),
          const SizedBox(height: 8),
          Wrap(spacing: 8, runSpacing: 4, children: [
            for (final x in _names)
              ActionChip(label: Text(x), onPressed: () => setState(() => name.text = x)),
          ]),
          const _Head('من أين تبدأ؟'),
          Card(
            child: ListTile(
              title: Text('صفحة $start · سورة ${db.suraOfPage(start).name}'),
              subtitle: Text('الجزء ${db.juzOfPage(start)}${start == 1 ? ' · من أول المصحف' : ''}'),
              trailing: const Icon(Icons.edit_outlined),
              onTap: () => _pickStart(db),
            ),
          ),
          const _Head('خطة الختم'),
          SegmentedButton<bool>(
            segments: const [
              ButtonSegment(value: false, label: Text('صفحات كل يوم')),
              ButtonSegment(value: true, label: Text('ختمة في مدة')),
            ],
            selected: {byDays},
            onSelectionChanged: (v) => setState(() {
              byDays = v.first;
              if (byDays) {
                days = _daysFor(perDay);
              } else {
                perDay = _perDay;
              }
            }),
          ),
          const SizedBox(height: 12),
          if (!byDays) ...[
            Wrap(spacing: 10, runSpacing: 10, children: [
              for (final k in const [5, 10, 15, 20, 30, 40])
                ChoiceChip(label: Text('$k ${k <= 10 ? 'صفحات' : 'صفحة'}'), selected: perDay == k, onSelected: (_) => setState(() => perDay = k)),
            ]),
            const SizedBox(height: 8),
            _Stepper(
              label: 'عدد آخر:',
              value: perDay,
              min: 1,
              max: 200,
              onChanged: (v) => setState(() => perDay = v),
            ),
          ] else ...[
            Wrap(spacing: 10, runSpacing: 10, children: [
              for (final (k, t) in const [(7, 'أسبوع'), (15, 'نصف شهر'), (30, 'شهر'), (60, 'شهرين'), (90, 'ثلاثة أشهر')])
                ChoiceChip(label: Text(t), selected: days == k, onSelected: (_) => setState(() => days = k)),
            ]),
            const SizedBox(height: 8),
            _Stepper(
              label: 'عدد الأيام:',
              value: days,
              min: 1,
              max: 999,
              onChanged: (v) => setState(() => days = v),
            ),
          ],
          const SizedBox(height: 12),
          SectionCard(
            color: pal.soft,
            padding: const EdgeInsets.fromLTRB(16, 12, 16, 12),
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(
                'وردك: من صفحة $start إلى صفحة $to',
                style: const TextStyle(fontFamily: readingFont, fontSize: 17, fontWeight: FontWeight.w700, height: 1.5),
              ),
              Text(
                '$n ${n <= 10 ? 'صفحات' : 'صفحة'} كل يوم · ${a == b ? 'سورة $a' : 'من $a إلى $b'}',
                style: const TextStyle(fontSize: 14),
              ),
              const SizedBox(height: 4),
              Text(
                'تختم ${start == 1 ? 'المصحف' : 'إلى آخر المصحف'} بعد ${daysWord(total)}، ${roughDuration(total)} تقريباً، ثم يبدأ الورد من أوله. '
                'وكل يوم يبدأ ورده من حيث انتهى ورد أمس، فإن لم تتمّه بقي كما هو.',
                style: TextStyle(color: pal.muted, fontSize: 13, height: 1.6),
              ),
            ]),
          ),
          const _Head('التذكير'),
          Card(
            child: SwitchListTile(
              title: Text('ذكّرني بـ${name.text.trim().isEmpty ? 'الورد' : name.text.trim()}'),
              subtitle: Text(reminder == null ? 'مطفأ' : formatTime(reminder!)),
              value: reminder != null,
              onChanged: (v) async {
                if (!v) {
                  setState(() => reminder = null);
                  return;
                }
                final t = await showTimePicker(
                  context: context,
                  initialTime: reminder ?? (name.text.contains('المساء') ? const TimeOfDay(hour: 17, minute: 0) : const TimeOfDay(hour: 5, minute: 30)),
                );
                if (t != null) setState(() => reminder = t);
              },
            ),
          ),
        ],
      ),
      bottomNavigationBar: SafeArea(
        minimum: const EdgeInsets.fromLTRB(18, 8, 18, 12),
        child: FilledButton(
          onPressed: saving ? null : _save,
          child: Text(widget.wird == null ? 'احفظ الورد' : 'حفظ'),
        ),
      ),
    );
  }
}

class _Stepper extends StatelessWidget {
  final String label;
  final int value, min, max;
  final ValueChanged<int> onChanged;
  const _Stepper({required this.label, required this.value, required this.min, required this.max, required this.onChanged});

  @override
  Widget build(BuildContext context) => Row(children: [
        Text(label, style: const TextStyle(fontSize: 15)),
        const SizedBox(width: 8),
        IconButton.outlined(onPressed: value > min ? () => onChanged(value - 1) : null, icon: const Icon(Icons.remove)),
        SizedBox(
          width: 56,
          child: Text('$value', textAlign: TextAlign.center, style: const TextStyle(fontSize: 20, fontWeight: FontWeight.w700)),
        ),
        IconButton.outlined(onPressed: value < max ? () => onChanged(value + 1) : null, icon: const Icon(Icons.add)),
      ]);
}

/// اختيار موضع البدء: برقم صفحة، أو بأول سورة، أو بأول جزء.
class _StartPicker extends StatefulWidget {
  final QuranDb db;
  final int current;
  const _StartPicker({required this.db, required this.current});

  @override
  State<_StartPicker> createState() => _StartPickerState();
}

class _StartPickerState extends State<_StartPicker> {
  int tab = 0;
  late final page = TextEditingController(text: '${widget.current}');

  @override
  void dispose() {
    page.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final db = widget.db;
    final pal = Palette.of(context);
    return DraggableScrollableSheet(
      expand: false,
      initialChildSize: 0.75,
      builder: (c, ctrl) => Column(children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 16, 16, 8),
          child: SegmentedButton<int>(
            segments: const [
              ButtonSegment(value: 0, label: Text('صفحة')),
              ButtonSegment(value: 1, label: Text('سورة')),
              ButtonSegment(value: 2, label: Text('جزء')),
            ],
            selected: {tab},
            onSelectionChanged: (v) => setState(() => tab = v.first),
          ),
        ),
        Expanded(
          child: switch (tab) {
            0 => ListView(controller: ctrl, padding: const EdgeInsets.all(16), children: [
                TextField(
                  controller: page,
                  autofocus: true,
                  keyboardType: TextInputType.number,
                  decoration: const InputDecoration(labelText: 'رقم الصفحة', hintText: 'من 1 إلى 604'),
                  onSubmitted: (v) => _pickPage(c, v),
                ),
                const SizedBox(height: 12),
                FilledButton(onPressed: () => _pickPage(c, page.text), child: const Text('ابدأ من هذه الصفحة')),
              ]),
            1 => ListView.builder(
                controller: ctrl,
                itemCount: db.suras.length,
                itemBuilder: (c, i) {
                  final s = db.suras[i];
                  return ListTile(
                    leading: Rosette('${s.id}', size: 30),
                    title: Text('سورة ${s.name}'),
                    trailing: Text('ص ${s.firstPage}', style: TextStyle(color: pal.muted)),
                    onTap: () => Navigator.pop(c, s.firstPage),
                  );
                },
              ),
            _ => ListView.builder(
                controller: ctrl,
                itemCount: 30,
                itemBuilder: (c, i) {
                  final p = db.juzPages(i + 1).first;
                  return ListTile(
                    leading: SizedBox(width: 28, child: Text('${i + 1}', style: const TextStyle(fontFamily: readingFont, fontSize: 17))),
                    title: Text('الجزء ${i + 1}'),
                    subtitle: Text('صفحة $p · سورة ${db.suraOfPage(p).name}'),
                    onTap: () => Navigator.pop(c, p),
                  );
                },
              ),
          },
        ),
      ]),
    );
  }

  void _pickPage(BuildContext c, String v) {
    final p = int.tryParse(v.trim());
    if (p == null || p < 1 || p > quranPages) {
      toast(context, 'اكتب رقماً من 1 إلى 604');
      return;
    }
    Navigator.pop(c, p);
  }
}

class _Head extends StatelessWidget {
  final String text;
  const _Head(this.text);

  @override
  Widget build(BuildContext context) =>
      Padding(padding: const EdgeInsets.fromLTRB(4, 22, 4, 8), child: Label(text));
}
