import 'dart:async';
import 'dart:convert';

import 'package:connectivity_plus/connectivity_plus.dart';
import 'package:flutter/foundation.dart';

import 'package:brr/features/auth/models/auth_session.dart';
import 'package:brr/features/auth/models/saved_account.dart';
import 'package:brr/features/auth/models/user_profile.dart';
import 'package:brr/core/config/api_config.dart';
import 'package:brr/core/config/api_endpoints.dart';
import 'package:brr/core/services/api_client.dart';
import 'package:brr/features/auth/data/auth_service.dart';
import 'package:brr/features/auth/data/avatar_store.dart';
import 'package:brr/features/auth/data/session_store.dart';
import 'package:brr/features/map/data/parcel_local_store.dart';
import 'package:brr/features/map/data/parcel_service.dart';
import 'package:brr/features/map/viewmodels/drafts_viewmodel.dart';
import 'package:brr/features/map/viewmodels/failed_edits_viewmodel.dart';
import 'package:brr/features/notifications/viewmodels/notifications_viewmodel.dart';

enum AuthStatus { restoring, unauthenticated, authenticating, authenticated }

/// ViewModel — owns auth state and exposes it to the views.
/// Views never talk to [AuthService] directly.
class AuthViewModel extends ChangeNotifier {
  AuthViewModel({
    AuthService? authService,
    SessionStore? sessionStore,
    Connectivity? connectivity,
  }) : _auth = authService ?? AuthService(),
       _store = sessionStore ?? SessionStore(),
       _connectivity = connectivity ?? Connectivity() {
    _restoreSession();
    try {
      _connectivitySub = _connectivity.onConnectivityChanged.listen(
        _onConnectivityChanged,
        onError: (_) {},
      );
    } catch (_) {
      // Platform without connectivity support — refresh() can still
      // be called manually.
    }
  }

  final AuthService _auth;
  final SessionStore _store;
  final Connectivity _connectivity;
  StreamSubscription<List<ConnectivityResult>>? _connectivitySub;

  AuthStatus _status = AuthStatus.restoring;
  AuthSession? _session;
  String? _error;
  bool _offline = false;

  AuthStatus get status => _status;
  bool get isAuthenticated => _status == AuthStatus.authenticated;
  bool get isBusy => _status == AuthStatus.authenticating;
  String? get error => _error;

  /// ล้าง error เมื่อผู้ใช้เริ่มแก้ข้อมูลในช่อง — ให้กรอบแดง/
  /// แจ้งเตือนหายไปโดยไม่ต้องรอ submit รอบถัดไป
  void clearError() {
    if (_error == null) return;
    _error = null;
    notifyListeners();
  }

  /// Which login field the error belongs to ('username'/'password').
  /// TODO: populated from backend/Keycloak field-error details later;
  /// null for now.
  String? get errorField => null;
  UserProfile? get user => _session?.user;

  /// Saves profile edits — PATCHes /me fields (phone/email) to
  /// the backend, keeps a durable local copy of the photo and uploads
  /// it to POST /me/photo. Returns an error string or null.
  Future<String?> updateProfile({
    String? email,
    String? phone,
    String? photoPath,
  }) async {
    final s = _session;
    if (s == null) return 'ยังไม่ได้เข้าสู่ระบบ';
    try {
      final res = await api.patchJson(ApiConfig.accountMePath, {
        'phone': phone ?? '',
        'email': email ?? '',
      });
      if (res.statusCode != 200) {
        try {
          final body = jsonDecode(res.body);
          if (body is Map && body['error'] is String) {
            return body['error'] as String;
          }
        } catch (_) {}
        return 'บันทึกโปรไฟล์ไม่สำเร็จ (${res.statusCode})';
      }
    } catch (_) {
      return 'เชื่อมต่อเซิร์ฟเวอร์ไม่ได้';
    }
    // PATCH อาจ trigger token refresh ระหว่างรอ → อ่าน session ใหม่
    // ไม่ใช้ s (token เก่าถูก rotate แล้ว ทับกลับ = หลุด login)
    final cur = _session;
    if (cur == null) return null;
    // Persist the picked photo first so the stored path points at a
    // durable copy, not the picker cache.
    final saved = photoPath != null
        ? await _avatars.persist(photoPath, cur.user.username)
        : null;
    _session = AuthSession(
      accessToken: cur.accessToken,
      user: cur.user.copyWith(
        email: email,
        phone: phone,
        photoPath: saved ?? photoPath,
      ),
      refreshToken: cur.refreshToken,
      idToken: cur.idToken,
      accessTokenExpiry: cur.accessTokenExpiry,
    );
    if (saved != null) await _store.savePhotoPath(cur.user.username, saved);
    notifyListeners();
    // ส่งรูปขึ้น backend (POST /me/photo ช่อง photo) — เครื่องอื่นดึงไปแสดงได้
    final upload = saved ?? photoPath;
    if (upload != null && !kIsWeb) {
      const fail = 'บันทึกโปรไฟล์แล้ว แต่ส่งรูปขึ้นเซิร์ฟเวอร์ไม่สำเร็จ';
      try {
        final r = await api.uploadPhoto(ApiEndpoints.mePhoto, upload);
        if (r.statusCode < 200 || r.statusCode >= 300) {
          try {
            final body = jsonDecode(r.body);
            if (body is Map && body['error'] is String) {
              return '$fail: ${body['error']}';
            }
          } catch (_) {}
          return '$fail (${r.statusCode})';
        }
      } catch (_) {
        return '$fail — ลองบันทึกอีกครั้งเมื่อออนไลน์';
      }
    }
    return null;
  }

