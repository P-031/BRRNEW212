import 'package:flutter/foundation.dart';

import 'package:brr/core/services/api_client.dart';
import 'package:brr/features/map/data/parcel_service.dart';
import 'package:brr/features/map/models/deleted_plot.dart';

/// หน้า "แปลงที่ถูกลบ" (เจ้าหน้าที่) — ดูรายการ GET /plots/deleted
/// แล้วกดกู้คืน POST /plots/:plotId/restore (สำเร็จแล้วแปลงกลับขึ้นแผนที่ทันที)
class DeletedPlotsViewModel extends ChangeNotifier {
  DeletedPlotsViewModel(this._service);

  factory DeletedPlotsViewModel.forApi(ApiClient? api) =>
      DeletedPlotsViewModel(ParcelService(api));

  final ParcelService _service;

  List<DeletedPlot> _items = const [];
  List<DeletedPlot> get items => _items;

  bool _loading = false;
  bool get loading => _loading;

  String? _error;
  String? get error => _error;

  String? _restoringId;
  String? get restoringId => _restoringId;
  bool get restoring => _restoringId != null;

  bool _disposed = false;

  void _notify() {
    if (!_disposed) notifyListeners();
  }

  Future<void> load() async {
    _loading = true;
    _error = null;
    _notify();
    try {
      _items = await _service.fetchDeletedPlots();
    } catch (e) {
      _error = '$e'.replaceFirst('Exception: ', '');
    } finally {
      _loading = false;
      _notify();
    }
  }

  /// กู้คืนแปลง — คืน null เมื่อสำเร็จ (เอาออกจากรายการแล้ว)
  /// ไม่สำเร็จคืน [PlotRestoreException] ให้หน้าจอแสดงข้อความ
  Future<PlotRestoreException?> restore(DeletedPlot plot) async {
    if (_restoringId != null) return null;
    _restoringId = plot.id;
    _notify();
    try {
      await _service.restorePlot(plot.id);
      _items = [
        for (final p in _items)
          if (p.id != plot.id) p,
      ];
      return null;
    } on PlotRestoreException catch (e) {
      return e;
    } catch (e) {
      return PlotRestoreException(0, '$e'.replaceFirst('Exception: ', ''));
    } finally {
      _restoringId = null;
      _notify();
    }
  }

  @override
  void dispose() {
    _disposed = true;
    super.dispose();
  }
}
