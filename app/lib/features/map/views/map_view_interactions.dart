part of 'map_view.dart';

/// ตรรก์ปฏิสัมพันธ์กับแผนที่ของ _MapBodyState — แยกออกจาก
/// map_view.dart เพราะไฟล์เดิมยาวกว่าพันบรรทัด; extension
/// เข้าถึง field/method private ได้เหมือนเดิมทุกอย่าง
extension _MapInteractions on _MapBodyState {
  /// Push หน้าเลือกปี/ดาวน์โหลดทับแผนที่ — unmount GoogleMap ระหว่าง
  /// ถูกคลุม (platform view กิน GPU หนัก) แล้วเอาผลลัพธ์มาแสดงต่อ
  /// `autoPrompt` = เปิดเองตอนเข้าแผนที่ — ถ้าผู้ใช้ back ออกโดย
  /// ไม่เลือก ให้ปิดแผนที่ทิ้งด้วยกลับ home (ไม่ทิ้งแผนที่เปล่าค้าง)
  Future<void> _openDownload(MapViewModel vm, {bool autoPrompt = false}) async {
    _set(() => _formOpen = true);
    final dvm = vm.createDownloadVm();
    final result = await Navigator.of(context).push<PlotDownloadResult>(
      MaterialPageRoute(builder: (_) => PlotDownloadView(viewModel: dvm)),
    );
    dvm.dispose();
    if (!mounted) return;
    _set(() => _formOpen = false);
    if (result == null) {
      if (autoPrompt) Navigator.of(context).pop();
      return;
    }
    vm.applyDownload(result.page, result.selected, local: result.local);
    if (!result.local) unawaited(vm.syncOfflineInBackground(result.selected));
    // เฉพาะหน้าแผนที่ทั้งหมดยึดกล้องใกล้ตำแหน่งผู้ใช้ — โหมดวัด
    // พื้นที่ยัง fit ครอบแปลงเหมือนเดิม
    if (widget.parcelBrowser) {
      _fitNearUser(vm);
    } else {
      _fitParcels(vm);
    }
  }

  /// Push หน้า "ข้อมูลฉบับร่าง" — unmount GoogleMap ระหว่างถูกคลุม;
  /// ถ้ามีร่างถูกลบ (pop คืน true) → refetch กรอบปัจจุบันให้
  /// แปลงร่างที่ถูกลบหายจากแผนที่ทันที
  Future<void> _openDrafts(MapViewModel vm) async {
    _set(() => _formOpen = true);
    final changed = await Navigator.of(context).push<bool>(
      MaterialPageRoute(
        builder: (_) => DraftsView(
          vm: vm.createDraftsVm(),
          // officer แก้ร่างต้องเห็นช่องเลือกชาวไร่เหมือนทาง home —
          // ไม่ส่ง flag จะซ่อนช่องแล้วแปลงตกเป็นของ officer เอง
          isOfficer: vm.canDrawManually,
        ),
      ),
    );
    if (!mounted) return;
    _set(() => _formOpen = false);
    if (changed != true) return;
    final r = await _safeVisibleRegion();
    if (r == null || !mounted) return;
    vm.loadViewport(
      r.southwest.longitude,
      r.southwest.latitude,
      r.northeast.longitude,
      r.northeast.latitude,
    );
  }

  /// สีพื้น/เส้นของแปลง — กำหนดจุดเสี่ยงแล้ว=สีตามชนิดภัย
  /// (ชุดเดียวกับ chip ใน info sheet) / ที่เหลือ (บันทึกแล้ว
  /// รวมร่างในเครื่อง)=ม่วง; ที่กำลังวัดอยู่วาดทองแยกใน _polygons
  (Color, Color) _parcelColors(Parcel p, Map<String, String> risks) {
    // จุดเสี่ยงทาตามสีชนิดภัยเสมอ; ที่เหลือ (บันทึกแล้ว/ratingร่าง) = ม่วง
    final type = risks[p.id] ?? '';
    if (type.isEmpty) {
      return (AppColors.purple.withValues(alpha: 0.3), AppColors.purple);
    }
    final (_, bg, fg) = riskChipStyle(type);
    return (bg.withValues(alpha: 0.6), fg);
  }

  /// Lazily creates pin bitmaps for new draft indexes (async — markers
  /// fall back to a plain blue pin until their numbered icon is ready).
  void _ensurePinIcons(int count) {
    for (var i = _pinIcons.length + 1; i <= count; i++) {
      final n = i;
      _MapBodyState._numberedPin(n).then((icon) {
        if (mounted) _set(() => _pinIcons[n] = icon);
      });
    }
  }

