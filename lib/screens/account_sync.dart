import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../services/sync/sync_service.dart';
import '../state/app_state.dart';
import '../widgets/brand.dart';

/// بطاقة «حسابي» في الإعدادات: الدخول بحساب Google ومزامنة البيانات بين الهواتف.
class AccountSyncCard extends StatelessWidget {
  const AccountSyncCard({super.key});

  @override
  Widget build(BuildContext context) {
    final sync = context.read<AppState>().sync;
    return ListenableBuilder(
      listenable: sync,
      builder: (context, _) {
        if (!sync.signedIn) {
          return Card(
            child: ListTile(
              leading: const Icon(Icons.account_circle_outlined),
              title: const Text('ادخل بحساب Google'),
              subtitle: const Text('يظهر وردك وسجلك وفوائدك على كل هاتف تدخل منه بالحساب نفسه. '
                  'تُحفظ في مساحة التطبيق الخاصة بك في Google Drive، ولا يطّلع عليها أحد غيرك.'),
              isThreeLine: true,
              trailing: sync.busy ? const _Spinner() : null,
              onTap: sync.busy ? null : () => signInFlow(context),
            ),
          );
        }
        final last = sync.lastSync;
        final status = sync.busy
            ? 'جارٍ المزامنة…'
            : sync.error ?? (last == null ? 'لم تتم المزامنة بعد' : 'آخر مزامنة ${_ago(last)}');
        return Card(
          child: Column(children: [
            ListTile(
              leading: const Icon(Icons.cloud_done_outlined),
              title: Text(sync.account!, textDirection: TextDirection.ltr, textAlign: TextAlign.right),
              subtitle: Text(status),
              trailing: sync.busy
                  ? const _Spinner()
                  : IconButton(
                      tooltip: 'زامن الآن',
                      icon: const Icon(Icons.sync),
                      onPressed: () => sync.syncNow(),
                    ),
            ),
            const Divider(),
            ListTile(
              leading: const Icon(Icons.logout),
              title: const Text('الخروج من الحساب'),
              subtitle: const Text('تبقى بياناتك على هذا الهاتف وفي حسابك'),
              onTap: sync.busy ? null : () => _signOut(context, sync),
            ),
            const Divider(),
            ListTile(
              leading: const Icon(Icons.delete_outline),
              title: const Text('حذف بيانات الحساب'),
              subtitle: const Text('تُحذف النسخة المحفوظة في Google Drive، وتبقى بيانات هذا الهاتف'),
              onTap: sync.busy ? null : () => _deleteData(context, sync),
            ),
          ]),
        );
      },
    );
  }

  static String _ago(DateTime t) {
    final d = DateTime.now().difference(t);
    if (d.inMinutes < 1) return 'الآن';
    if (d.inMinutes < 60) return 'قبل ${d.inMinutes} دقيقة';
    if (d.inHours < 24) return 'قبل ${d.inHours} ساعة';
    return 'قبل ${d.inDays} يوم';
  }

  Future<void> _signOut(BuildContext context, SyncService sync) async {
    final ok = await _confirm(context, 'الخروج من الحساب؟',
        'تتوقف المزامنة على هذا الهاتف. بياناتك تبقى هنا وفي حسابك، وتعود المزامنة إذا دخلت مرة أخرى.', 'اخرج');
    if (ok) await sync.signOut();
  }

  Future<void> _deleteData(BuildContext context, SyncService sync) async {
    final ok = await _confirm(
        context,
        'حذف بيانات الحساب؟',
        'تُحذف نسخة بياناتك من Google Drive ويخرج هذا الهاتف من الحساب. '
            'بيانات هذا الهاتف تبقى كما هي، والهواتف الأخرى تحتفظ بما عندها. لا يمكن التراجع.',
        'احذف');
    if (!ok) return;
    try {
      await sync.deleteAccountData();
      if (context.mounted) toast(context, 'حُذفت بيانات الحساب');
    } catch (_) {
      if (context.mounted) toast(context, 'تعذر الحذف. تأكد من الاتصال بالإنترنت وحاول مرة أخرى.');
    }
  }
}

/// الدخول، ثم سؤال المستخدم إن وُجدت بيانات هنا وفي الحساب معاً.
Future<void> signInFlow(BuildContext context) async {
  final sync = context.read<AppState>().sync;
  try {
    await sync.signIn();
    if (context.mounted && sync.error == null) toast(context, 'تمت المزامنة');
  } on SyncNeedsChoice {
    if (!context.mounted) return;
    final useAccount = await showDialog<bool>(
      context: context,
      barrierDismissible: false,
      builder: (c) => AlertDialog(
        title: const Text('في حسابك بيانات من هاتف آخر'),
        content: const Text('وفي هذا الهاتف بيانات أيضاً. أيهما تعتمد؟ '
            'ما تختاره يصير على هذا الهاتف وفي حسابك، ويُستبدل الآخر. '
            'إن لم تكن متأكداً، احفظ نسخة احتياطية من هذا الهاتف أولاً من الإعدادات.'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(c), child: const Text('إلغاء')),
          TextButton(onPressed: () => Navigator.pop(c, false), child: const Text('بيانات هذا الهاتف')),
          FilledButton(onPressed: () => Navigator.pop(c, true), child: const Text('بيانات الحساب')),
        ],
      ),
    );
    if (useAccount == null) {
      await sync.signOut();
      return;
    }
    await sync.resolveFirstLink(useAccount: useAccount);
    if (context.mounted && sync.error == null) toast(context, 'تمت المزامنة');
  } catch (e) {
    if (context.mounted) toast(context, '$e');
  }
}

Future<bool> _confirm(BuildContext context, String title, String body, String action) async =>
    await showDialog<bool>(
      context: context,
      builder: (c) => AlertDialog(
        title: Text(title),
        content: Text(body),
        actions: [
          TextButton(onPressed: () => Navigator.pop(c, false), child: const Text('إلغاء')),
          FilledButton(onPressed: () => Navigator.pop(c, true), child: Text(action)),
        ],
      ),
    ) ??
    false;

class _Spinner extends StatelessWidget {
  const _Spinner();
  @override
  Widget build(BuildContext context) =>
      const SizedBox(width: 22, height: 22, child: CircularProgressIndicator(strokeWidth: 2));
}
