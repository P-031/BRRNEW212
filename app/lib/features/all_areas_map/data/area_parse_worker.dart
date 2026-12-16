import 'dart:async';
import 'dart:isolate';

import 'package:flutter/foundation.dart';

import 'package:brr/features/all_areas_map/data/area_row.dart';

/// isolate ตัวเดียวอยู่ยาวตลอดการโหลด แปลงหน้าแปลงทีละหน้า
/// แทน compute() ที่เปิด isolate ใหม่ทุกหน้า — ไม่เสียเวลาเปิด/ปิด
/// และโหลดพร้อมกัน 6 หน้าก็ไม่แปลง JSON 6 ก้อนพร้อมกัน (RAM ไม่พุ่งบนเครื่องแรมน้อย)
class AreaParseWorker {
  AreaParseWorker._();

  static Future<_Worker>? _worker;

  static Future<AreaPageRows> parse(AreaPageJob job) async {
    final _Worker worker;
    try {
      worker = await (_worker ??= _Worker.spawn());
    } catch (_) {
      _worker = null;
      return compute(parseAreaPage, job);
    }
    return worker.run(job);
  }

  /// ปิด isolate — เรียกตอนออกจากหน้าแผนที่
  static void close() {
    final worker = _worker;
    _worker = null;
    unawaited(worker?.then((w) => w.close(), onError: (Object _) {}));
  }
}

class _Worker {
  _Worker(this._isolate, this._send) {
    _replies.listen(_onReply);
  }

  final Isolate _isolate;
  final SendPort _send;
  final ReceivePort _replies = ReceivePort();
  final Map<int, Completer<AreaPageRows>> _pending = {};
  int _next = 0;

  static Future<_Worker> spawn() async {
    final hello = ReceivePort();
    final isolate = await Isolate.spawn(
      _main,
      hello.sendPort,
      debugName: 'area-parse',
    );
    final send = await hello.first as SendPort;
    return _Worker(isolate, send);
  }

  Future<AreaPageRows> run(AreaPageJob job) {
    final id = _next++;
    final done = Completer<AreaPageRows>();
    _pending[id] = done;
    _send.send((id, job, _replies.sendPort));
    return done.future;
  }

  void _onReply(Object? message) {
    final (int id, AreaPageRows? rows, String? error) =
        message as (int, AreaPageRows?, String?);
    final done = _pending.remove(id);
    if (done == null) return;
    if (rows != null) {
      done.complete(rows);
    } else {
      done.completeError(
        FormatException(error ?? 'อ่านข้อมูลจากเซิร์ฟเวอร์ไม่ได้'),
      );
    }
  }

  void close() {
    _replies.close();
    _isolate.kill(priority: Isolate.immediate);
    for (final done in _pending.values) {
      done.completeError(StateError('ปิดตัวแปลงข้อมูลแล้ว'));
    }
    _pending.clear();
  }
}

void _main(SendPort hello) {
  final port = ReceivePort();
  hello.send(port.sendPort);
  port.listen((message) {
    final (int id, AreaPageJob job, SendPort reply) =
        message as (int, AreaPageJob, SendPort);
    try {
      reply.send((id, parseAreaPage(job), null));
    } on FormatException catch (e) {
      reply.send((id, null, e.message));
    } catch (e) {
      reply.send((id, null, '$e'));
    }
  });
}