  /// ดึง phone/email จาก `GET /me` ทับค่าจาก token claims — backend
  /// เป็น owner ของ field เหล่านี้ (id_token ไม่มี phone claim
  /// เลย refresh แล้วค่าจะหายถ้าไม่ดึงกลับ)
  Future<void> _hydrateAccount() async {
    final s = _session;
    if (s == null) return;
    try {
      final res = await api.get(ApiConfig.accountMePath);
      // เทียบ user.id ไม่ใช่ object identity — request อาจ trigger
      // token refresh กลางทาง (session เป็น object ใหม่แต่ยังคนเดิม);
      // ทิ้งเฉพาะตอนคนละ user (logout→login คนอื่นระหว่างรอ)
      final cur = _session;
      if (res.statusCode != 200 || cur == null || cur.user.id != s.user.id) {
        return;
      }
      final body = jsonDecode(res.body);
      if (body is! Map) return;
      // เขียนทับบน session ปัจจุบัน (cur) ไม่ใช่ s — token ที่
      // rotate ระหว่างรอต้องไม่ถูกเขียนกลับ
      _session = AuthSession(
        accessToken: cur.accessToken,
        user: UserProfile(
          id: cur.user.id,
          username: cur.user.username,
          name: cur.user.name,
          email: body['email']?.toString(),
          phone: body['phone']?.toString(),
          photoPath: cur.user.photoPath,
          role: cur.user.role,
          zone: cur.user.zone,
        ),
        refreshToken: cur.refreshToken,
        idToken: cur.idToken,
        accessTokenExpiry: cur.accessTokenExpiry,
      );
      notifyListeners();
      // เครื่องนี้ยังไม่มีรูปโปรไฟล์ แต่ server มี — โหลดมาเก็บในเครื่อง
      final url = body['photoUrl'];
      if (!kIsWeb &&
          cur.user.photoPath == null &&
          url is String &&
          url.isNotEmpty) {
        await _downloadAvatar(cur.user.id, cur.user.username, url);
      }
    } catch (_) {}
  }

  /// โหลดรูปโปรไฟล์จาก server (/uploads ต้องแนบ Bearer) ลงเครื่อง
  /// แล้วผูกเข้ากับ session — พลาดเงียบ (ยังใช้ placeholder เดิม)
  Future<void> _downloadAvatar(
    String userId,
    String username,
    String url,
  ) async {
    final bytes = await api.getImageBytes(url);
    if (bytes == null) return;
    final dot = url.lastIndexOf('.');
    final ext = dot < 0 ? 'jpg' : url.substring(dot + 1).toLowerCase();
    final path = await _avatars.saveBytes(
      bytes,
      username,
      const {'jpg', 'jpeg', 'png', 'webp'}.contains(ext) ? ext : 'jpg',
    );
    final cur = _session;
    if (path == null || cur == null || cur.user.id != userId) return;
    await _store.savePhotoPath(username, path);
    _session = AuthSession(
      accessToken: cur.accessToken,
      user: cur.user.copyWith(photoPath: path),
      refreshToken: cur.refreshToken,
      idToken: cur.idToken,
      accessTokenExpiry: cur.accessTokenExpiry,
    );
    notifyListeners();
  }

  final AvatarStore _avatars = AvatarStore();

