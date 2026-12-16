part of 'plot_activities_view.dart';

/// การกระทำของ _BodyState — ปุ่มดาวน์โหลด/หมุด+กล้องแผนที่ย่อ/
/// นำทางไปหน้าอื่น; แยกจากไฟล์หลักให้ build อ่านง่าย —
/// ยังเข้าถึง state ทุกตัวผ่าน extension เหมือนเดิม

extension _PlotActivitiesInteractions on _BodyState {
  /// ปุ่มข้างฟิลเตอร์ — push หน้าดาวน์โหลดข้อมูลแปลงเดิม
  /// (เลือกปีก่อนโหลด); โหลดเสร็จ pop กลับมา → รีเฟรชรายการ
  /// + จุดเสี่ยง แล้วแจ้งผลด้วย dialog กลางจอ
  Future<void> _openDownload(PlotActivitiesViewModel vm) async {
    final dvm = vm.createDownloadVm();
    final result = await Navigator.of(context).push<PlotDownloadResult>(
      MaterialPageRoute(builder: (_) => PlotDownloadView(viewModel: dvm)),
    );
    dvm.dispose();
    if (result == null || !mounted) return;
    _rebuild(() => _downloading = true);
    final err = await vm.downloadFresh();
    if (!mounted) return;
    _rebuild(() => _downloading = false);
    await showActionResult(
      context,
      err: err,
      okMsg: 'ดาวน์โหลดสำเร็จ',
      okDetail: 'ข้อมูลแปลงและจุดเสี่ยงเป็นของใหม่แล้ว',
      failTitle: 'ดาวน์โหลดไม่สำเร็จ',
    );
  }

  Marker _plotMarker(PlotActivitiesViewModel vm, PlotListItem p) => Marker(
    markerId: MarkerId(p.id),
    position: LatLng(p.centerLat!, p.centerLng!),
    icon: vm.selectedId == p.id
        ? BitmapDescriptor.defaultMarkerWithHue(BitmapDescriptor.hueYellow)
        : BitmapDescriptor.defaultMarker,
    infoWindow: InfoWindow(title: p.name),
    onTap: () {
      // แตะหมุด = เลือกแปลงเหมือนแตะการ์ด —
      // reset guard ให้ซูมใหม่ได้แม้แปลงเดิม
      _lastFocusedId = null;
      vm.select(p.id);
    },
  );

  /// หมุดทุกแปลงแบบเดี่ยว — เคยลอง cluster แต่ผู้ใช้บอก
  /// ใช้ยาก คืนเป็นแสดงทุกหมุดเหมือนเดิม
  Set<Marker> _miniMarkers(PlotActivitiesViewModel vm) => {
    for (final p in vm.items)
      if (p.centerLat != null && p.centerLng != null) _plotMarker(vm, p),
  };

