import 'package:flutter/material.dart';
import 'package:iconsax/iconsax.dart';
import 'package:provider/provider.dart';

import 'package:brr/core/theme/app_theme.dart';
import 'package:brr/core/widgets/option_popup.dart';
import 'package:brr/features/auth/viewmodels/auth_viewmodel.dart';
import 'package:brr/features/auth/views/auth_scaffold.dart';

class LoginView extends StatefulWidget {
  const LoginView({super.key});

  @override
  State<LoginView> createState() => _LoginViewState();
}

class _LoginViewState extends State<LoginView> {
  final _formKey = GlobalKey<FormState>();
  final _userCtrl = TextEditingController();
  final _passCtrl = TextEditingController();
  final _userFocus = FocusNode();
  final _passFocus = FocusNode();
  bool _obscurePassword = true;

  @override
  void initState() {
    super.initState();
    for (final node in [_userFocus, _passFocus]) {
      node.addListener(() => setState(() {}));
    }
  }

  @override
  void dispose() {
    _userCtrl.dispose();
    _passCtrl.dispose();
    _userFocus.dispose();
    _passFocus.dispose();
    super.dispose();
  }

  Widget _animatedField({required bool focused, required Widget child}) {
    return AnimatedScale(
      scale: focused ? 1.04 : 1.0,
      duration: const Duration(milliseconds: 180),
      curve: Curves.easeOut,
      child: child,
    );
  }

