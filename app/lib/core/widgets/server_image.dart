import 'dart:typed_data';

import 'package:flutter/material.dart';

/// รูปจาก server (เช่น `photoUrl` = `/uploads/plots/a.jpg`) — `/uploads`
/// อยู่หลัง requireAuth: Image.network เปล่าๆ ไม่มี base URL และไม่มี
/// header Authorization เลยโหลดไม่ขึ้น widget นี้รับ bytes จาก [load]
/// แล้วแสดงด้วย Image.memory
///
/// [load] คืน null → [errorBuilder]
class ServerImage extends StatefulWidget {
  const ServerImage(
    this.url, {
    super.key,
    required this.load,
    this.width,
    this.height,
    this.fit,
    this.cacheWidth,
    this.errorBuilder,
    this.placeholder,
  });

  final String url;
  final Future<Uint8List?> Function(String url) load;
  final double? width;
  final double? height;
  final BoxFit? fit;
  final int? cacheWidth;
  final WidgetBuilder? errorBuilder;
  final WidgetBuilder? placeholder;

  /// cache ในหน่วยความจำ — เปิดหน้าเดิมซ้ำไม่ต้องโหลดใหม่ (จำกัดจำนวน)
  static final _cache = <String, Uint8List>{};
  static const _maxCache = 40;

  /// ล้าง cache — เรียกเมื่อรูปบน server ถูกแทนที่ด้วย url เดิม
  static void evict(String url) => _cache.remove(url);

  @override
  State<ServerImage> createState() => _ServerImageState();
}

class _ServerImageState extends State<ServerImage> {
  Future<Uint8List?>? _future;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _future ??= _load();
  }

  @override
  void didUpdateWidget(covariant ServerImage old) {
    super.didUpdateWidget(old);
    if (old.url != widget.url) _future = _load();
  }

  Future<Uint8List?> _load() async {
    final url = widget.url;
    final hit = ServerImage._cache.remove(url);
    if (hit != null) {
      ServerImage._cache[url] = hit; // ย้ายไปท้าย = ใช้ล่าสุด
      return hit;
    }
    final bytes = await widget.load(url);
    if (bytes != null) {
      ServerImage._cache[url] = bytes;
      while (ServerImage._cache.length > ServerImage._maxCache) {
        ServerImage._cache.remove(ServerImage._cache.keys.first);
      }
    }
    return bytes;
  }

  Widget _error(BuildContext context) =>
      widget.errorBuilder?.call(context) ??
      SizedBox(width: widget.width, height: widget.height);

  @override
  Widget build(BuildContext context) {
    return FutureBuilder<Uint8List?>(
      future: _future,
      builder: (context, s) {
        if (s.connectionState != ConnectionState.done) {
          return widget.placeholder?.call(context) ??
              Container(
                width: widget.width,
                height: widget.height,
                color: const Color(0xFFEFEFEF),
              );
        }
        final bytes = s.data;
        if (bytes == null) return _error(context);
        return Image.memory(
          bytes,
          width: widget.width,
          height: widget.height,
          fit: widget.fit,
          cacheWidth: widget.cacheWidth,
          gaplessPlayback: true,
          errorBuilder: (ctx, _, _) => _error(ctx),
        );
      },
    );
  }
}