  /// Re-attaches the locally-saved profile photo after sign-in/refresh.
  Future<AuthSession> _attachPhoto(AuthSession s) async {
    final p = await _store.readPhotoPath(s.user.username);
    if (p == null) return s;
    return AuthSession(
      accessToken: s.accessToken,
      user: s.user.copyWith(photoPath: p),
      refreshToken: s.refreshToken,
      idToken: s.idToken,
      accessTokenExpiry: s.accessTokenExpiry,
    );
  }

  /// Changes the password via the backend, which verifies the old
  /// password with Keycloak and resets it through the Admin API.
  /// Returns an error string or null on success.
  Future<String?> changePassword({
    required String oldPassword,
    required String newPassword,
  }) async {
    try {
      final res = await api.putJson(ApiConfig.accountPasswordPath, {
        'currentPassword': oldPassword,
        'newPassword': newPassword,
      });
      if (res.statusCode == 204) return null;
      try {
        final body = jsonDecode(res.body);
        if (body is Map && body['error'] is String) {
          return body['error'] as String;
        }
      } catch (_) {}
      return 'เปลี่ยนรหัสผ่านไม่สำเร็จ (${res.statusCode})';
    } catch (_) {
      return 'เชื่อมต่อเซิร์ฟเวอร์ไม่ได้';
    }
  }

  /// Backend API client — injects the current access token as Bearer
  /// and refreshes once on 401. Use for all future backend calls.
  late final ApiClient api = ApiClient(getAccessToken: getAccessToken);

  /// Returns a usable access token, refreshing first when needed.
  /// Returns null when signed out or offline without a token.
  Future<String?> getAccessToken() async {
    final session = _session;
    if (session == null) return null;
    final expiry = session.accessTokenExpiry;
    final fresh = expiry == null || expiry.isBefore(DateTime.now());
    if (fresh && session.refreshToken != null) {
      await _refreshDedup();
    }
    final token = _session?.accessToken;
    return (token == null || token.isEmpty) ? null : token;
  }

  /// True when the session is kept alive from local storage only —
  /// the last token refresh failed (offline/server unreachable).
  bool get isOffline => _offline;

  /// Accounts remembered for quick sign-in on the login screen.
  final List<SavedAccount> savedAccounts = [];

  /// Called once at app start — silently restores a saved session.
  Future<void> _restoreSession() async {
    ({String refreshToken, String? idToken, String? accessToken})? saved;
    try {
      saved = await _store.read();
      savedAccounts
        ..clear()
        ..addAll(await _store.readAccounts());
    } catch (_) {
      // Storage unavailable — treat as no saved session.
    }
    if (saved == null) {
      _status = AuthStatus.unauthenticated;
      notifyListeners();
      return;
    }
    try {
      _session = await _attachPhoto(
        await _auth.refresh(saved.refreshToken, fallbackIdToken: saved.idToken),
      );
      await ParcelLocalStore.setUserScope(_session!.user.id);
      _status = AuthStatus.authenticated;
      _offline = false;
      unawaited(_hydrateAccount());
      await _store.save(_session!);
      unawaited(NotificationsViewModel.refreshBadge(api));
      unawaited(FailedEditsViewModel.seedCountFor(api));
      unawaited(DraftsViewModel.seedQueuedCount());
      unawaited(_refreshPlotsInBackground());
    } on AuthException {
      // Server rejected the refresh token — really signed out.
      await _clear();
    } catch (_) {
      // Offline / server unreachable — keep the session with the
      // cached profile and retry refresh when the network returns.
      final idToken = saved.idToken;
      if (idToken != null) {
        _session = await _attachPhoto(
          AuthSession(
            accessToken: '',
            refreshToken: saved.refreshToken,
            idToken: idToken,
            user: AuthService.profileFromTokens(
              saved.accessToken ?? '',
              idToken,
            ),
          ),
        );
        await ParcelLocalStore.setUserScope(_session!.user.id);
        _status = AuthStatus.authenticated;
        _offline = true;
      } else {
        await _clear();
      }
    }
    notifyListeners();
  }