  /// Tap a draft pin to arm/disarm it for moving; the next map tap
  /// relocates it. A gold ring marks the armed pin.
  void _toggleMovePin(int i) {
    _set(() {
      _movingIndex = _movingIndex == i ? null : i;
    });
    if (_movingIndex != null && _pinSelIcons[i + 1] == null) {
      final n = i + 1;
      _MapBodyState._numberedPin(n, ring: AppColors.gold).then((icon) {
        if (mounted) _set(() => _pinSelIcons[n] = icon);
      });
    }
  }

  /// Map tap: relocate an armed pin, otherwise drop a new point.
  /// Ignored while walk-measuring — pins come from the GPS stream.
  void _onMapTap(LatLng p, MapViewModel vm) {
    // กำลังมี route ทับอยู่ — event หลุดช่วง race ก่อน pointer-events
    // มีผล ไม่ใช่เจตนาแตะแผนที่
    if (_routeCovered) return;
    // tap ทะลุจากปุ่มลอยบน web — เพิ่งมี pointer ลงบน widget
    // ลอยไม่ถึงครึ่งวินาที ถือว่าไม่ใช่เจตนาแตะแผนที่
    if (_uiTapRecent()) return;
    // แตะแผนที่ = ออกจากช่องค้นหา — ปิดคีย์บอร์ด + ซ่อน dropdown
    _searchFocus.unfocus();
    if (vm.walking) return;
    final point = ll.LatLng(p.latitude, p.longitude);
    if (widget.parcelBrowser && !vm.drawing) {
      unawaited(_hitParcelAt(point, vm));
      return;
    }
    final i = _movingIndex;
    if (i != null && i < vm.draft.length) {
      _set(() => _movingIndex = null);
      vm.moveDraftPoint(i, point);
    } else {
      _movingIndex = null;
      vm.addDraftPoint(point);
    }
  }

