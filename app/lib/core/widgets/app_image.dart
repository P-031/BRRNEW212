import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';

/// ImageProvider สำหรับ path ไฟล์ในเครื่อง — บน web ไม่มี filesystem
/// (image_picker คืน blob: URL) เลยใช้ NetworkImage แทน FileImage
/// ซึ่งอ่าน blob URL ได้อยู่แล้ว
ImageProvider<Object> appImageProvider(String path) =>
    kIsWeb ? NetworkImage(path) : FileImage(File(path));

/// Image widget สำหรับ path ไฟล์ในเครื่อง — รับ param เดียวกับ
/// Image.file; บน web เด้งไป Image.network อ่าน blob URL แทน
Widget appFileImage(
  String path, {
  double? width,
  double? height,
  int? cacheWidth,
  int? cacheHeight,
  BoxFit? fit,
  Widget Function(BuildContext, Object, StackTrace?)? errorBuilder,
}) => kIsWeb
    ? Image.network(
        path,
        width: width,
        height: height,
        cacheWidth: cacheWidth,
        cacheHeight: cacheHeight,
        fit: fit,
        errorBuilder: errorBuilder,
      )
    : Image.file(
        File(path),
        width: width,
        height: height,
        cacheWidth: cacheWidth,
        cacheHeight: cacheHeight,
        fit: fit,
        errorBuilder: errorBuilder,
      );
