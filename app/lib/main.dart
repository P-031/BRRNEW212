import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:provider/provider.dart';

import 'package:brr/core/android_map_setup_stub.dart'
    if (dart.library.io) 'package:brr/core/android_map_setup_io.dart';
import 'package:brr/core/config/app_env.dart';
import 'package:brr/core/services/api_client.dart';
import 'package:brr/core/services/app_route_observer.dart';
import 'package:brr/core/theme/app_theme.dart';
import 'package:brr/features/auth/viewmodels/auth_viewmodel.dart';
import 'package:brr/features/auth/views/auth_gate.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  await AppEnv.load();
  // ไม่ await — ช่วงล็อกอินยาวพอให้ Maps SDK เตรียมตัวเสร็จ
  // ก่อนผู้ใช้กดเข้าหน้าแผนที่
  unawaited(prepareAndroidMaps());
  // Global error boundary — async error ที่หลุดทุก try/catch จะมาที่
  // นี่แทนที่จะหายเงียบ; เป็นจุดเดียวที่ต่อ crash reporting
  // (Sentry/Crashlytics) ได้ทีหลังโดยไม่แก้โค้ดอื่น
  FlutterError.onError = (details) {
    FlutterError.presentError(details);
    debugPrint('FlutterError: ${details.exceptionAsString()}');
  };
  runZonedGuarded(
    () => runApp(
      MultiProvider(
        providers: [
          ChangeNotifierProvider(create: (_) => AuthViewModel()),
          // ApiClient ตัวเดียวกับ session — view สร้าง VM ผ่าน
          // helper ใน app_di.dart (VM ไม่เห็น BuildContext)
          Provider<ApiClient>(create: (ctx) => ctx.read<AuthViewModel>().api),
        ],
        child: const MyApp(),
      ),
    ),
    (error, stack) {
      // uncaught async error — พนักงานลงพื้นที่เจอ error กลางไร่
      // จะได้ไม่หายไปเงียบๆ; release ก็เห็นผ่าน logcat/แทน crash
      debugPrint('Uncaught zone error: $error\n$stack');
    },
  );
}

class MyApp extends StatelessWidget {
  const MyApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'BRR',
      theme: AppTheme.theme,
      localizationsDelegates: const [
        GlobalMaterialLocalizations.delegate,
        GlobalWidgetsLocalizations.delegate,
        GlobalCupertinoLocalizations.delegate,
      ],
      supportedLocales: const [Locale('th'), Locale('en')],
      locale: const Locale('th'),
      home: const AuthGate(),
      // observer กลาง — หน้าที่มี platform view ใช้รู้ว่าถูกทับ
      navigatorObservers: [appRouteObserver],
      // Scale UI density with screen width — design baseline is
      // ~390 logical px (typical phone). Text scales up on tablets /
      // down on small phones; clamped so extremes stay usable.
      // NOTE: multiplies the user's system font scale, not replaces it.
      // บน web จอกว้าง: จำกัด UI เป็นกรอบกว้างสุด 480 กึ่งกลางจอ —
      // layout มือถือไม่ยืดเต็มจอ desktop จนเพี้ยน
      builder: (context, child) {
        final mq = MediaQuery.of(context);
        const webMaxWidth = 480.0;
        final viewW = kIsWeb
            ? math.min(mq.size.width, webMaxWidth)
            : mq.size.width;
        final scale = (viewW / 390).clamp(0.85, 1.35).toDouble();
        Widget app = MediaQuery(
          data: mq.copyWith(
            size: Size(viewW, mq.size.height),
            textScaler: TextScaler.linear(scale * mq.textScaler.scale(1)),
          ),
          child: child!,
        );
        if (kIsWeb && mq.size.width > webMaxWidth) {
          app = ColoredBox(
            color: const Color(0xFF14251E),
            child: Center(
              child: ClipRect(
                child: SizedBox(width: webMaxWidth, child: app),
              ),
            ),
          );
        }
        return app;
      },
    );
  }
}
