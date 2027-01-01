import 'dart:convert';
import 'dart:math';

import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite/sqflite.dart';

import '../db/quran_db.dart';
import '../services/notifications.dart';
import '../util/arabic.dart';
import '../util/ranges.dart';
import 'achievements.dart';

/// صفحات ورد يوم واحد: من [next] عدد [perDay] صفحة، ولا يتجاوز آخر المصحف
/// (يُختم المصحف في آخر يوم ثم يبدأ الورد من أوله). دالة نقية لتسهل تجربتها.
List<int> wirdPages(int next, int perDay) {
  final from = next.clamp(1, quranPages);
  final to = min(from + max(1, perDay) - 1, quranPages);
  return [for (var p = from; p <= to; p++) p];
}

/// سجل ورد القرآن ليوم. يُحفظ في جدول quran_logs القديم: الصفحات في new_pages
/// وأعلى صفحة بلغها في recent_pages، والإتمام في new_done.
class QuranLog {
  final String date;
  final List<int> pages;
  final int reached;
  final bool done;
  const QuranLog(this.date, this.pages, {this.reached = 0, this.done = false});

  bool get isEmpty => pages.isEmpty;
  bool get complete => done && !isEmpty;

  /// كم صفحة قرأ منها (بحسب أبعد صفحة فتحها).
  int get readCount => done ? pages.length : pages.where((p) => p <= reached).length;

  QuranLog copyWith({int? reached, bool? done}) =>
      QuranLog(date, pages, reached: reached ?? this.reached, done: done ?? this.done);

  Map<String, Object?> toRow() => {
        'date': date,
        'new_pages': formatRanges(pages),
        'recent_pages': reached > 0 ? '$reached' : '',
        'old_pages': '',
        'new_done': done ? 1 : 0,
        'recent_done': 0,
        'old_done': 0,
      };

  factory QuranLog.fromRow(Map<String, Object?> r) {
    // سجلات المراجعة القديمة: نعدّ صفحاتها كلها، وتمامها تمام أجزائها.
    final pages = {
      ...parseRanges(r['new_pages'] as String),
      ...parseRanges(r['old_pages'] as String),
    }.toList()
      ..sort();
    final reached = int.tryParse(r['recent_pages'] as String? ?? '') ?? 0;
    final oldStyle = (r['old_pages'] as String).isNotEmpty || ((r['recent_pages'] as String).contains('-') || (r['recent_pages'] as String).contains(','));
    final done = oldStyle
        ? (r['new_done'] == 1 || (r['new_pages'] as String).isEmpty) && (r['old_done'] == 1 || (r['old_pages'] as String).isEmpty)
        : r['new_done'] == 1;
    return QuranLog(r['date'] as String, pages, reached: oldStyle ? 0 : reached, done: done);
  }
}

class QuranNote {
  final int? id;
  final int sura;
  final int aya;
  final String kind; // mistake | mutashabih | tadabbur
  final String note;
  final String createdAt;
  const QuranNote({this.id, required this.sura, required this.aya, required this.kind, this.note = '', required this.createdAt});

  factory QuranNote.fromRow(Map<String, Object?> r) => QuranNote(
        id: r['id'] as int,
        sura: r['sura'] as int,
        aya: r['aya'] as int,
        kind: r['kind'] as String,
        note: r['note'] as String,
        createdAt: r['created_at'] as String,
      );
}

const noteKinds = {'mistake': 'خطأ في الحفظ', 'mutashabih': 'متشابه', 'tadabbur': 'تدبّر'};

/// ورد من أوراد القرآن: اسم (ورد الصباح، ورد المساء…)، وعدد صفحاته كل يوم، ومن أين
/// يمضي في المصحف، مع ورد اليوم منه: من أي صفحة إلى أي صفحة، وأين وصل، وهل أتمّه.
class QuranWird {
  final int id;
  final String name;

  /// عدد الصفحات كل يوم.
  final int perDay;

  /// أول صفحة في ورده القادم.
  final int next;
  final int khatmas;

  /// وقت التذكير «HH:mm»، أو لا تذكير.
  final String? reminder;

  /// ورد اليوم: تاريخه وصفحاته وأبعد صفحة فتحها وتمامه.
  final String? date;
  final int from, to, reached;
  final bool done;

  const QuranWird({
    required this.id,
    required this.name,
    required this.perDay,
    this.next = 1,
    this.khatmas = 0,
    this.reminder,
    this.date,
    this.from = 0,
    this.to = 0,
    this.reached = 0,
    this.done = false,
  });

