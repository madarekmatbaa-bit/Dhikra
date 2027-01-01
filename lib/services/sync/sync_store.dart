import 'dart:async';
import 'dart:convert';

import 'package:google_sign_in/google_sign_in.dart';
import 'package:http/http.dart' as http;

/// ما في الحساب: نص الملف ووقت كتابته.
class RemoteData {
  final Map<String, dynamic> body;
  const RemoteData(this.body);

  DateTime get writtenAt => DateTime.tryParse('${body['written_at']}') ?? DateTime(2000);
  Map<String, dynamic> get snapshot => Map<String, dynamic>.from(body['snapshot'] as Map);
}

/// مكان حفظ بيانات الحساب. الواجهة مستقلة عن المزود حتى يمكن تغييره.
abstract class SyncStore {
  bool get configured;

  /// يدخل بصمت إن سبق الدخول، ويعيد البريد أو null.
  Future<String?> restore();

  /// يفتح نافذة اختيار الحساب ويطلب الإذن، ويعيد البريد.
  Future<String> signIn();
  Future<void> signOut();

  Future<RemoteData?> read();
  Future<void> write(Map<String, dynamic> body);

  /// يحذف بيانات الحساب كلها من السحابة.
  Future<void> deleteAll();
}

class SyncAuthException implements Exception {
  final String message;
  const SyncAuthException(this.message);
  @override
  String toString() => message;
}

/// رقم عميل الويب من Google Cloud، يُمرَّر عند البناء:
/// --dart-define=GOOGLE_WEB_CLIENT_ID=....apps.googleusercontent.com
const googleWebClientId = String.fromEnvironment('GOOGLE_WEB_CLIENT_ID');

/// حساب Google مع مجلد التطبيق المخفي في Drive صاحبه (appDataFolder):
/// لا يراه غير ذِكرى، ولا يمر بخادم لنا.
class DriveAppDataStore implements SyncStore {
  static const _scope = 'https://www.googleapis.com/auth/drive.appdata';
  static const _fileName = 'dhikra-sync.json';
  static const _api = 'https://www.googleapis.com/drive/v3';
  static const _upload = 'https://www.googleapis.com/upload/drive/v3';

  final http.Client _http;
  DriveAppDataStore([http.Client? client]) : _http = client ?? http.Client();

  Future<void>? _init;
  GoogleSignInAccount? _user;
  String? _token;
  String? _fileId;

  @override
  bool get configured => googleWebClientId.isNotEmpty;

  Future<void> _ensureInit() => _init ??= GoogleSignIn.instance.initialize(serverClientId: googleWebClientId);

  @override
  Future<String?> restore() async {
    if (!configured) return null;
    await _ensureInit();
    try {
      _user = await GoogleSignIn.instance.attemptLightweightAuthentication();
    } catch (_) {
      _user = null;
    }
    return _user?.email;
  }

  @override
  Future<String> signIn() async {
    if (!configured) throw const SyncAuthException('المزامنة غير مهيأة في هذه النسخة');
    await _ensureInit();
    try {
      _user = await GoogleSignIn.instance.authenticate(scopeHint: const [_scope]);
      final a = await _user!.authorizationClient.authorizeScopes(const [_scope]);
      _token = a.accessToken;
    } on GoogleSignInException catch (e) {
      if (e.code == GoogleSignInExceptionCode.canceled) throw const SyncAuthException('أُلغي الدخول');
      throw SyncAuthException('تعذر الدخول بحساب Google (${e.code.name})');
    }
    return _user!.email;
  }

  @override
  Future<void> signOut() async {
    _token = null;
    _fileId = null;
    _user = null;
    if (!configured) return;
    await _ensureInit();
    try {
      await GoogleSignIn.instance.disconnect();
    } catch (_) {
      await GoogleSignIn.instance.signOut();
    }
  }

