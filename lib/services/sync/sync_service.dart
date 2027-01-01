import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:path_provider/path_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'sync_merge.dart';
import 'sync_store.dart';

/// أول دخول من هاتف فيه بيانات، والحساب فيه بيانات أخرى: يختار المستخدم.
class SyncNeedsChoice implements Exception {
  const SyncNeedsChoice();
}

/// مزامنة بيانات المستخدم مع حسابه، بدمج ثلاثي بين آخر نسخة متفق عليها
/// وما في الهاتف وما في الحساب، فيعمل الهاتفان معاً دون أن يمحو أحدهما الآخر.
class SyncService extends ChangeNotifier {
  final SyncStore store;
  final SharedPreferences Function() prefs;
  final Future<SyncSnapshot> Function() snapshot;
  final Future<void> Function(SyncSnapshot) apply;
  final DateTime Function() clock;

  /// مكان النسخة المتفق عليها؛ يُغيَّر في الاختبارات.
  final Future<File> Function() baseFile;

  SyncService({
    required this.store,
    required this.prefs,
    required this.snapshot,
    required this.apply,
    this.clock = DateTime.now,
    Future<File> Function()? baseFile,
  }) : baseFile = baseFile ?? _defaultBaseFile;

  static Future<File> _defaultBaseFile() async =>
      File('${(await getApplicationSupportDirectory()).path}/sync_base.json');

  bool busy = false;
  String? error;
  bool _applying = false;
  Timer? _debounce;
  Future<void>? _running;

  bool get configured => store.configured;
  String? get account => prefs().getString('sync_account');
  bool get signedIn => account != null;
  DateTime? get lastSync => DateTime.tryParse(prefs().getString('sync_last') ?? '');

  /// عند فتح التطبيق: يعيد الدخول بصمت ويزامن.
  Future<void> start() async {
    if (!signedIn || !configured) return;
    try {
      await store.restore();
    } catch (_) {}
    unawaited(syncNow());
  }

  /// يُستدعى بعد كل تغيير في البيانات؛ يزامن بعد سكون قصير.
  void changed() {
    if (_applying || !signedIn) return;
    prefs().setString('sync_dirty_at', clock().toIso8601String());
    _debounce?.cancel();
    _debounce = Timer(const Duration(seconds: 15), () => syncNow());
  }

  /// يدخل بحساب Google. يرمي [SyncNeedsChoice] إن كان في الهاتف والحساب بيانات مختلفة.
  Future<void> signIn() async {
    final email = await store.signIn();
    await prefs().setString('sync_account', email);
    await _clearBase();
    notifyListeners();
    await _guard(() => _sync(firstLink: true), rethrowChoice: true);
  }

  /// قرار المستخدم عند أول دخول: بيانات الحساب، أو بيانات هذا الهاتف.
  Future<void> resolveFirstLink({required bool useAccount}) => _guard(() async {
        if (useAccount) {
          final remote = await store.read();
          if (remote != null) {
            await _apply(remote.snapshot);
            await _saveBase(remote.snapshot);
          }
        } else {
          final local = await snapshot();
          await _write(local);
          await _saveBase(local);
        }
        await _done();
      });

  Future<void> signOut() async {
    _debounce?.cancel();
    await store.signOut();
    await prefs().remove('sync_account');
    await prefs().remove('sync_last');
    await _clearBase();
    error = null;
    notifyListeners();
  }

  /// يحذف بيانات الحساب من Drive ويخرج. بيانات الهاتف تبقى.
  Future<void> deleteAccountData() async {
    await store.deleteAll();
    await signOut();
  }

  Future<void> syncNow() {
    if (!signedIn) return Future.value();
    return _running ??= _guard(() => _sync(firstLink: false)).whenComplete(() => _running = null);
  }

  Future<void> _guard(Future<void> Function() f, {bool rethrowChoice = false}) async {
    busy = true;
    error = null;
    notifyListeners();
    try {
      await f();
    } on SyncNeedsChoice {
      if (rethrowChoice) rethrow;
    } on SyncAuthException catch (e) {
      error = e.message;
    } on SocketException {
      error = 'لا يوجد اتصال بالإنترنت، ستتم المزامنة لاحقاً';
    } on TimeoutException {
      error = 'لا يوجد اتصال بالإنترنت، ستتم المزامنة لاحقاً';
    } catch (e) {
      error = 'تعذرت المزامنة';
      debugPrint('sync: $e');
    } finally {
      busy = false;
      notifyListeners();
    }
  }