  List<int> get pages => from <= 0 ? const [] : [for (var p = from; p <= to; p++) p];

  /// كم صفحة قرأ من ورد اليوم (بحسب أبعد صفحة فتحها).
  int get readCount => done ? pages.length : (reached < from ? 0 : (reached.clamp(from, to) - from + 1));

  /// من أين يبدأ ورد اليوم إن لم يتمّه، وإلا من أين يبدأ ورد الغد.
  int get position => date != null && !done && from > 0 ? from : next;

  /// كم يوماً بقي على ختم المصحف بهذا الورد.
  int get daysToKhatma => ((quranPages - position + 1) / perDay).ceil();

  TimeOfDay? get reminderTime => parseTime(reminder);

  QuranWird copyWith({
    String? name,
    int? perDay,
    int? next,
    int? khatmas,
    String? Function()? reminder,
    String? date,
    int? from,
    int? to,
    int? reached,
    bool? done,
  }) =>
      QuranWird(
        id: id,
        name: name ?? this.name,
        perDay: perDay ?? this.perDay,
        next: next ?? this.next,
        khatmas: khatmas ?? this.khatmas,
        reminder: reminder != null ? reminder() : this.reminder,
        date: date ?? this.date,
        from: from ?? this.from,
        to: to ?? this.to,
        reached: reached ?? this.reached,
        done: done ?? this.done,
      );

  Map<String, Object?> toJson() => {
        'id': id,
        'name': name,
        'perDay': perDay,
        'next': next,
        'khatmas': khatmas,
        'reminder': reminder,
        'date': date,
        'from': from,
        'to': to,
        'reached': reached,
        'done': done,
      };

  factory QuranWird.fromJson(Map<String, dynamic> j) => QuranWird(
        id: j['id'] as int,
        name: j['name'] as String? ?? 'ورد القرآن',
        perDay: (j['perDay'] as int? ?? 20).clamp(1, quranPages),
        next: (j['next'] as int? ?? 1).clamp(1, quranPages),
        khatmas: j['khatmas'] as int? ?? 0,
        reminder: j['reminder'] as String?,
        date: j['date'] as String?,
        from: j['from'] as int? ?? 0,
        to: j['to'] as int? ?? 0,
        reached: j['reached'] as int? ?? 0,
        done: j['done'] as bool? ?? false,
      );

  /// ورد اليوم بتاريخ [day]، يبدأ من موضعه ويمضي [perDay] صفحة.
  /// إن لم يتمّ الورد السابق بقي ما وصل إليه فيه، فيفتح الورد حيث وقف.
  QuranWird startDay(String day) {
    final p = wirdPages(next, perDay);
    final keep = !done && reached >= p.first && reached <= p.last;
    return copyWith(date: day, from: p.first, to: p.last, reached: keep ? reached : 0, done: false);
  }
}

/// أوراد القرآن: ورد واحد أو أكثر (كورد الصباح وورد المساء)، كل منها يمضي في المصحف
/// بالترتيب حتى يختم ثم يبدأ من أوله، مع الملاحظات على الآيات.
///
/// تُحفظ الأوراد في الإعدادات (q_wirds) فتدخل في النسخة الاحتياطية.
class QuranReview {
  final QuranDb db;
  final Database Function() userDb;
  final SharedPreferences Function() prefs;
  final DateTime Function() clock;
  final VoidCallback changed;
  final Future<void> Function() reschedule;
  QuranReview({
    required this.db,
    required this.userDb,
    required this.prefs,
    required this.clock,
    required this.changed,
    required this.reschedule,
  });

  List<QuranNote> notes = [];
  List<QuranWird> wirds = [];

  SharedPreferences get _p => prefs();
  bool get enabled => wirds.isNotEmpty;

  QuranWird? wird(int id) {
    for (final w in wirds) {
      if (w.id == id) return w;
    }
    return null;
  }

  /// أوراد اليوم التي لها صفحات (كلها بعد ensureToday).
  List<QuranWird> get todays => [for (final w in wirds) if (w.date == _today && w.pages.isNotEmpty) w];

  int get lastPage => _p.getInt('q_last_page') ?? 1;
  Future<void> setLastPage(int p) => _p.setInt('q_last_page', p);

  /// عرض المصحف: صفحة مصحف المدينة (افتراضياً)، أو خط مكبَّر تمرَّر فيه الصفحة.
  bool get fitPage => _p.getBool('q_fit_page') ?? true;
  Future<void> setFitPage(bool v) async {
    await _p.setBool('q_fit_page', v);
    changed();
  }