  InputDecoration _decoration({
    String? hint,
    required IconData icon,
    Widget? suffix,
    bool hasError = false,
  }) {
    return InputDecoration(
      hintText: hint,
      hintStyle: const TextStyle(
        fontSize: 18,
        color: Colors.black45,
        fontWeight: FontWeight.w500,
      ),
      prefixIcon: Icon(icon, color: hasError ? Colors.redAccent : null),
      suffixIcon: suffix,
      filled: true,
      fillColor: Colors.white,
      enabledBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(12),
        borderSide: BorderSide(
          color: hasError ? Colors.redAccent : Colors.black45,
          width: hasError ? 3 : 1.5,
        ),
      ),
      focusedBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(12),
        borderSide: BorderSide(
          color: hasError ? Colors.redAccent : AppColors.gold,
          width: hasError ? 3 : 2.5,
        ),
      ),
      errorBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(12),
        borderSide: const BorderSide(color: Colors.redAccent, width: 3),
      ),
      focusedErrorBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(12),
        borderSide: const BorderSide(color: Colors.redAccent, width: 3),
      ),
      errorStyle: const TextStyle(
        fontSize: 15,
        color: Colors.white,
        fontWeight: FontWeight.w500,
        shadows: [
          Shadow(color: Colors.black87, blurRadius: 10, offset: Offset(0, 2)),
          Shadow(color: Colors.black54, blurRadius: 4, offset: Offset(0, 1)),
        ],
      ),
    );
  }

  Widget _fieldLabel(String text) => Padding(
    padding: const EdgeInsets.only(bottom: 8),
    child: Align(
      alignment: Alignment.centerLeft,
      child: Text(
        text,
        style: const TextStyle(
          fontSize: 17,
          color: Colors.white,
          fontWeight: FontWeight.w500,
          shadows: [
            Shadow(color: Colors.black87, blurRadius: 10, offset: Offset(0, 2)),
            Shadow(color: Colors.black54, blurRadius: 4, offset: Offset(0, 1)),
          ],
        ),
      ),
    ),
  );

  void _submit(AuthViewModel vm) {
    if (_formKey.currentState?.validate() ?? false) {
      vm.signIn(_userCtrl.text.trim(), _passCtrl.text);
    }
  }

  @override
  Widget build(BuildContext context) {
    final vm = context.watch<AuthViewModel>();
    final scheme = Theme.of(context).colorScheme;
    return AuthScaffold(
      child: Container(
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(28),
          border: Border.all(
            color: Colors.white.withValues(alpha: 0.6),
            width: 1.5,
          ),
          boxShadow: const [
            BoxShadow(
              color: Colors.black38,
              blurRadius: 18,
              offset: Offset(0, 8),
            ),
          ],
        ),
        child: Card(
          elevation: 0,
          margin: EdgeInsets.zero,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(28),
          ),
          color: const Color(0xF21C1C1E),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 32, vertical: 40),
            child: Form(
              key: _formKey,
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Container(
                    decoration: BoxDecoration(
                      shape: BoxShape.circle,
                      border: Border.all(color: Colors.white, width: 3),
                    ),
                    child: const CircleAvatar(
                      radius: 40,
                      backgroundColor: Colors.transparent,
                      child: Icon(Iconsax.lock, size: 40, color: Colors.white),
                    ),
                  ),
                  const SizedBox(height: 24),
                  Text(
                    'BRR',
                    style: Theme.of(context).textTheme.headlineMedium?.copyWith(
                      fontSize: 36,
                      fontWeight: FontWeight.w500,
                      letterSpacing: 2,
                      color: AppColors.green,
                      shadows: const [
                        Shadow(color: Colors.white, blurRadius: 12),
                        Shadow(color: Colors.white, blurRadius: 4),
                      ],
                    ),
                  ),
                  const SizedBox(height: 8),
                  Text(
                    'เข้าสู่ระบบเพื่อใช้งานแอปพลิเคชัน',
                    style: Theme.of(context).textTheme.titleMedium?.copyWith(
                      fontSize: 17,
                      color: Colors.white,
                      fontWeight: FontWeight.w400,
                      shadows: const [
                        Shadow(
                          color: Colors.black87,
                          blurRadius: 10,
                          offset: Offset(0, 2),
                        ),
                        Shadow(
                          color: Colors.black54,
                          blurRadius: 4,
                          offset: Offset(0, 1),
                        ),
                      ],
                    ),
                    textAlign: TextAlign.center,
                  ),
                  const SizedBox(height: 32),
                  if (vm.savedAccounts.isNotEmpty) ...[
                    _fieldLabel(
                      'เลือกบัญชีที่บันทึกไว้ (${vm.savedAccounts.length})',
                    ),
                    InkWell(
                      borderRadius: BorderRadius.circular(28),
                      onTap: vm.isBusy
                          ? null
                          : () async {
                              final accounts = vm.savedAccounts;
                              final i = await showOptionPopup(
                                context,
                                title: 'เลือกบัญชีที่บันทึกไว้',
                                labels: [
                                  for (final a in accounts)
                                    '${a.displayName} (${a.username})',
                                ],
                              );
                              if (i != null) {
                                vm.signInWithSaved(accounts[i]);
                              }
                            },
                      child: InputDecorator(
                        decoration: _decoration(icon: Iconsax.people),
                        child: const Row(
                          children: [
                            Expanded(
                              child: Text(
                                'แตะเพื่อเลือกบัญชี',
                                style: TextStyle(
                                  fontSize: 18,
                                  color: Colors.black87,
                                  fontWeight: FontWeight.w500,
                                ),
                              ),
                            ),
                            Icon(
                              Iconsax.arrow_circle_down,
                              size: 28,
                              color: Colors.black87,
                            ),
                          ],
                        ),
                      ),
                    ),
                    const SizedBox(height: 16),
                  ],
                  _fieldLabel('บัญชีผู้ใช้'),
                  _animatedField(
                    focused: _userFocus.hasFocus,
                    child: TextFormField(
                      textAlign: TextAlign.start,
                      controller: _userCtrl,
                      focusNode: _userFocus,
                      enabled: !vm.isBusy,
                      keyboardType: TextInputType.text,
                      onChanged: (_) => vm.clearError(),
                      textInputAction: TextInputAction.next,
                      style: TextStyle(
                        fontSize: 18,
                        color: vm.error != null ? Colors.redAccent : null,
                      ),
                      decoration: _decoration(
                        hint: 'บัญชีผู้ใช้',
                        icon: Iconsax.user,
                        hasError: vm.error != null,
                      ),
                      validator: (v) => (v == null || v.trim().isEmpty)
                          ? 'กรุณากรอกบัญชีผู้ใช้'
                          : null,
                    ),
                  ),
                  const SizedBox(height: 16),
                  _fieldLabel('รหัสผ่าน'),
                  _animatedField(
                    focused: _passFocus.hasFocus,
                    child: TextFormField(
                      textAlign: TextAlign.start,
                      controller: _passCtrl,
                      focusNode: _passFocus,
                      enabled: !vm.isBusy,
                      obscureText: _obscurePassword,
                      onChanged: (_) => vm.clearError(),
                      textInputAction: TextInputAction.done,
                      onFieldSubmitted: (_) => _submit(vm),
                      style: TextStyle(
                        fontSize: 18,
                        color: vm.error != null ? Colors.redAccent : null,
                      ),
                      decoration: _decoration(
                        hint: 'รหัสผ่าน',
                        icon: Iconsax.lock,
                        hasError: vm.error != null,
                        suffix: IconButton(
                          icon: Icon(
                            _obscurePassword
                                ? Icons.visibility_off_outlined
                                : Icons.visibility_outlined,
                          ),
                          onPressed: () => setState(
                            () => _obscurePassword = !_obscurePassword,
                          ),
                        ),
                      ),
                      validator: (v) =>
                          (v == null || v.isEmpty) ? 'กรุณากรอกรหัสผ่าน' : null,
                    ),
                  ),
                  const SizedBox(height: 24),
                  SizedBox(
                    width: double.infinity,
                    child: _PopButton(
                      child: FilledButton.icon(
                        style: FilledButton.styleFrom(
                          padding: const EdgeInsets.symmetric(vertical: 16),
                        ),
                        onPressed: vm.isBusy ? null : () => _submit(vm),
                        icon: vm.isBusy
                            ? const SizedBox(
                                width: 18,
                                height: 18,
                                child: CircularProgressIndicator(
                                  strokeWidth: 2,
                                  color: Colors.white,
                                ),
                              )
                            : const Icon(Iconsax.login, size: 22),
                        label: Text(
                          vm.isBusy ? 'กำลังเข้าสู่ระบบ...' : 'เข้าสู่ระบบ',
                          style: const TextStyle(
                            fontSize: 17,
                            fontWeight: FontWeight.w500,
                          ),
                        ),
                      ),
                    ),
                  ),
                  if (vm.error != null) ...[
                    const SizedBox(height: 12),
                    Container(
                      width: double.infinity,
                      padding: const EdgeInsets.symmetric(
                        horizontal: 14,
                        vertical: 12,
                      ),
                      decoration: BoxDecoration(
                        color: scheme.error.withValues(alpha: 0.9),
                        borderRadius: BorderRadius.circular(10),
                        border: Border.all(
                          color: Colors.white.withValues(alpha: 0.5),
                        ),
                      ),
                      child: Row(
                        children: [
                          const Icon(
                            Iconsax.warning_2,
                            size: 20,
                            color: Colors.white,
                          ),
                          const SizedBox(width: 10),
                          Expanded(
                            child: Text(
                              vm.error!,
                              style: const TextStyle(
                                fontSize: 15,
                                height: 1.45,
                                color: Colors.white,
                                fontWeight: FontWeight.w400,
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ],
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// Lifts its child slightly on mouse hover / press.
class _PopButton extends StatefulWidget {
  const _PopButton({required this.child});

  final Widget child;

  @override
  State<_PopButton> createState() => _PopButtonState();
}

class _PopButtonState extends State<_PopButton> {
  bool _hover = false;
  bool _pressed = false;

  bool get _up => _hover || _pressed;

  @override
  Widget build(BuildContext context) {
    return Listener(
      onPointerDown: (_) => setState(() => _pressed = true),
      onPointerUp: (_) => setState(() => _pressed = false),
      onPointerCancel: (_) => setState(() => _pressed = false),
      child: MouseRegion(
        onEnter: (_) => setState(() => _hover = true),
        onExit: (_) => setState(() => _hover = false),
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 150),
          transform: Matrix4.translationValues(0, _up ? -4 : 0, 0),
          child: widget.child,
        ),
      ),
    );
  }
}
