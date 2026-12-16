import 'package:brr/core/widgets/app_image.dart';

import 'package:flutter/material.dart';
import 'package:iconsax/iconsax.dart';
import 'package:image_picker/image_picker.dart';
import 'package:provider/provider.dart';

import 'package:brr/core/theme/app_theme.dart';
import 'package:brr/core/widgets/brr_app_bar.dart';
import 'package:brr/core/widgets/image_source_sheet.dart';
import 'package:brr/core/widgets/result_dialog.dart';
import 'package:brr/features/auth/viewmodels/auth_viewmodel.dart';

/// แก้ไขโปรไฟล์ — avatar, email, phone. Values are collected and
/// passed to [AuthViewModel.updateProfile] (PATCH /me — phone/email
/// ขึ้น backend จริง, รูปยังเก็บในเครื่อง)
class EditProfileView extends StatefulWidget {
  const EditProfileView({super.key});

  @override
  State<EditProfileView> createState() => _EditProfileViewState();
}

class _EditProfileViewState extends State<EditProfileView> {
  late final TextEditingController _emailCtrl;
  late final TextEditingController _phoneCtrl;
  late final AuthViewModel _auth;
  XFile? _photo;
  // ค่าล่าสุดที่ sync จาก profile — ถ้าช่องยังตรงค่าเดิมแปลว่า user
  // ไม่ได้พิมพ์ทับ อัปเดตตามค่าใหม่จาก backend ได้ (hydrate มาช้า)
  String? _lastEmail;
  String? _lastPhone;

  @override
  void initState() {
    super.initState();
    _auth = context.read<AuthViewModel>();
    final u = _auth.user;
    _lastEmail = u?.email;
    _lastPhone = u?.phone;
    _emailCtrl = TextEditingController(text: u?.email ?? '');
    _phoneCtrl = TextEditingController(text: u?.phone ?? '');
    _auth.addListener(_syncFromUser);
  }

  @override
  void dispose() {
    _auth.removeListener(_syncFromUser);
    _emailCtrl.dispose();
    _phoneCtrl.dispose();
    super.dispose();
  }

  void _syncFromUser() {
    final u = _auth.user;
    if (u == null) return;
    if (_emailCtrl.text == (_lastEmail ?? '') && u.email != _lastEmail) {
      _emailCtrl.text = u.email ?? '';
    }
    if (_phoneCtrl.text == (_lastPhone ?? '') && u.phone != _lastPhone) {
      _phoneCtrl.text = u.phone ?? '';
    }
    _lastEmail = u.email;
    _lastPhone = u.phone;
  }

  Future<void> _pickPhoto() async {
    final source = await showImageSourceSheet(context);
    if (source == null) return;
    // pickImage throw ได้ (already_active / camera busy บนบางเครื่อง)
    try {
      final x = await ImagePicker().pickImage(source: source, maxWidth: 1024);
      if (x != null && mounted) setState(() => _photo = x);
    } catch (_) {
      if (!mounted) return;
      await showResultDialog(
        context,
        success: false,
        title: 'เลือกรูปไม่สำเร็จ',
      );
    }
  }

  Future<void> _save() async {
    final error = await context.read<AuthViewModel>().updateProfile(
      email: _emailCtrl.text.trim(),
      phone: _phoneCtrl.text.trim(),
      photoPath: _photo?.path,
    );
    if (!mounted) return;
    await showResultDialog(
      context,
      success: error == null,
      title: error ?? 'บันทึกโปรไฟล์แล้ว',
    );
    if (error == null && mounted) Navigator.pop(context);
  }

  /// ช่องกรอก — label แยกเหนือช่อง (pattern เดียวกับหน้า
  /// เปลี่ยนรหัสผ่าน) + icon นำหน้าในช่อง
  Widget _field(
    String label,
    TextEditingController ctrl, {
    required IconData icon,
    TextInputType? keyboardType,
  }) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          label,
          style: const TextStyle(
            fontSize: 18,
            fontWeight: FontWeight.w600,
            color: Colors.black87,
          ),
        ),
        const SizedBox(height: 6),
        TextFormField(
          controller: ctrl,
          keyboardType: keyboardType,
          textAlign: TextAlign.start,
          style: const TextStyle(
            fontSize: 19,
            fontWeight: FontWeight.bold,
            color: Colors.black87,
          ),
          cursorColor: AppColors.gold,
          decoration: InputDecoration(
            filled: true,
            fillColor: Colors.grey.shade100,
            contentPadding: const EdgeInsets.symmetric(
              horizontal: 14,
              vertical: 13,
            ),
            prefixIcon: Icon(icon),
            enabledBorder: OutlineInputBorder(
              borderRadius: BorderRadius.circular(10),
              borderSide: BorderSide(color: Colors.grey.shade300),
            ),
            focusedBorder: OutlineInputBorder(
              borderRadius: BorderRadius.circular(10),
              borderSide: const BorderSide(color: AppColors.gold, width: 2),
            ),
          ),
        ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final user = context.watch<AuthViewModel>().user;
    return Scaffold(
      appBar: brrAppBar('แก้ไขโปรไฟล์'),
      body: ListView(
        padding: const EdgeInsets.all(20),
        children: [
          Center(
            child: GestureDetector(
              onTap: _pickPhoto,
              child: Stack(
                children: [
                  CircleAvatar(
                    radius: 56,
                    backgroundColor: AppColors.gold,
                    child: CircleAvatar(
                      radius: 52,
                      backgroundColor: Colors.white,
                      backgroundImage: _photo != null
                          ? ResizeImage(
                              appImageProvider(_photo!.path),
                              width: 320,
                            )
                          : (user?.photoPath != null
                                ? ResizeImage(
                                    appImageProvider(user!.photoPath!),
                                    width: 320,
                                  )
                                : null),
                      onBackgroundImageError:
                          _photo != null || user?.photoPath != null
                          ? (_, _) {}
                          : null,
                      child: _photo == null && user?.photoPath == null
                          ? Text(
                              (user?.displayName.isNotEmpty == true
                                      ? user!.displayName[0]
                                      : '?')
                                  .toUpperCase(),
                              style: const TextStyle(
                                color: AppColors.green,
                                fontSize: 38,
                                fontWeight: FontWeight.bold,
                              ),
                            )
                          : null,
                    ),
                  ),
                  const Positioned(
                    bottom: 0,
                    right: 0,
                    child: CircleAvatar(
                      radius: 16,
                      backgroundColor: AppColors.gold,
                      child: Icon(
                        Iconsax.camera,
                        size: 16,
                        color: Colors.white,
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
          const SizedBox(height: 8),
          const Center(
            child: Text(
              'แตะเพื่อเปลี่ยนรูปโปรไฟล์',
              style: TextStyle(color: Colors.black45, fontSize: 13),
            ),
          ),
          const SizedBox(height: 28),
          _field(
            'อีเมล',
            _emailCtrl,
            icon: Iconsax.sms,
            keyboardType: TextInputType.emailAddress,
          ),
          const SizedBox(height: 16),
          _field(
            'เบอร์โทร',
            _phoneCtrl,
            icon: Iconsax.call,
            keyboardType: TextInputType.phone,
          ),
          const SizedBox(height: 32),
          SizedBox(
            height: 50,
            child: FilledButton(
              onPressed: _save,
              child: const Text(
                'บันทึก',
                style: TextStyle(fontSize: 16, fontWeight: FontWeight.bold),
              ),
            ),
          ),
        ],
      ),
    );
  }
}