  /// حجم خط المصحف في وضع التكبير.
  double get zoomFont => _p.getDouble('q_zoom_font') ?? 30;
  /// نغمة التنبيه عند الخطأ في متابعة التلاوة.
  bool get mistakeSound => _p.getBool('q_mistake_sound') ?? true;
  Future<void> setMistakeSound(bool v) async {
    await _p.setBool('q_mistake_sound', v);
    changed();
  }

  /// تُعدّ الكلمة المقروءة بحرف مختلف خطأً (لا الكلمة الساقطة أو المبدلة فقط).
  bool get strictLetters => _p.getBool('q_strict') ?? true;
  Future<void> setStrictLetters(bool v) async {
    await _p.setBool('q_strict', v);
    changed();
  }

  /// محرّك التسميع: نموذج التلاوة على الهاتف (أدق، بلا إنترنت) أو خدمة Google.
  bool get useQuranModel => _p.getBool('q_asr_model') ?? true;
  Future<void> setUseQuranModel(bool v) async {
    await _p.setBool('q_asr_model', v);
    changed();
  }

  bool get followIntroSeen => _p.getBool('q_follow_intro') ?? false;
  Future<void> setFollowIntroSeen() => _p.setBool('q_follow_intro', true);

  Future<void> setZoomFont(double v) => _p.setDouble('q_zoom_font', v.clamp(16, 72).toDouble());

  String get _today => dateKey(clock());

  Future<void> load() async {
    notes = (await userDb().query('quran_notes', orderBy: 'created_at DESC')).map(QuranNote.fromRow).toList();
    await _loadWirds();
    await ensureToday(notify: false);
  }

  Future<void> _loadWirds() async {
    final raw = _p.getString('q_wirds');
    if (raw != null) {
      try {
        wirds = [for (final j in jsonDecode(raw) as List) QuranWird.fromJson(Map<String, dynamic>.from(j as Map))];
        return;
      } catch (_) {
        wirds = [];
      }
    }
    // الورد الواحد في النسخ السابقة يصير الورد الأول، ومعه ورد اليوم إن كان.
    if (_p.getBool('q_enabled') ?? false) {
      var w = QuranWird(
        id: 1,
        name: 'ورد القرآن',
        perDay: _p.getInt('q_wird_pages') ?? 20,
        next: _p.getInt('q_wird_next') ?? 1,
        khatmas: _p.getInt('q_khatmas') ?? 0,
        reminder: _p.getString('q_reminder'),
      );
      final rows = await userDb().query('quran_logs', where: 'date = ?', whereArgs: [_today]);
      if (rows.isNotEmpty) {
        final l = QuranLog.fromRow(rows.first);
        if (!l.isEmpty) w = w.copyWith(date: l.date, from: l.pages.first, to: l.pages.last, reached: l.reached, done: l.done);
      }
      wirds = [w];
      await _save();
    }
  }

  Future<void> _save() => _p.setString('q_wirds', jsonEncode([for (final w in wirds) w.toJson()]));

  Future<void> _put(QuranWird w) async {
    wirds = [for (final x in wirds) x.id == w.id ? w : x];
    await _save();
  }

  /// يوم جديد: لكل ورد ورد يومه.
  Future<void> ensureToday({bool notify = true}) async {
    final day = _today;
    var touched = false;
    final l = [...wirds];
    for (var i = 0; i < l.length; i++) {
      if (l[i].date != day) {
        l[i] = l[i].startDay(day);
        touched = true;
      }
    }
    wirds = l;
    if (touched) {
      await _save();
      if (notify) changed();
    }
  }

  /// يضيف ورداً أو يعدّله. إن تغيّر موضعه أو عدد صفحاته ولم يتمّ ورد اليوم، يُعاد حسابه.
  Future<QuranWird> saveWird({
    int? id,
    required String name,
    required int perDay,
    int? start,
    String? Function()? reminder,
  }) async {
    final old = id == null ? null : wird(id);
    perDay = perDay.clamp(1, quranPages);
    QuranWird w;
    if (old == null) {
      final newId = wirds.fold(0, (m, x) => max(m, x.id)) + 1;
      w = QuranWird(
        id: newId,
        name: name,
        perDay: perDay,
        next: (start ?? 1).clamp(1, quranPages),
        reminder: reminder?.call(),
      ).startDay(_today);
      wirds = [...wirds, w];
      await _save();
    } else {
      w = old.copyWith(name: name, perDay: perDay, reminder: reminder);
      final todayOpen = old.date == _today && !old.done;
      if (start != null) {
        w = w.copyWith(next: start.clamp(1, quranPages), reached: 0);
      } else if (todayOpen) {
        w = w.copyWith(next: old.from);
      }
      if (todayOpen || old.date != _today) w = w.startDay(_today);
      await _put(w);
    }
    changed();
    await _tryReschedule();
    return w;
  }

