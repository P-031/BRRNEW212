import 'package:flutter_dotenv/flutter_dotenv.dart';

/// อ่านที่อยู่ API แผนที่แปลงจาก `.env` — ไม่ฝัง IP ไว้ในโค้ด
/// `--dart-define=AREAS_API_BASE_URL=...` ทับค่าในไฟล์ได้
class AppEnv {
  AppEnv._();

  static String areasBaseUrl = '';

  static Future<void> load() async {
    const fromDefine = String.fromEnvironment('AREAS_API_BASE_URL');
    if (fromDefine.isNotEmpty) {
      areasBaseUrl = _trimSlash(fromDefine);
      return;
    }
    try {
      await dotenv.load(fileName: '.env');
      final apiBaseUrl = dotenv.env['API_BASE_URL']?.trim() ?? '';
      final apiUrl = dotenv.env['API_URL']?.trim() ?? '';
      areasBaseUrl = _trimSlash(apiBaseUrl.isNotEmpty ? apiBaseUrl : apiUrl);
    } catch (_) {
      areasBaseUrl = '';
    }
  }

  static String _trimSlash(String value) =>
      value.endsWith('/') ? value.substring(0, value.length - 1) : value;
}