  /// Moves the camera to the user's GPS position. [auto] is used when
  /// the page opens — it suppresses error toasts and returns false so
  /// the caller can fall back to fitting the parcels.
  Future<bool> _locate(MapViewModel vm, {bool auto = false}) async {
    if (mounted) _set(() => _locating = true);
    try {
      final pos = await vm.locate();
      if (pos == null) throw 'เปิด GPS แล้วอนุญาตตำแหน่ง';
      if (!mounted) return true;
      // ได้สิทธิ์แล้วเปิดจุดตำแหน่งตัวเองเสมอ — แม้ auto จะไม่บิน
      // กล้อง (fit ไปแล้ว/ผู้ใช้ลากเอง) ก็ต้องโชว์ dot ไม่งั้น
      // จุดตัวเองหายทั้งเซสชันทั้งที่ permission ผ่าน
      _set(() => _locationGranted = true);
      // race: ระหว่างรอ GPS ถ้า _fitParcels ทำกล้องไปแล้ว (โหลด
      // แปลงเสร็จ) หรือผู้ใช้ลากกล้องเอง auto-locate ห้ามแย่ง
      // กล้องกลับ — ไม่งั้นซูมกระโดดสลับมั่ว/วาปกลางลาก; ปุ่ม GPS
      // (auto=false) ยังชนะตามปกติเพราะเป็นคำสั่งผู้ใช้ตรงๆ
      if (auto && (_didFitCamera || _userMovedCamera)) return true;
      // auto (เข้าหน้า) หน้าแผนที่ทั้งหมดยึด "ใกล้เคียงผู้ใช้" —
      // z11 ระดับอำเภอ เห็นบริเวณ+แปลงรอบตัว / หน้าวัด z17 กว้าง
      // เดิม; ปุ่มโฟกัสที่ผู้ใช้กดเอง (auto=false) = z19 pinpoint
      final zoom = auto ? (widget.parcelBrowser ? 11.0 : 17.0) : 19.0;
      await _animate(
        CameraUpdate.newLatLngZoom(LatLng(pos.latitude, pos.longitude), zoom),
      );
      // pad ≈ ครึ่ง span ของซูมนั้น (360/2^z) — cull ครอบจอแน่ๆ
      _syncViewBox(vm, pos.longitude, pos.latitude, 360 / math.pow(2.0, zoom));
      return true;
    } catch (e) {
      if (mounted && !auto) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('$e'.replaceFirst('Exception: ', ''))),
        );
      }
      return false;
    } finally {
      if (mounted) _set(() => _locating = false);
    }
  }

  /// On page open: jump to the user's current position; if GPS /
  /// permission is unavailable, fit the camera around the parcels.
  /// ผู้ใช้ลากกล้องเองแล้วห้าม fit ทับ (กล้องวาปกลางลาก)
  Future<void> _initialLocate(MapViewModel vm) async {
    // มีกล้องที่จำไว้จากรอบก่อน → กลับจุดเดิมแทน auto-locate;
    // ยังยิง locate เงียบเพื่อขอสิทธิ์/เปิดจุดตำแหน่งตัวเองให้
    // ปุ่ม GPS ใช้ได้เหมือนเดิม (ไม่แย่งกล้องเพราะไม่ animate)
    final saved = _savedCamera;
    if (saved != null) {
      _didFitCamera = true;
      unawaited(
        vm.locate().then((pos) {
          if (pos != null && mounted) {
            _set(() => _locationGranted = true);
          }
        }),
      );
      _syncViewBox(vm, saved.lng, saved.lat, 360 / math.pow(2.0, saved.zoom));
      // initialCameraPosition ตั้งจุดเดิมไว้แล้ว — animate เบาๆ
      // กันเคส mount ก่อนโหลด saved ทัน (กล้องอยู่จุด fallback)
      await _animate(
        CameraUpdate.newCameraPosition(
          CameraPosition(
            target: LatLng(saved.lat, saved.lng),
            zoom: saved.zoom,
          ),
        ),
      );
      return;
    }
    if (!await _locate(vm, auto: true) && !_userMovedCamera) {
      _fitParcels(vm);
    }
  }

  /// เปิดแผนที่พร้อมแปลงเป้าหมาย (จากกิจกรรมแปลง) — บินไปกรอบแปลง
  /// นั้นแทน GPS ของตัวเอง แล้วเด้ง sheet ข้อมูลขึ้นมาทันที
  Future<void> _focusInitialParcel(MapViewModel vm) async {
    final p = widget.focusParcel!;
    if (p.points.length >= 2) {
      var s = p.points.first.latitude, n = s;
      var w = p.points.first.longitude, e = w;
      for (final x in p.points) {
        if (x.latitude < s) s = x.latitude;
        if (x.latitude > n) n = x.latitude;
        if (x.longitude < w) w = x.longitude;
        if (x.longitude > e) e = x.longitude;
      }
      // pad เล็กน้อยกันแปลงเล็กมาก zoom จนแตก
      const pad = 0.0005;
      await _animate(
        CameraUpdate.newLatLngBounds(
          LatLngBounds(
            southwest: LatLng(s - pad, w - pad),
            northeast: LatLng(n + pad, e + pad),
          ),
          60,
        ),
      );
    } else {
      final c =
          p.centerOverride ?? (p.points.isNotEmpty ? p.points.first : null);
      if (c != null) {
        await _animate(CameraUpdate.newLatLngZoom(_MapBodyState._ll(c), 17));
      }
    }
    if (mounted) {
      vm.selectParcel(p);
      _showParcelInfo(p, vm);
    }
  }

  /// จุดกลางของ focusParcel — ใช้เป็น initialCamera ตั้งแต่เฟรมแรก
  /// จะได้ไม่กระโดดจากตำแหน่ง GPS ไปแปลงทีหลัง
  ll.LatLng? get _focusCenter {
    final p = widget.focusParcel;
    if (p == null) return null;
    if (p.centerOverride != null) return p.centerOverride;
    if (p.points.isEmpty) return null;
    var s = p.points.first.latitude, n = s;
    var w = p.points.first.longitude, e = w;
    for (final x in p.points) {
      if (x.latitude < s) s = x.latitude;
      if (x.latitude > n) n = x.latitude;
      if (x.longitude < w) w = x.longitude;
      if (x.longitude > e) e = x.longitude;
    }
    return ll.LatLng((s + n) / 2, (w + e) / 2);
  }

  /// Reset the camera bearing to north (compass button).
  void _resetNorth() {
    _animate(
      CameraUpdate.newCameraPosition(
        CameraPosition(target: _camera.target, zoom: _camera.zoom),
      ),
    );
  }

  /// Map-type picker styled after the Google Maps layer sheet —
  /// thumbnail tiles with a gold ring on the selected one.
  void _pickMapType() {
    showModalBottomSheet<void>(
      context: context,
      backgroundColor: Colors.white,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
      ),
      builder: (sheetContext) => SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 10, 16, 24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Container(
                width: 36,
                height: 4,
                decoration: BoxDecoration(
                  color: Colors.black26,
                  borderRadius: BorderRadius.circular(2),
                ),
              ),
              const SizedBox(height: 16),
              const Text(
                'ประเภทแผนที่',
                style: TextStyle(fontSize: 17, fontWeight: FontWeight.bold),
              ),
              const SizedBox(height: 16),
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceEvenly,
                children: [
                  for (final e in _MapBodyState._mapTypes.entries)
                    MapTypeThumb(
                      label: e.key,
                      asset: _MapBodyState._mapTypeAssets[e.key]!,
                      selected: _mapType == e.value,
                      onTap: () {
                        _set(() => _mapType = e.value);
                        Navigator.of(sheetContext).pop();
                      },
                    ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }

  /// sheet คำอธิบายสีแปลง — polygon ทาสีตามสถานะจุดเสี่ยงแต่ไม่มี
  /// ที่ไหนบอกความหมาย; สีดึงจาก riskChipStyle ตัวเดียวกับ
  /// _parcelColors/chip ใน info sheet → เปลี่ยนสีที่เดียว legend ตาม
  void _openLegend() {
    // (swatch สี, icon, label) — ลำดับตามที่ผู้ใช้เจอบ่อยสุดก่อน
    final entries = <(Color, Color, IconData, String)>[
      // แผนที่แปลงทั้งหมด: สีตามประเภทอ้อยชุดเดียวกับหน้าพี่เลี้ยง (ขอบขาว)
      if (widget.parcelBrowser) ...[
        (plotFillForCane('ปลูก'), Colors.white, Iconsax.map_1, 'อ้อยปลูกใหม่'),
        (plotFillForCane('ตอ'), Colors.white, Iconsax.map_1, 'อ้อยตอ'),
        (plotFillForCane(null), Colors.white, Iconsax.map_1, 'อื่น ๆ'),
      ] else
        (
          AppColors.purple.withValues(alpha: 0.3),
          AppColors.purple,
          Iconsax.map_1,
          'แปลงที่บันทึกแล้ว',
        ),
      for (final (type, label) in [
        ('น้ำท่วม', 'จุดเสี่ยง — น้ำท่วม'),
        ('แห้งแล้ง', 'จุดเสี่ยง — แห้งแล้ง'),
        ('50-50', 'จุดเสี่ยง — น้ำท่วม/แห้งแล้ง 50-50'),
        ('อื่น', 'จุดเสี่ยง — ประเภทอื่น'),
      ])
        () {
          final (icon, bg, fg) = riskChipStyle(type);
          return (bg.withValues(alpha: 0.6), fg, icon, label);
        }(),
      if (!widget.parcelBrowser)
        (
          AppColors.gold.withValues(alpha: 0.3),
          AppColors.gold,
          Iconsax.edit_2,
          'ขอบที่กำลังวาด',
        ),
    ];
    showModalBottomSheet<void>(
      context: context,
      builder: (sheetContext) => SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 10, 16, 24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Container(
                width: 36,
                height: 4,
                decoration: BoxDecoration(
                  color: Colors.black26,
                  borderRadius: BorderRadius.circular(2),
                ),
              ),
              const SizedBox(height: 16),
              const Text(
                'ความหมายสีแปลง',
                style: TextStyle(fontSize: 17, fontWeight: FontWeight.bold),
              ),
              const SizedBox(height: 12),
              for (final (fill, stroke, icon, label) in entries)
                Padding(
                  padding: const EdgeInsets.symmetric(vertical: 6),
                  child: Row(
                    children: [
                      // swatch เหมือน polygon จริง — พื้นจาง + ขอบเข้ม
                      Container(
                        width: 28,
                        height: 20,
                        decoration: BoxDecoration(
                          color: fill,
                          border: Border.all(color: stroke, width: 2),
                          borderRadius: BorderRadius.circular(4),
                        ),
                      ),
                      const SizedBox(width: 10),
                      Icon(icon, size: 18, color: stroke),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Text(
                          label,
                          style: const TextStyle(fontSize: 16),
                        ),
                      ),
                    ],
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }

  /// ลดจุดขอบเฉพาะตอนวาด — เก็บจุดแรก/สุดท้ายไว้ให้วงปิด
  List<LatLng> _drawRing(List<ll.LatLng> pts, int budget) {
    if (pts.length <= budget) {
      return [for (final x in pts) _MapBodyState._ll(x)];
    }
    final step = (pts.length / budget).ceil();
    final out = <LatLng>[
      for (var i = 0; i < pts.length; i += step) _MapBodyState._ll(pts[i]),
    ];
    final last = _MapBodyState._ll(pts.last);
    if (out.last.latitude != last.latitude ||
        out.last.longitude != last.longitude) {
      out.add(last);
    }
    return out;
  }

  /// Saved-parcel polygon set — identical [renderableParcels] list
  /// instance หมายถึงข้อมูล/กรอบ/filter ไม่เปลี่ยน ใช้ชุดเดิมได้เลย
  /// (กัน allocate Polygon ใหม่หลายพันตัวทุก GPS fix)

  /// จุดขอบที่ใช้วาดเท่านั้น — ขอบจริงใน Parcel ไม่ถูกตัด
  /// ซูมใกล้และแปลงน้อยถึงให้ละเอียด ซูมออกส่งจุดน้อยลง
  /// กันเธรดแผนที่ค้างตอนเปิดหน้า
  int _pointBudget(int count) {
    final zoom = _camera.zoom;
    if (zoom >= 18) return count <= 8 ? 120 : 64;
    if (zoom >= 16) return count <= 15 ? 40 : 20;
    return count <= 40 ? 16 : 10;
  }

  /// วงกลมความคลาดเคลื่อน GPS รอบจุดตัวเอง
  Set<Circle> _accuracyCircle(MapViewModel vm) {
    if (kIsWeb || vm.userPos == null || vm.gpsAccuracy == null) {
      return const {};
    }
    return {
      Circle(
        circleId: const CircleId('me-acc'),
        center: _MapBodyState._ll(vm.userPos!),
        radius: vm.gpsAccuracy!.clamp(50.0, 500.0).toDouble(),
        fillColor: const Color(0xFF2979FF).withValues(alpha: 0.15),
        strokeColor: const Color(0xFF2979FF).withValues(alpha: 0.8),
        strokeWidth: 2,
      ),
    };
  }

  /// สีเดียวกับแปลงจริง — ว่างคือไม่เสียหาย (ม่วง) ที่เหลือตามชนิดจุดเสี่ยง
  (Color, Color) _overviewColors(String type) {
    if (type.isEmpty) {
      return (AppColors.purple.withValues(alpha: 0.3), AppColors.purple);
    }
    final (_, bg, fg) = riskChipStyle(type);
    return (bg.withValues(alpha: 0.6), fg);
  }

  /// ซูมต่ำกว่า 15 — รวมแปลงที่ชิดกันเป็นก้อนกดไม่ได้ แยกสีตามความเสียหาย
  Set<Polygon> _overviewPolygons(MapViewModel vm) {
    final src = vm.overviewParts;
    if (!identical(src, _overviewSrc)) {
      _overviewSrc = src;
      final ordered = [
        for (final part in src)
          if (part.type.isEmpty) part,
        for (final part in src)
          if (part.type.isNotEmpty) part,
      ];
      var n = 0;
      _overviewCache = {
        for (final part in ordered)
          for (final ring in part.rings)
            if (ring.length >= 3)
              () {
                final (fill, stroke) = _overviewColors(part.type);
                final id = n++;
                return Polygon(
                  polygonId: PolygonId('overview-$id'),
                  points: [
                    for (final p in ring) LatLng(p.latitude, p.longitude),
                  ],
                  fillColor: fill,
                  strokeColor: stroke,
                  strokeWidth: 3,
                  consumeTapEvents: false,
                );
              }(),
      };
    }
    if (vm.draft.length < 3) return _overviewCache;
    return {
      ..._overviewCache,
      Polygon(
        polygonId: const PolygonId('draft'),
        points: [for (final x in vm.draft) _MapBodyState._ll(x)],
        fillColor: AppColors.gold.withValues(alpha: 0.3),
        strokeColor: AppColors.gold,
        strokeWidth: 3,
      ),
    };
  }

  Set<Polygon> _polygons(MapViewModel vm) {
    // ข้อมูลในเครื่องวาดเป็นรูปช่องแล้ว — polygon เหลือเฉพาะร่าง แปลงที่เพิ่งบันทึก และแปลงที่เลือก
    if (vm.tileMode) {
      final src = vm.renderableParcels;
      final risks = !widget.parcelBrowser || vm.showRisk
          ? vm.riskTypes
          : const <String, String>{};
      final selectedId = vm.selectedParcel?.id;
      return {
        for (final p in src)
          () {
            final (fill, stroke) = _parcelColors(p, risks);
            final selected = p.id == selectedId;
            return Polygon(
              polygonId: PolygonId(p.id),
              points: [for (final x in p.points) _MapBodyState._ll(x)],
              fillColor: selected ? fill.withValues(alpha: 0.55) : fill,
              strokeColor: stroke,
              strokeWidth: selected ? 5 : 3,
              consumeTapEvents: widget.parcelBrowser,
              onTap: widget.parcelBrowser ? () => _showParcelInfo(p, vm) : null,
            );
          }(),
        if (vm.draft.length >= 3)
          Polygon(
            polygonId: const PolygonId('draft'),
            points: [for (final x in vm.draft) _MapBodyState._ll(x)],
            fillColor: AppColors.gold.withValues(alpha: 0.3),
            strokeColor: AppColors.gold,
            strokeWidth: 3,
          ),
      };
    }
    // ซูมต่ำกว่า 15 วาดรูปสรุปรวมก้อน — กดดูแปลงทีละใบได้เมื่อซูมถึง 15
    if (widget.parcelBrowser && _camera.zoom < _fullPolygonZoom) {
      return _overviewPolygons(vm);
    }
    final src = vm.renderableParcels;
    final risks = !widget.parcelBrowser || vm.showRisk
        ? vm.riskTypes
        : const <String, String>{};
    // rebuild เมื่อ list แปลงหรือสถานะจุดเสี่ยงเปลี่ยน
    if (!identical(src, _polySrc) || !identical(risks, _riskSrc)) {
      _polySrc = src;
      _riskSrc = risks;
      final budget = _pointBudget(src.length);
      _polyCache = {
        for (final p in src)
          () {
            final (fill, stroke) = _parcelColors(p, risks);
            return Polygon(
              polygonId: PolygonId(p.id),
              points: _drawRing(p.points, budget),
              fillColor: fill,
              strokeColor: stroke,
              strokeWidth: 3,
              // โหมดแผนที่แปลง — แตะแปลงเด้งข้อมูลขึ้นมา
              consumeTapEvents: widget.parcelBrowser,
              onTap: widget.parcelBrowser ? () => _showParcelInfo(p, vm) : null,
            );
          }(),
      };
    }
    // ไม่มีขอบที่กำลังวาด → คืน cache เดิมตรงๆ ไม่ copy Set พันตัว
    // ทุก build (ทุก GPS fix/notify) — ชุดเดิมทำให้ plugin diff ว่าง
    // ไม่ส่งอะไรข้าม platform channel เลย
    if (vm.draft.length < 3) return _polyCache;
    return {
      ..._polyCache,
      // ขอบที่กำลังวาด — ทองทั้งหมดตอนเดินวัด/ปักหมุด (ตัวเดียว ถูกมาก)
      Polygon(
        polygonId: const PolygonId('draft'),
        points: [for (final x in vm.draft) _MapBodyState._ll(x)],
        fillColor: AppColors.gold.withValues(alpha: 0.3),
        strokeColor: AppColors.gold,
        strokeWidth: 3,
      ),
    };
  }

  Future<void> _hitParcelAt(ll.LatLng point, MapViewModel vm) async {
    final hit = await vm.parcelAtPoint(point.latitude, point.longitude);
    if (!mounted || hit == null || hit.isDraft) return;
    vm.selectParcel(hit);
    _showParcelInfo(hit, vm);
  }

  /// แตะแปลง → sheet ข้อมูลจริงของแปลงนั้น — เปิดทันทีด้วยข้อมูลที่
  /// มีอยู่ แล้ว VM ดึง /plots/:id มาเติม meta (bulk payload ไม่ฝัง
  /// meta หนักๆ ทำให้ดาวน์โหลดเร็วขึ้นมาก) — UI อยู่ใน
  /// parcel_info_sheet.dart
  void _showParcelInfo(Parcel p, MapViewModel vm) {
    // กำลังมี route ทับอยู่ — JS click หลุดช่วง race ไม่ใช่เจตนาแตะ
    if (_routeCovered) return;
    // polygon onTap บน web เป็น JS click — ทะลุจากปุ่มลอยได้
    // (DOM event ถึง map div) กรองด้วยเวลา pointerdown ล่าสุด
    if (_uiTapRecent()) return;
    final dvm = vm.detailVmFor(sessionUser(context), p);
    showParcelInfoSheet(
      context,
      vm: dvm,
      onCovered: (covered) {
        if (mounted && covered != _infoSheetCovered) {
          _set(() => _infoSheetCovered = covered);
        }
      },
    ).whenComplete(() {
      // sheet ปิดแล้ว — โหลดสถานะจุดเสี่ยงใหม่ (อาจเพิ่งบันทึก)
      // เพื่อทาสี polygon ตามสถานะล่าสุด
      vm.refreshRiskTypes();
      // sheet ถูกปิดทิ้งตอนทับอยู่ — mount แผนที่กลับ
      if (mounted && _infoSheetCovered) {
        _set(() => _infoSheetCovered = false);
      }
      // vm เฉพาะแปลงสร้างใหม่ทุกครั้งที่แตะ — คืนเมื่อ flow จบ
      dvm.dispose();
      vm.clearSelectedParcel();
    });
  }

  /// popup เลือกปีการผลิต — เปิดจากปุ่มฟิลเตอร์ข้างช่องค้นหา
  /// ปุ่มฟิลเตอร์ — ชีตตัวกรองเดียวกับหน้ากิจกรรมแปลง
  /// (ปี/เขต/ประเภทอ้อย/สถานะปลูก/กลุ่มงาน multi-select)
  Future<void> _openYearFilter(MapViewModel vm) async {
    final r = await showPlotFilterSheet(
      context,
      yearOptions: vm.years,
      zoneOptions: vm.zoneOptions,
      caneTypeOptions: vm.caneTypeOptions,
      cutGroupOptions: vm.cutGroupOptions,
      maintainGroupOptions: vm.maintainGroupOptions,
      years: {...vm.filterYears},
      zones: {...vm.filterZones},
      caneTypes: {...vm.filterCaneTypes},
      planted: {...vm.filterPlanted},
      cutGroups: {...vm.filterCutGroups},
      maintainGroups: {...vm.filterMaintainGroups},
    );
    if (r != null) {
      vm.applyFilters(
        years: r.years,
        zones: r.zones,
        caneTypes: r.caneTypes,
        planted: r.planted,
        cutGroups: r.cutGroups,
        maintainGroups: r.maintainGroups,
      );
    }
  }

  /// อัปเดท _viewBox ของ vm ให้ตรงกล้องที่เพิ่งสั่งเอง —
  /// บน web onCameraIdle/getVisibleRegion หลัง programmatic move
  /// ไม่ทัน/ไม่ยิง → renderableParcels cull ด้วยกรอบเก่า polygon
  /// ในจอหายจนกว่าผู้ใช้จะ pan เอง; กรอบ pad กว้างกว่าจอนิดหน่อย
  /// (cull ต้องครอบของที่เห็น ไม่ต้องเป๊ะ — เกินกรอบ coverage
  /// loadViewport fetch เพิ่มเองอยู่แล้ว)
  void _syncViewBox(MapViewModel vm, double cx, double cy, double pad) {
    unawaited(vm.loadViewport(cx - pad, cy - pad, cx + pad, cy + pad));
  }

  /// กดค้นบนช่องค้นหา — เป็นพิกัด → บินไปจุดนั้น; ไม่ใช่ → ถาม
  /// backend ทั้งฐานข้อมูลก่อน (แปลงนอก viewport/ยังไม่ดาวน์โหลด
  /// ก็เจอ) แล้ว zoom ไปครอบผลลัพธ์; ออฟไลน์/ไม่เจอ fallback
  /// fit ของที่กรองอยู่ในเครื่องเหมือนเดิม
  void _fitRenderable(MapViewModel vm) {
    // กดค้น = เสร็จกับช่องค้นหา — ปิดคีย์บอร์ด + ซ่อน dropdown
    FocusScope.of(context).unfocus();
    vm.recordSearch(vm.searchQuery);
    if (vm.coordQuery != null) {
      _goToCoord(vm);
      return;
    }
    unawaited(_fitSearchResults(vm));
  }

  Future<void> _fitSearchResults(MapViewModel vm) async {
    final remote = await vm.searchRemote();
    await vm.prepareSearchFit();
    if (!mounted) return;
    if (remote.isNotEmpty) {
      // รวมจุดกลางแปลงด้วย — แปลงที่ยังไม่มี boundary ก็ fit ได้
      _fitPoints(vm, [
        for (final p in remote) ...p.points,
        for (final p in remote) p.center,
      ]);
      // เจอแปลงเดียวพอดี → เด้ง info sheet ให้เลย (flow เดียวกับ
      // ค้นพิกัดที่ตกในแปลง) — delay ให้พ้นหน้าต่าง _uiTapRecent
      if (remote.length == 1 && widget.parcelBrowser) {
        final hit = remote.first;
        Future.delayed(const Duration(milliseconds: 450), () {
          if (mounted) _showParcelInfo(hit, vm);
        });
      }
      return;
    }
    _fitPoints(vm, vm.searchFitPoints);
    if (vm.tileMode && vm.localSearchHits.length == 1 && widget.parcelBrowser) {
      final hit = vm.localSearchHits.first;
      vm.selectParcel(hit);
      Future.delayed(const Duration(milliseconds: 450), () {
        if (mounted) _showParcelInfo(hit, vm);
      });
    }
  }

  /// ค้นหาด้วยพิกัด — บินไปจุดที่พิมพ์; จุดตกในแปลงไหนเด้ง info
  /// sheet แปลงนั้นด้วย (โหมดแผนที่แปลงเท่านั้น) — delay ให้พ้น
  /// หน้าต่าง _uiTapRecent ที่กัน map-tap ทะลุจากปุ่มลอย
  void _goToCoord(MapViewModel vm) {
    final pt = vm.coordQuery;
    if (pt == null) return;
    FocusScope.of(context).unfocus();
    _animate(CameraUpdate.newLatLngZoom(LatLng(pt.latitude, pt.longitude), 17));
    unawaited(() async {
      final hit = await vm.parcelAtPoint(pt.latitude, pt.longitude);
      if (hit != null && widget.parcelBrowser && mounted) {
        vm.selectParcel(hit);
        Future.delayed(const Duration(milliseconds: 450), () {
          if (mounted) _showParcelInfo(hit, vm);
        });
      }
    }());
  }

  /// บรรทัดรองใน dropdown แนะนำ — ชาวไร่ • พื้นที่ (ไร่-งาน-วา)
  String _suggestionSub(Parcel p) {
    final farmer = (p.owner ?? p.meta?.farmerName ?? '').trim();
    return [if (farmer.isNotEmpty) farmer, p.areaThai].join('  •  ');
  }

  void _fitParcels(MapViewModel vm) =>
      _fitPoints(vm, [for (final p in vm.parcels) ...p.points]);

  /// หลังดาวน์โหลด — ยึดกล้องใกล้ตำแหน่งผู้ใช้เสมอ ไม่ fit ครอบ
  /// แปลงทั้งหมด (หลายพันแปลงทั่วประเทศทำซูมออกไกลจนมองไม่เห็น
  /// อะไร) — มีแปลงใกล้ก็ fit เฉพาะกลุ่มนั้น + จุดตัวเอง; ไม่มี
  /// GPS เลย fallback จุดกลางข้อมูลที่ซูมคงที่
  void _fitNearUser(MapViewModel vm) {
    _didFitCamera = true;
    final u = vm.userPos;
    if (u == null) {
      // ไม่มีตำแหน่ง — จุดกลางจาก center ของแปลง (ไม่เดินทุกจุดขอบ
      // ไม่งั้นหลักพันแปลงค้างเฟรมก่อนแผนที่จะวาด)
      final centers = [
        for (final p in vm.parcels)
          if (_sanePoint(p.center)) p.center,
      ];
      if (centers.isEmpty) return;
      var la = 0.0, lo = 0.0;
      for (final p in centers) {
        la += p.latitude;
        lo += p.longitude;
      }
      final cx = lo / centers.length, cy = la / centers.length;
      _animate(CameraUpdate.newLatLngZoom(LatLng(cy, cx), 10));
      _syncViewBox(vm, cx, cy, 0.5); // z10 ~0.35° span
      return;
    }
    // รัศมี ~0.15° ≈ 15 กม. — fit เฉพาะแปลงในบริเวณผู้ใช้
    const r = 0.15;
    final near = [
      for (final p in vm.parcels)
        if ((p.center.latitude - u.latitude).abs() < r &&
            (p.center.longitude - u.longitude).abs() < r)
          p.center,
      u, // รวมจุดตัวเองเสมอ — กรอบคุมตำแหน่งผู้ใช้เสมอ
    ];
    if (near.length <= 1) {
      // ไม่มีแปลงใกล้เลย — ซูมระดับอำเภอที่ตำแหน่งตัวเอง
      _animate(CameraUpdate.newLatLngZoom(LatLng(u.latitude, u.longitude), 11));
      _syncViewBox(vm, u.longitude, u.latitude, 0.25); // z11 ~0.18°
      return;
    }
    _fitPoints(vm, near);
  }

  /// จุดเสีย (พิกัดเกินช่วง lat/lng หรือ 0,0 จากข้อมูลที่ยังไม่ได้วัด)
  /// จุดเดียวพอทำให้ fit bounds พุ่งเป็นทั้งโลก — ตัดทิ้งก่อน
  static bool _sanePoint(ll.LatLng p) =>
      p.latitude.abs() <= 90 &&
      p.longitude.abs() <= 180 &&
      !(p.latitude == 0 && p.longitude == 0);

  void _fitPoints(MapViewModel vm, List<ll.LatLng> all) {
    final pts = [
      for (final p in all)
        if (_sanePoint(p)) p,
    ];
    if (pts.isEmpty) return;
    var south = pts.first.latitude, north = pts.first.latitude;
    var west = pts.first.longitude, east = pts.first.longitude;
    for (final p in pts) {
      if (p.latitude < south) south = p.latitude;
      if (p.latitude > north) north = p.latitude;
      if (p.longitude < west) west = p.longitude;
      if (p.longitude > east) east = p.longitude;
    }
    _didFitCamera = true;
    // cull ต้องเห็นกรอบที่กล้องจะไป — ไม่งั้น polygon ในจอถูกตัด
    // จนกว่า onCameraIdle จะมาอัปเดต (บน web อาจไม่มาเลย)
    final padW = (east - west) * 0.3 + 0.005;
    final padS = (north - south) * 0.3 + 0.005;
    unawaited(
      vm.loadViewport(west - padW, south - padS, east + padW, north + padS),
    );
    debugPrint(
      'fitParcels: w=$west e=$east s=$south n=$north '
      '(${pts.length}/${all.length} pts)',
    );
    if (kIsWeb) {
      // fitBounds ของ web plugin คำนวณซูมมั่วเมื่อ map เพิ่ง remount
      // (canvas ยังไม่ layout — เจอตอนปิดหน้าดาวน์โหลดรอบ 2)
      // เลยคำนวณ zoom จาก span เองแล้ว panTo+zoom ตรงๆ — เสถียรกว่า
      final span = math.max(north - south, east - west);
      final zoom = (math.log(360 / (span * 1.3)) / math.ln2).clamp(4.0, 16.0);
      _animate(
        CameraUpdate.newLatLngZoom(
          LatLng((south + north) / 2, (west + east) / 2),
          zoom,
        ),
      );
      return;
    }
    _animate(
      CameraUpdate.newLatLngBounds(
        LatLngBounds(
          southwest: LatLng(south, west),
          northeast: LatLng(north, east),
        ),
        60,
      ),
    );
  }

  /// getVisibleRegion แบบกัน throw — platform call อาจพังตอน map
  /// ถูกทำลาย/ยังไม่ layout เสร็จ (เจอบน web) → คืน null ข้ามรอบนี้
  Future<LatLngBounds?> _safeVisibleRegion() async {
    try {
      return await _controller?.getVisibleRegion();
    } catch (_) {
      return null;
    }
  }
}