  /// صار true إن تعذّرت جدولة التذكيرات في آخر حفظ.
  bool scheduleFailed = false;

  /// خطأ في جدولة الإشعارات لا يُفشل حفظ الورد نفسه.
  Future<void> _tryReschedule() async {
    try {
      await reschedule();
      scheduleFailed = false;
    } catch (e) {
      debugPrint('reschedule failed: $e');
      scheduleFailed = true;
    }
  }

  Future<void> deleteWird(int id) async {
    wirds = [for (final w in wirds) if (w.id != id) w];
    await _save();
    changed();
    await _tryReschedule();
  }

  /// يرتّب الأوراد كما تظهر في الصفحة الرئيسية ([newIndex] بعد رفع الورد من مكانه).
  Future<void> reorder(int oldIndex, int newIndex) async {
    final l = [...wirds];
    final w = l.removeAt(oldIndex);
    l.insert(newIndex.clamp(0, l.length), w);
    wirds = l;
    await _save();
    changed();
  }

  /// يسجّل أبعد صفحة فتحها من ورد اليوم.
  Future<void> notePage(int wirdId, int page) async {
    final w = wird(wirdId);
    if (w == null || w.date != _today || w.done || page < w.from || page > w.to || page <= w.reached) return;
    await _put(w.copyWith(reached: page));
    changed();
  }

  /// يعلّم ورد اليوم مقروءاً (أو يلغي ذلك)، فيتقدم موضع الورد أو يرجع.
  Future<void> markDone(int wirdId, bool done) async {
    final w = wird(wirdId);
    if (w == null || w.pages.isEmpty || w.done == done) return;
    QuranWird n;
    if (done) {
      var next = w.to + 1;
      var k = w.khatmas;
      if (next > quranPages) {
        next = 1;
        k++;
      }
      n = w.copyWith(done: true, next: next, khatmas: k);
    } else {
      final k = w.to == quranPages && w.next == 1 ? max(0, w.khatmas - 1) : w.khatmas;
      n = w.copyWith(done: false, next: w.from, khatmas: k);
    }
    await _put(n);
    // سجل الإنجازات تابع للورد: إن تعذّر تسجيل الختمة فيه بقي الورد محفوظاً.
    try {
      if (n.khatmas > w.khatmas) {
        await AchievementLog.khatma(userDb(),
            kind: 'quran', ref: '${w.id}', title: 'ختمة القرآن الكريم', subtitle: w.name, amount: quranPages,
            at: clock().toIso8601String());
        await onAchievement?.call();
      } else if (n.khatmas < w.khatmas) {
        await AchievementLog.undoToday(userDb(), 'quran', '${w.id}', _today);
        await onAchievement?.call();
      }
    } catch (e) {
      debugPrint('achievement failed: $e');
    }
    changed();
  }

  /// يُستدعى بعد تسجيل ختمة أو إلغائها، ليحدّث من يعرض السجل.
  Future<void> Function()? onAchievement;

  /// تذكيرات الأوراد: (رقم الورد، الوقت، الاسم).
  List<(int, TimeOfDay, String)> get reminders => [
        for (final w in wirds)
          if (w.reminderTime != null) (w.id, w.reminderTime!, w.name),
      ];

  int get khatmas => wirds.fold(0, (m, w) => m + w.khatmas);

  // ---------- الملاحظات ----------

  Future<void> saveNote(QuranNote n) async {
    final values = {'sura': n.sura, 'aya': n.aya, 'kind': n.kind, 'note': n.note, 'created_at': n.createdAt};
    if (n.id == null) {
      await userDb().insert('quran_notes', values);
    } else {
      await userDb().update('quran_notes', values, where: 'id = ?', whereArgs: [n.id]);
    }
    await _reloadNotes();
  }

  Future<void> deleteNote(QuranNote n) async {
    await userDb().delete('quran_notes', where: 'id = ?', whereArgs: [n.id]);
    await _reloadNotes();
  }

  Future<void> _reloadNotes() async {
    notes = (await userDb().query('quran_notes', orderBy: 'created_at DESC')).map(QuranNote.fromRow).toList();
    changed();
  }

  /// ملاحظات آية بعينها.
  List<QuranNote> notesOf(int sura, int aya) => [for (final n in notes) if (n.sura == sura && n.aya == aya) n];
}
