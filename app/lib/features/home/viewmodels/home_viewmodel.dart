import 'package:flutter/foundation.dart';

import 'package:brr/features/auth/models/user_profile.dart';
import 'package:brr/features/auth/viewmodels/auth_viewmodel.dart';

/// ViewModel ของหน้า Home — ครอบ session user จาก AuthViewModel
/// ให้ view อ่านผ่านตัวเอง ไม่ยืม VM ของ feature อื่นตรงๆ;
/// state/logic เฉพาะ home ที่เพิ่มภายหลังอยู่ที่นี่
class HomeViewModel extends ChangeNotifier {
  HomeViewModel(AuthViewModel auth) : _auth = auth {
    _auth.addListener(notifyListeners);
  }

  final AuthViewModel _auth;

  UserProfile? get user => _auth.user;
  bool get isOffline => _auth.isOffline;
  bool get isOfficer => _auth.user?.isOfficer ?? false;

  @override
  void dispose() {
    _auth.removeListener(notifyListeners);
    super.dispose();
  }
}