  Future<void> signIn(String username, String password) async {
    if (isBusy) return;
    _error = null;
    _status = AuthStatus.authenticating;
    notifyListeners();
    try {
      _session = await _attachPhoto(
        await _auth.loginWithPassword(username, password),
      );
      await ParcelLocalStore.setUserScope(_session!.user.id);
      _status = AuthStatus.authenticated;
      unawaited(_hydrateAccount());
      await _store.save(_session!);
      await _remember(_session!);
      unawaited(NotificationsViewModel.refreshBadge(api));
      unawaited(FailedEditsViewModel.seedCountFor(api));
      unawaited(DraftsViewModel.seedQueuedCount());
      // prewarm options ลงแคชเครื่อง — picker ในฟอร์มทั้งหมด
      // มีตัวเลือกพร้อมแม้ลงพื้นที่แล้วเน็ตหลุด
      unawaited(ParcelService(api).fetchOptions());
      unawaited(_refreshPlotsInBackground());
    } on AuthException catch (e) {
      _status = AuthStatus.unauthenticated;
      _error = e.message;
    } catch (e) {
      _status = AuthStatus.unauthenticated;
      _error =
          'เข้าสู่ระบบไม่สำเร็จ: '
          '${'$e'.replaceFirst('Exception: ', '')}';
    }
    notifyListeners();
  }

  /// Signs in with an account picked from the saved list — uses its
  /// stored refresh token, no password needed.
  Future<void> signInWithSaved(SavedAccount account) async {
    if (isBusy) return;
    _error = null;
    _status = AuthStatus.authenticating;
    notifyListeners();
    try {
      _session = await _attachPhoto(
        await _auth.refresh(
          account.refreshToken,
          fallbackIdToken: account.idToken,
        ),
      );
      await ParcelLocalStore.setUserScope(_session!.user.id);
      _status = AuthStatus.authenticated;
      unawaited(_hydrateAccount());
      await _store.save(_session!);
      await _remember(_session!);
      unawaited(NotificationsViewModel.refreshBadge(api));
      unawaited(FailedEditsViewModel.seedCountFor(api));
      unawaited(DraftsViewModel.seedQueuedCount());
      unawaited(ParcelService(api).fetchOptions());
      unawaited(_refreshPlotsInBackground());
    } on AuthException {
      savedAccounts.removeWhere((a) => a.username == account.username);
      _store.saveAccounts(savedAccounts);
      _status = AuthStatus.unauthenticated;
      _error = 'เซสชันของ ${account.username} หมดอายุ กรุณาเข้าสู่ระบบใหม่';
    } catch (e) {
      _status = AuthStatus.unauthenticated;
      _error =
          'เข้าสู่ระบบไม่สำเร็จ: '
          '${'$e'.replaceFirst('Exception: ', '')}';
    }
    notifyListeners();
  }

  /// Remembers the signed-in account for the picker on next launch.
  Future<void> _remember(AuthSession session) async {
    final acc = SavedAccount(
      username: session.user.username,
      displayName: session.user.displayName,
      refreshToken: session.refreshToken ?? '',
      idToken: session.idToken,
      accessToken: session.accessToken,
    );
    savedAccounts.removeWhere((a) => a.username == acc.username);
    savedAccounts.add(acc);
    await _store.saveAccounts(savedAccounts);
  }

  Future<void> signOut() async {
    // Clears the local session only — do NOT end the Keycloak session
    // server-side, or saved accounts' refresh tokens would die too
    // and the account picker on the login screen would be useless.
    await _clear();
    // ตัด keep-alive socket ของ session เก่า — client สร้างใหม่
    // lazy รอบถัดไป service ที่ถือ api เดิมยังใช้ได้
    api.close();
    // badge "ดูแล้ว" เป็นสถานะตามผู้ใช้ — ล้างไม่ให้คนถัดไปบนเครื่อง
    // เดียวกันเห็น badge ตามการดูของคนก่อน (ร่าง/คิวส่งไม่แตะ)
    unawaited(ParcelService.clearActivitySeen());
    notifyListeners();
  }

  /// สถานะเน็ตล่าสุดที่ listener เห็น — ใช้ตรวจจังหวะ
  /// offline→online (ไม่ใช่แค่สลับ wifi↔cellular)
  bool _netWasDown = false;

  /// ใกล้ครบ 7 วันให้อัปเดตเบื้องหลังตอนต่อ Wi-Fi
  /// ครบ 7 วันแล้วอัปเดตเมื่อมีเน็ต โดยยังใช้ข้อมูลชุดเดิมระหว่างโหลด
  Future<void> _refreshPlotsInBackground() async {
    if (!isAuthenticated) return;
    try {
      final results = await _connectivity.checkConnectivity();
      final online = results.any((r) => r != ConnectivityResult.none);
      if (!online) return;
      final wifi =
          results.contains(ConnectivityResult.wifi) ||
          results.contains(ConnectivityResult.ethernet);
      final svc = ParcelService(api);
      if (wifi) await svc.refreshPlotsIfDue(wifiOnly: true);
      await svc.refreshPlotsIfDue();
    } catch (_) {}
  }