  Future<String> _accessToken() async {
    final t = _token;
    if (t != null) return t;
    final u = _user ?? (await GoogleSignIn.instance.attemptLightweightAuthentication());
    _user = u;
    if (u == null) throw const SyncAuthException('ادخل بحسابك مرة أخرى');
    final a = await u.authorizationClient.authorizationForScopes(const [_scope]);
    if (a == null) throw const SyncAuthException('يحتاج ذِكرى إذنك مرة أخرى للوصول إلى Drive');
    return _token = a.accessToken;
  }

  /// طلب مع إعادة المحاولة مرة إن انتهت صلاحية الرمز.
  Future<http.Response> _send(Future<http.Response> Function(Map<String, String> h) req) async {
    var token = await _accessToken();
    var r = await req({'Authorization': 'Bearer $token'}).timeout(const Duration(seconds: 30));
    if (r.statusCode == 401) {
      await GoogleSignIn.instance.authorizationClient.clearAuthorizationToken(accessToken: token);
      _token = null;
      token = await _accessToken();
      r = await req({'Authorization': 'Bearer $token'}).timeout(const Duration(seconds: 30));
    }
    if (r.statusCode >= 400) throw Exception('Drive ${r.statusCode}');
    return r;
  }

  Future<String?> _findFile() async {
    if (_fileId != null) return _fileId;
    final q = Uri.encodeQueryComponent("name = '$_fileName'");
    final r = await _send((h) => _http.get(
        Uri.parse('$_api/files?spaces=appDataFolder&q=$q&fields=files(id,modifiedTime)&orderBy=modifiedTime desc'),
        headers: h));
    final files = (jsonDecode(r.body)['files'] as List?) ?? const [];
    return _fileId = files.isEmpty ? null : (files.first as Map)['id'] as String;
  }

  @override
  Future<RemoteData?> read() async {
    final id = await _findFile();
    if (id == null) return null;
    final r = await _send((h) => _http.get(Uri.parse('$_api/files/$id?alt=media'), headers: h));
    final body = jsonDecode(utf8.decode(r.bodyBytes));
    if (body is! Map || body['app'] != 'dhikra') return null;
    return RemoteData(Map<String, dynamic>.from(body));
  }

  @override
  Future<void> write(Map<String, dynamic> body) async {
    final data = utf8.encode(jsonEncode(body));
    final id = await _findFile();
    if (id != null) {
      await _send((h) => _http.patch(Uri.parse('$_upload/files/$id?uploadType=media'),
          headers: {...h, 'Content-Type': 'application/json'}, body: data));
      return;
    }
    const boundary = 'dhikra-sync-boundary';
    final meta = jsonEncode({
      'name': _fileName,
      'parents': ['appDataFolder'],
      'mimeType': 'application/json',
    });
    final multipart = <int>[
      ...utf8.encode('--$boundary\r\nContent-Type: application/json; charset=UTF-8\r\n\r\n$meta\r\n'),
      ...utf8.encode('--$boundary\r\nContent-Type: application/json\r\n\r\n'),
      ...data,
      ...utf8.encode('\r\n--$boundary--'),
    ];
    final r = await _send((h) => _http.post(Uri.parse('$_upload/files?uploadType=multipart&fields=id'),
        headers: {...h, 'Content-Type': 'multipart/related; boundary=$boundary'}, body: multipart));
    _fileId = jsonDecode(r.body)['id'] as String?;
  }

  @override
  Future<void> deleteAll() async {
    final q = Uri.encodeQueryComponent("name = '$_fileName'");
    final r = await _send((h) =>
        _http.get(Uri.parse('$_api/files?spaces=appDataFolder&q=$q&fields=files(id)'), headers: h));
    for (final f in (jsonDecode(r.body)['files'] as List?) ?? const []) {
      await _send((h) => _http.delete(Uri.parse('$_api/files/${(f as Map)['id']}'), headers: h));
    }
    _fileId = null;
  }
}