  Future<void> _sync({required bool firstLink}) async {
    final remote = await store.read();
    final local = await snapshot();
    final base = await _readBase();

    if (base == null) {
      if (remote == null) {
        await _write(local);
        await _saveBase(local);
      } else if (isEmptySnapshot(local) || sameSnapshot(local, remote.snapshot)) {
        await _apply(remote.snapshot);
        await _saveBase(remote.snapshot);
      } else {
        throw const SyncNeedsChoice();
      }
      return _done();
    }

    if (remote == null) {
      // حُذفت بيانات الحساب أو لم تُرفع بعد: نرفع ما هنا.
      await _write(local);
      await _saveBase(local);
      return _done();
    }

    final dirtyAt = DateTime.tryParse(prefs().getString('sync_dirty_at') ?? '') ?? DateTime(2000);
    final known = ((local['tables'] as Map?) ?? const {}).keys.toSet();
    final merged = mergeSnapshots(onlyTables(base, known), local, onlyTables(remote.snapshot, known),
        localWins: dirtyAt.isAfter(remote.writtenAt));
    final toWrite = keepUnknownTables(merged, local: local, remote: remote.snapshot);
    if (!sameSnapshot(toWrite, remote.snapshot)) await _write(toWrite);
    if (!sameSnapshot(merged, local)) {
      // إن تغيّر شيء هنا أثناء الاتصال، نؤجل التطبيق للمرة القادمة حتى لا يضيع.
      final now = await snapshot();
      if (!sameSnapshot(now, local)) {
        changed();
        return;
      }
      await _apply(merged);
    }
    await _saveBase(toWrite);
    await _done();
  }

  Future<void> _done() async {
    await prefs().setString('sync_last', clock().toIso8601String());
  }

  Future<void> _apply(SyncSnapshot s) async {
    _applying = true;
    try {
      await apply(s);
    } finally {
      _applying = false;
    }
  }

  Future<void> _write(SyncSnapshot s) => store.write({
        'app': 'dhikra',
        'sync': 1,
        'written_at': clock().toIso8601String(),
        'snapshot': s,
      });

  Future<SyncSnapshot?> _readBase() async {
    final f = await baseFile();
    if (!f.existsSync()) return null;
    try {
      return Map<String, dynamic>.from(jsonDecode(await f.readAsString()) as Map);
    } catch (_) {
      return null;
    }
  }

  Future<void> _saveBase(SyncSnapshot s) async {
    final f = await baseFile();
    await f.parent.create(recursive: true);
    await f.writeAsString(jsonEncode(s));
  }

  Future<void> _clearBase() async {
    final f = await baseFile();
    if (f.existsSync()) await f.delete();
  }
}

/// هاتف جديد لم يُستعمل بعد: لا ورد ولا فوائد ولا كتب ولا ملاحظات.
bool isEmptySnapshot(SyncSnapshot s) {
  final t = (s['tables'] as Map?) ?? const {};
  for (final name in const ['wird_plans', 'benefits', 'books', 'quran_notes', 'quran_logs']) {
    if (((t[name] as List?) ?? const []).isNotEmpty) return false;
  }
  return !((s['prefs'] as Map?) ?? const {}).containsKey('q_wirds');
}

SyncSnapshot onlyTables(SyncSnapshot s, Set known) {
  final t = (s['tables'] as Map?) ?? const {};
  return {
    ...s,
    'tables': {for (final e in t.entries) if (known.contains(e.key)) '${e.key}': e.value},
  };
}

/// جداول أضافتها نسخة أحدث من التطبيق في الهاتف الآخر: تبقى كما في الحساب،
/// حتى لا تمحوها هذه النسخة التي لا تعرفها.
SyncSnapshot keepUnknownTables(SyncSnapshot merged, {required SyncSnapshot local, required SyncSnapshot remote}) {
  final known = ((local['tables'] as Map?) ?? const {}).keys.toSet();
  final rt = (remote['tables'] as Map?) ?? const {};
  final out = Map<String, dynamic>.from((merged['tables'] as Map?) ?? const {});
  for (final e in rt.entries) {
    if (!known.contains(e.key)) out['${e.key}'] = e.value;
  }
  return {...merged, 'tables': out};
}