  /// Retries the token refresh when connectivity returns and the
  /// session is in offline mode.
  void _onConnectivityChanged(List<ConnectivityResult> results) {
    final online = results.any((r) => r != ConnectivityResult.none);
    final becameOnline = online && _netWasDown;
    _netWasDown = !online;
    if (!online || !isAuthenticated) return;
    if (_offline) unawaited(_refreshDedup());
    // คิว PATCH + กิจกรรมที่ค้างจากตอนออฟไลน์ — ส่งอัตโนมัติ
    // เมื่อเน็ตกลับ ไม่ต้องรอผู้ใช้เปิดหน้ารายละเอียดแปลงอีกครั้ง
    if (becameOnline) {
      final svc = ParcelService(api);
      unawaited(svc.flushPendingEdits());
      unawaited(svc.flushQueuedActivities());
      unawaited(svc.fetchOptions());
      unawaited(_refreshPlotsInBackground());
      unawaited(NotificationsViewModel.refreshBadge(api));
      unawaited(FailedEditsViewModel.seedCountFor(api));
      unawaited(DraftsViewModel.seedQueuedCount());
    }
  }

  @override
  void dispose() {
    _connectivitySub?.cancel();
    super.dispose();
  }

  /// refresh ที่กำลังทำอยู่ — Keycloak rotate refresh token ทุกครั้ง
  /// ถ้า 2 request ยิง refresh ซ้อน (getAccessToken จากหลาย call
  /// พร้อมกัน / connectivity event) ตัวที่สองจะโดนปฏิเสธแล้วไหลเข้า
  /// AuthException → _clear() = ผู้ใช้หลุดออกทั้งที่ token ยังดี
  Future<void>? _refreshing;

  Future<void> _refreshDedup() =>
      _refreshing ??= refresh().whenComplete(() => _refreshing = null);

  /// Refreshes the access token using the stored refresh token.
  /// Call when the app resumes or connectivity returns.
  Future<void> refresh() async {
    final rt = _session?.refreshToken;
    if (rt == null) return;
    try {
      _session = await _attachPhoto(
        await _auth.refresh(rt, fallbackIdToken: _session?.idToken),
      );
      await ParcelLocalStore.setUserScope(_session!.user.id);
      _offline = false;
      await _store.save(_session!);
      // token สด + server ติดต่อได้ — จังหวะดีสุดในการส่งคิว
      // PATCH + กิจกรรมที่ค้างจากตอนออฟไลน์
      final svc = ParcelService(api);
      unawaited(svc.flushPendingEdits());
      unawaited(svc.flushQueuedActivities());
      unawaited(svc.fetchOptions());
      // badge กระดิ่ง — รีเฟรชจำนวนยังไม่อ่านทุกครั้งที่ session
      // สด (login/resume/เน็ตกลับ) ไม่ต้องรอเปิดหน้าแจ้งเตือน
      unawaited(NotificationsViewModel.refreshBadge(api));
      unawaited(FailedEditsViewModel.seedCountFor(api));
      unawaited(DraftsViewModel.seedQueuedCount());
      unawaited(_refreshPlotsInBackground());
      // session ใหม่มาจาก id_token claims (ไม่มี phone/email จริง)
      // — ดึงจาก backend ทับทุกครั้งที่ refresh ไม่งั้นค่าหาย
      unawaited(_hydrateAccount());
    } on AuthException {
      await _clear();
    } catch (_) {
      _offline = true;
    }
    notifyListeners();
  }

  Future<void> _clear() async {
    _session = null;
    _status = AuthStatus.unauthenticated;
    // ข้อมูล local (ร่าง/คิว/งานค้าง) ผูกกับ user — ออกจาก scope
    // ไม่ให้คนถัดไปบนเครื่องเดียวกันเห็น/ยิงคิวของคนก่อน
    await ParcelLocalStore.setUserScope(null);
    // badge กระดิ่งเป็นของ user คนก่อน — ล้างทุกเส้นทางหลุด
    // (signOut กดเอง + refresh token โดนปฏิเสธ)
    NotificationsViewModel.clearBadge();
    try {
      await _store.clear();
    } catch (_) {}
  }
}