  /// เลือกการ์ด → กล้องแผนที่ย่อบินไปหาแปลงนั้น — มี polygon
  /// ให้ fit bounds เห็นทั้งแปลง ไม่งั้นซูมเข้ากลางแปลง
  void _maybeFocusSelected(PlotActivitiesViewModel vm) {
    final sel = vm.selected;
    if (sel == null ||
        sel.centerLat == null ||
        sel.centerLng == null ||
        _lastFocusedId == sel.id) {
      return;
    }
    _lastFocusedId = sel.id;
    final ctrl = _mapCtrl;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (ctrl == null || !mounted) return;
      double minLat = 90, maxLat = -90, minLng = 180, maxLng = -180;
      for (final p in sel.points) {
        if (p.latitude < minLat) minLat = p.latitude;
        if (p.latitude > maxLat) maxLat = p.latitude;
        if (p.longitude < minLng) minLng = p.longitude;
        if (p.longitude > maxLng) maxLng = p.longitude;
      }
      if (sel.points.length >= 3) {
        ctrl.animateCamera(
          CameraUpdate.newLatLngBounds(
            LatLngBounds(
              southwest: LatLng(minLat, minLng),
              northeast: LatLng(maxLat, maxLng),
            ),
            48, // padding รอบ polygon (px)
          ),
        );
      } else {
        ctrl.animateCamera(
          CameraUpdate.newLatLngZoom(
            LatLng(sel.centerLat!, sel.centerLng!),
            17,
          ),
        );
      }
      // การ์ดแปลงที่เลือกถูกย้ายขึ้นอันแรก — เลื่อน list ขึ้นให้เห็น
      if (_listCtrl.hasClients && _listCtrl.offset > 0) {
        _listCtrl.animateTo(
          0,
          duration: const Duration(milliseconds: 300),
          curve: Curves.easeOut,
        );
      }
    });
  }

  /// ปรับกล้องให้เห็นแปลงที่โหลดมาทั้งหมด — refit เมื่อชุด items เปลี่ยน
  void _maybeFit(PlotActivitiesViewModel vm) {
    if (_mapCtrl == null ||
        vm.items.isEmpty ||
        identical(_fittedItems, vm.items)) {
      return;
    }
    _fittedItems = vm.items;
    final ctrl = _mapCtrl;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (ctrl == null || !mounted) return;
      double minLat = 90, maxLat = -90, minLng = 180, maxLng = -180;
      var n = 0;
      for (final p in vm.items) {
        final lat = p.centerLat;
        final lng = p.centerLng;
        if (lat == null || lng == null) continue;
        n++;
        if (lat < minLat) minLat = lat;
        if (lat > maxLat) maxLat = lat;
        if (lng < minLng) minLng = lng;
        if (lng > maxLng) maxLng = lng;
      }
      if (n == 0) return;
      const pad = 0.005; // ~500 ม. กันจุดเดียว zoom ลึกเกิน
      ctrl.animateCamera(
        CameraUpdate.newLatLngBounds(
          LatLngBounds(
            southwest: LatLng(minLat - pad, minLng - pad),
            northeast: LatLng(maxLat + pad, maxLng + pad),
          ),
          30,
        ),
      );
    });
  }

  /// ปุ่ม "แสดงผลบนแผนที่" → MapView เต็มจอโหมดแผนที่แปลง
  /// (ไม่เด้งหน้าดาวน์โหลดซ้ำ; ฟิลเตอร์ปีส่งต่อให้ viewport fetch ด้วย)
  void _openFullMap(PlotActivitiesViewModel vm) {
    Navigator.of(context).push(
      MaterialPageRoute(
        builder: (_) => MapView(
          parcelBrowser: true,
          autoPromptDownload: false,
          createViewModel: () => createMapViewModel(
            context,
            canDrawManually: false,
            yearAllowlist: vm.years.isEmpty ? null : {...vm.years},
          ),
        ),
      ),
    );
  }

  /// ปุ่ม "เลือก" บนการ์ด — mark การ์ดไว้ + เด้งไปแผนที่เต็มจอบินไป
  /// แปลงนั้นและแสดง sheet ข้อมูลแปลงทันที (polygon แปลงถูก seed
  /// เข้าแผนที่ด้วย เห็นขอบแปลงแม้ยังไม่ได้ดาวน์โหลดชุดนั้น)
  void _openParcelMap(PlotListItem item, PlotActivitiesViewModel vm) {
    if (vm.selectedId != item.id) vm.select(item.id);
    final parcel = Parcel(
      id: item.id,
      name: item.name,
      owner: item.farmerName,
      productionYear: item.productionYear,
      points: item.points,
      centerOverride: item.centerLat != null && item.centerLng != null
          ? ll.LatLng(item.centerLat!, item.centerLng!)
          : null,
      meta: ParcelMeta({
        if (item.sequenceNo != null) 'sequenceNo': item.sequenceNo,
        if (item.rootNo != null) 'rootNo': item.rootNo,
        if (item.village != null) 'village': item.village,
        if (item.subdistrict != null) 'subdistrict': item.subdistrict,
        if (item.district != null) 'district': item.district,
        if (item.province != null) 'province': item.province,
        if (item.caneType != null) 'caneType': item.caneType,
        if (item.caneVariety != null) 'caneVariety': item.caneVariety,
        if (item.caneGroup != null) 'caneGroup': item.caneGroup,
        if (item.zone != null) 'zone': item.zone,
      }),
    );
    Navigator.of(context).push(
      MaterialPageRoute(
        builder: (_) => MapView(
          parcelBrowser: true,
          autoPromptDownload: false,
          focusParcel: parcel,
          createViewModel: () => createMapViewModel(
            context,
            canDrawManually: false,
            initialParcels: [parcel],
            yearAllowlist: vm.years.isEmpty ? null : {...vm.years},
          ),
        ),
      ),
    );
  }
}
