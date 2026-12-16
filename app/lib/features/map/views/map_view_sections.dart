part of 'map_view.dart';

/// overlay ลอยบนแผนที่ใน build — แยกเป็น builder ย่อยเพราะ
/// build เดิมยาว ~600 บรรทัดอ่านยาก; เงื่อนไข if ยังอยู่
/// ใน build ให้เห็นลำดับ layer ของ stack ชัดเจนเหมือนเดิม
extension _MapViewSections on _MapBodyState {
  Widget _viewportErrorBar(MapViewModel vm) => Positioned(
    top: MediaQuery.of(context).padding.top + 68,
    left: 16,
    right: 16,
    child: _viewportErrorBody(vm),
  );

  Widget _viewportErrorBody(MapViewModel vm) => _guardTap(
    GestureDetector(
      onTap: vm.retryViewport,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
        decoration: BoxDecoration(
          color: const Color(0xFFFFF3E0),
          borderRadius: BorderRadius.circular(12),
          border: Border.all(color: const Color(0xFFE65100)),
        ),
        child: const Row(
          children: [
            Icon(Iconsax.warning_2, size: 22, color: Color(0xFFE65100)),
            SizedBox(width: 8),
            Expanded(
              child: Text(
                'โหลดแปลงบริเวณนี้ไม่สำเร็จ — แตะเพื่อลองใหม่',
                style: TextStyle(
                  fontSize: 16,
                  fontWeight: FontWeight.w700,
                  color: Color(0xFFE65100),
                ),
              ),
            ),
            Icon(Icons.autorenew, size: 22, color: Color(0xFFE65100)),
          ],
        ),
      ),
    ),
  );

  /// สถานะบนแถบแผนที่แปลง — รวมก้อนตอนซูมออก บอกเมื่อซูมใกล้แล้วแสดงไม่ครบ
  String _browserStatus(MapViewModel vm) {
    if (vm.tileMode) {
      if (vm.loadingViewport && vm.matchedPlotCount == 0) {
        return 'กำลังแสดงแปลงแต่ละแปลง';
      }
      return 'พบ ${vm.matchedPlotCount} แปลง';
    }
    final close = _camera.zoom >= _fullPolygonZoom;
    if (!close) {
      if (vm.overviewLoading) return 'กำลังรวมแปลง';
      if (vm.overviewCount == null) return 'กำลังนับแปลง';
      return 'พบ ${vm.overviewCount} แปลง';
    }
    final shown = vm.shownPlotCount;
    final matched = vm.matchedPlotCount;
    if (matched > shown) {
      return 'แสดง $shown จาก $matched แปลง ซูมเข้าอีกเพื่อเห็นที่เหลือ';
    }
    if (vm.frameHidesRest) {
      return 'แสดง $shown แปลงในกรอบนี้ ซูมเข้าอีกเพื่อเห็นที่เหลือ';
    }
    if (matched > 0 || shown > 0) {
      return 'พบ ${matched > shown ? matched : shown} แปลง';
    }
    return 'กำลังแสดงแปลงแต่ละแปลง';
  }

  /// แถบบนแผนที่แปลง — จำนวนแปลงกับปุ่มกรอง กดแล้วเปิดชีตตัวกรอง
  Widget _browserPanel(MapViewModel vm) {
    final showSync = vm.localMode && vm.localUpdatedLabel != null;
    final showError = vm.viewportError != null && !vm.loadingViewport;
    final filters = vm.activeFilterCount;
    return Positioned(
      top: MediaQuery.of(context).padding.top + 76,
      left: 12,
      right: 12,
      child: _guardTap(
        Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Material(
              color: Colors.white,
              elevation: 3,
              borderRadius: BorderRadius.circular(16),
              child: Padding(
                padding: const EdgeInsets.fromLTRB(12, 10, 12, 8),
                child: Column(
                  children: [
                    Row(
                      children: [
                        Expanded(
                          child: Text(
                            _browserStatus(vm),
                            style: const TextStyle(
                              fontSize: 16,
                              fontWeight: FontWeight.w700,
                              color: Colors.black87,
                              height: 1.35,
                            ),
                          ),
                        ),
                        const SizedBox(width: 8),
                        FilledButton.icon(
                          onPressed: () => _openYearFilter(vm),
                          icon: const Icon(Iconsax.setting_4, size: 22),
                          label: Text(filters == 0 ? 'กรอง' : 'กรอง $filters'),
                          style: FilledButton.styleFrom(
                            backgroundColor: AppColors.green,
                            foregroundColor: Colors.white,
                            // theme ทั้งแอปตั้ง minimumSize กว้างไม่จำกัด
                            // ถ้าไม่ทับ คำว่า "พบ N แปลง" ถูกบีบเหลือทีละตัว
                            minimumSize: const Size(0, 48),
                            tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                            textStyle: const TextStyle(
                              fontSize: 16,
                              fontWeight: FontWeight.w700,
                            ),
                            padding: const EdgeInsets.symmetric(
                              horizontal: 14,
                              vertical: 10,
                            ),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 4),
                    Row(
                      children: [
                        Expanded(
                          child: _checkLine(
                            vm.tileMode
                                ? 'แสดงรูท'
                                : 'แสดงรูท ${vm.rootLabelCount}',
                            vm.showRoots,
                            vm.toggleShowRoots,
                          ),
                        ),
                        Expanded(
                          child: _checkLine(
                            'แสดงจุดเสี่ยง (${vm.riskCount})',
                            vm.showRisk,
                            vm.toggleShowRisk,
                          ),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
            ),
            if (showSync) ...[const SizedBox(height: 8), _syncStatusBody(vm)],
            if (showError) ...[
              const SizedBox(height: 8),
              _viewportErrorBody(vm),
            ],
          ],
        ),
      ),
    );
  }

  Widget _checkLine(String label, bool value, VoidCallback onTap) {
    return InkWell(
      onTap: onTap,
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 2),
        child: Row(
          children: [
            SizedBox(
              width: 28,
              height: 28,
              child: Checkbox(
                value: value,
                activeColor: AppColors.green,
                onChanged: (_) => onTap(),
              ),
            ),
            Expanded(
              child: Text(
                label,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(
                  fontSize: 15,
                  fontWeight: FontWeight.w500,
                  color: Colors.black87,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  /// บอกให้ซูมเข้าก่อนกดดูแปลง — ไม่โชว์เลขซูม
  Widget _zoomChip() {
    return Positioned(
      left: 12,
      bottom: 28,
      child: IgnorePointer(
        child: ValueListenableBuilder<double>(
          valueListenable: _zoomLabel,
          builder: (context, zoom, _) {
            final hint =
                context.read<MapViewModel>().tileMode ||
                    zoom >= _fullPolygonZoom
                ? 'กดแปลงเพื่อดูข้อมูล'
                : 'ซูมเข้าเพื่อกดดูแปลง';
            return Container(
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
              decoration: BoxDecoration(
                color: const Color(0xE61C1C1E),
                borderRadius: BorderRadius.circular(12),
              ),
              child: Text(
                hint,
                style: const TextStyle(
                  fontSize: 15,
                  height: 1.35,
                  fontWeight: FontWeight.w500,
                  color: Colors.white,
                ),
              ),
            );
          },
        ),
      ),
    );
  }

  Widget _syncStatusChip(MapViewModel vm) {
    return Positioned(
      top:
          MediaQuery.of(context).padding.top +
          (vm.viewportError != null ? 124 : 68),
      left: 16,
      child: _syncStatusBody(vm),
    );
  }

  Widget _syncStatusBody(MapViewModel vm) {
    final stale = vm.localStale;
    final expired = vm.localExpired;
    final color = stale ? const Color(0xFFE65100) : Colors.black87;
    return _guardTap(
      GestureDetector(
        onTap: () => _openDownload(vm),
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
          decoration: BoxDecoration(
            color: stale ? const Color(0xFFFFF3E0) : Colors.white,
            borderRadius: BorderRadius.circular(20),
            border: Border.all(color: stale ? color : Colors.black12),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(
                stale ? Icons.warning_amber_rounded : Icons.cloud_done,
                size: 22,
                color: color,
              ),
              const SizedBox(width: 6),
              Flexible(
                child: Text(
                  expired
                      ? 'ข้อมูลครบ 7 วัน อัปเดตล่าสุด ${vm.localUpdatedLabel}'
                      : stale
                      ? 'ใกล้ครบกำหนดอัปเดต ${vm.localUpdatedLabel}'
                      : 'อัปเดตล่าสุด ${vm.localUpdatedLabel}',
                  style: TextStyle(
                    fontSize: 15,
                    fontWeight: FontWeight.w700,
                    color: color,
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _backButton() => Positioned(
    top: MediaQuery.of(context).padding.top + 12,
    left: 16,
    child: _guardTap(
      GestureDetector(
        // กำลังค้นหาอยู่ → back ครั้งแรกออกจากช่องค้นหาก่อน
        // (ปิดคีย์บอร์ด+dropdown) กดอีกทีค่อยออกจากหน้า
        onTap: () {
          if (_searchFocus.hasFocus) {
            _searchFocus.unfocus();
          } else {
            Navigator.of(context).pop();
          }
        },
        child: const MapButton(icon: Iconsax.arrow_left, loading: false),
      ),
    ),
  );

  Widget _searchBar(MapViewModel vm) => Positioned(
    top: MediaQuery.of(context).padding.top + 12,
    // 16 (margin) + 64 (ปุ่มกลับ MapButton) + 10 (ช่องห่าง) —
    // ให้ห่างเท่ากับ SizedBox(10) ก่อนปุ่มฟิลเตอร์ด้านขวา
    left: 90,
    right: 16,
    child: _guardTap(
      Row(
        children: [
          Expanded(
            child: Container(
              height: 56,
              padding: const EdgeInsets.symmetric(horizontal: 14),
              decoration: BoxDecoration(
                color: Colors.white,
                borderRadius: BorderRadius.circular(28),
                boxShadow: const [
                  BoxShadow(color: Colors.black26, blurRadius: 6),
                ],
              ),
              child: Row(
                children: [
                  // แตะแว่นขยาย = ค้นหา/zoom ผลลัพธ์
                  // เหมือนกดค้นบนคีย์บอร์ด
                  GestureDetector(
                    onTap: () => _fitRenderable(vm),
                    behavior: HitTestBehavior.opaque,
                    child: const Padding(
                      padding: EdgeInsets.all(6),
                      child: Icon(
                        Iconsax.search_normal,
                        size: 24,
                        color: AppColors.green,
                      ),
                    ),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: TextField(
                      controller: _searchCtrl,
                      focusNode: _searchFocus,
                      style: const TextStyle(fontSize: 16),
                      onChanged: (q) {
                        _searchDebounce?.cancel();
                        _searchDebounce = Timer(
                          const Duration(milliseconds: 300),
                          () => context.read<MapViewModel>().setSearchQuery(q),
                        );
                      },
                      // กดค้น = zoom ไปกรอบผลลัพธ์
                      onSubmitted: (_) => _fitRenderable(vm),
                      // web/desktop: default onTapOutside จะ unfocus
                      // ทันทีที่คลิกนอกช่อง — คลิกรายการแนะนำก็นับเป็น
                      // "นอก" → dropdown (ผูก hasFocus) หุบก่อนคลิก
                      // ถึง เลยเลือกไม่ได้ — ปิดไว้ unfocus คุมเองอยู่
                      // แล้ว (แตะ/ลากแผนที่, กดค้น, back, เลือกรายการ)
                      onTapOutside: (_) {},
                      textInputAction: TextInputAction.search,
                      decoration: const InputDecoration(
                        hintText: 'ค้นหาแปลง / ชาวไร่ / รูท',
                        hintStyle: TextStyle(
                          fontSize: 15,
                          color: Colors.black38,
                        ),
                        border: InputBorder.none,
                        enabledBorder: InputBorder.none,
                        focusedBorder: InputBorder.none,
                        isDense: true,
                        contentPadding: EdgeInsets.zero,
                      ),
                    ),
                  ),
                  // × โผล่ตอนมีข้อความหรือโฟกัสอยู่ — กดแล้วล้าง
                  // + หุบคีย์บอร์ดกลับปกติ (ช่องว่างแต่คีย์บอร์ด
                  // เด้งก็กดหุบได้เหมือนช่องค้นหน้ากิจกรรมแปลง)
                  if (vm.searchQuery.isNotEmpty || _searchFocus.hasFocus)
                    GestureDetector(
                      onTap: () {
                        _searchCtrl.clear();
                        vm.setSearchQuery('');
                        _searchFocus.unfocus();
                      },
                      behavior: HitTestBehavior.opaque,
                      child: const Padding(
                        padding: EdgeInsets.all(6),
                        child: Icon(
                          Icons.close,
                          size: 30,
                          color: Colors.black87,
                        ),
                      ),
                    ),
                ],
              ),
            ),
          ),
          // แผนที่แปลงใช้ปุ่ม "กรอง" บนแถบจำนวนแล้ว — ไม่ซ้ำปุ่มนี้
          if (!widget.parcelBrowser && vm.years.isNotEmpty) ...[
            const SizedBox(width: 10),
            GestureDetector(
              onTap: () => _openYearFilter(vm),
              child: Stack(
                clipBehavior: Clip.none,
                children: [
                  const MapButton(icon: Iconsax.setting_4, loading: false),
                  if (vm.activeFilterCount > 0)
                    Positioned(
                      top: -2,
                      right: -2,
                      child: Container(
                        width: 14,
                        height: 14,
                        decoration: BoxDecoration(
                          color: AppColors.gold,
                          shape: BoxShape.circle,
                          border: Border.all(color: Colors.white, width: 2),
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
  );

  Widget _controlButtons(MapViewModel vm) => Positioned(
    right: 16,
    // วางเหนือแถบล่างเสมอ +14 — _barHeight วัดจริงทุกเฟรม
    // ครอบทุกสถานะ (panel เด้ง/กำลังวัด/ฟอร์ม) ปุ่มลอยห่างตามแถบ
    bottom: widget.parcelBrowser ? 16 : _barHeight + 14,
    // PointerInterceptor ครอบทีละปุ่ม ไม่ครอบทั้งคอลัมน์ —
    // ช่องว่างระหว่างปุ่มยังกดแผนที่ได้ปกติ ไม่กลายเป็น dead zone
    child: Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        // เข็มทิศสไตล์ Google Maps — โผล่เฉพาะตอน
        // แผนที่ถูกหมุน เข็มแดงชี้เหนือจริงตาม bearing
        if (_camera.bearing.abs() > 0.5)
          _guardTap(
            GestureDetector(
              onTap: _resetNorth,
              child: CompassButton(bearing: _camera.bearing),
            ),
          ),
        if (_camera.bearing.abs() > 0.5) const SizedBox(height: 10),
        // emulator หมุนล้อเมาส์ / Ctrl+ลาก ไม่ถึงแผนที่เมื่อมีแถบตัวกรองทับ
        // ปุ่มนี้สั่งกล้องตรงๆ ทั้งซูมเข้าและซูมออก
        _guardTap(
          Material(
            color: Colors.white,
            elevation: 3,
            borderRadius: BorderRadius.circular(32),
            clipBehavior: Clip.antiAlias,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                InkWell(
                  onTap: () => _animate(CameraUpdate.zoomBy(1)),
                  child: const SizedBox(
                    width: 64,
                    height: 52,
                    child: Icon(Icons.add, color: AppColors.green, size: 32),
                  ),
                ),
                const Divider(height: 1, thickness: 1, color: Colors.black12),
                InkWell(
                  onTap: () => _animate(CameraUpdate.zoomBy(-1)),
                  child: const SizedBox(
                    width: 64,
                    height: 52,
                    child: Icon(Icons.remove, color: AppColors.green, size: 32),
                  ),
                ),
              ],
            ),
          ),
        ),
        const SizedBox(height: 10),
        _guardTap(
          GestureDetector(
            onTap: _locating ? null : () => _locate(vm),
            child: MapButton(icon: Iconsax.gps, loading: _locating),
          ),
        ),
        const SizedBox(height: 10),
        _guardTap(
          GestureDetector(
            onTap: _pickMapType,
            child: const MapButton(icon: Iconsax.layer, loading: false),
          ),
        ),
        const SizedBox(height: 10),
        // ดาวน์โหลดแปลง — เฉพาะโหมดแผนที่แปลง
        if (widget.parcelBrowser) ...[
          _guardTap(
            GestureDetector(
              onTap: () => _openDownload(vm),
              child: const MapButton(icon: Iconsax.import, loading: false),
            ),
          ),
          const SizedBox(height: 10),
        ],
        // ร่างในเครื่อง — เฉพาะโหมดวัด และเฉพาะตอนมีร่างจริง
        if (!widget.parcelBrowser && vm.parcels.any((p) => p.isDraft)) ...[
          _guardTap(
            GestureDetector(
              onTap: () => _openDrafts(vm),
              child: const MapButton(
                icon: Iconsax.document_text,
                loading: false,
              ),
            ),
          ),
          const SizedBox(height: 10),
        ],
        // คำอธิบายสีแปลง — ล่างสุดของคอลัมน์ขวา เดิมอยู่แถวช่องค้นหา
        _guardTap(
          GestureDetector(
            onTap: _openLegend,
            child: const MapButton(
              icon: Iconsax.warning_2,
              loading: false,
              iconSize: 36,
            ),
          ),
        ),
      ],
    ),
  );

  Widget _searchSuggestions(MapViewModel vm) => Positioned(
    top: MediaQuery.of(context).padding.top + 74,
    left: 28,
    right: 28,
    child: _guardTap(
      Container(
        decoration: BoxDecoration(
          color: Colors.white,
          borderRadius: BorderRadius.circular(14),
          boxShadow: const [BoxShadow(color: Colors.black26, blurRadius: 8)],
        ),
        child: ClipRRect(
          borderRadius: BorderRadius.circular(14),
          // โชว์ ~5 แถวพอดีจอ ที่เหลือเลื่อนดูใน list
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxHeight: 305),
            // ช่องค้นหาว่าง = ประวัติค้นล่าสุด; มีคำค้น = พิกัด
            // tile (ถ้า parse ได้) + แปลงที่ match
            child: vm.searchQuery.isEmpty
                ? _searchHistoryList(vm)
                : Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      // พิมพ์เป็นพิกัด lat,lng — tile พิเศษบนสุดบินไป
                      // จุดนั้น (+ เด้งแปลงที่ครอบจุด ถ้ามี)
                      if (vm.coordQuery != null) _coordSuggestion(vm),
                      // กำลังถาม backend — ผู้ใช้รู้ว่ายังค้นต่อ
                      // แม้ของในเครื่องไม่เจอเลย
                      if (vm.remoteSearching)
                        const Padding(
                          padding: EdgeInsets.symmetric(
                            horizontal: 14,
                            vertical: 10,
                          ),
                          child: Row(
                            children: [
                              SizedBox(
                                width: 14,
                                height: 14,
                                child: CircularProgressIndicator(
                                  strokeWidth: 2,
                                  color: AppColors.green,
                                ),
                              ),
                              SizedBox(width: 10),
                              Text(
                                'กำลังค้นจากเซิร์ฟเวอร์…',
                                style: TextStyle(
                                  fontSize: 13,
                                  color: Colors.black45,
                                ),
                              ),
                            ],
                          ),
                        ),
                      // ค้นเสร็จทั้งในเครื่อง+server แล้วไม่เจอ —
                      // บอกชัดแทนหุบเงียบ เดิม dropdown หายเฉยๆ เหมือน
                      // ไม่ได้ค้น ผู้ใช้พิมพ์ซ้ำไม่รู้ว่าไม่มีจริง
                      if (vm.searchSuggestions.isEmpty &&
                          vm.coordQuery == null &&
                          !vm.remoteSearching)
                        Padding(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 14,
                            vertical: 14,
                          ),
                          child: Row(
                            children: [
                              const Icon(
                                Iconsax.search_status,
                                size: 24,
                                color: Colors.black87,
                              ),
                              const SizedBox(width: 10),
                              Expanded(
                                child: Text(
                                  'ไม่พบแปลงที่ตรงกับ "${vm.searchQuery}"',
                                  maxLines: 2,
                                  overflow: TextOverflow.ellipsis,
                                  style: const TextStyle(
                                    fontSize: 16,
                                    fontWeight: FontWeight.w700,
                                    color: Colors.black87,
                                  ),
                                ),
                              ),
                            ],
                          ),
                        ),
                      Flexible(
                        child: ListView.separated(
                          padding: EdgeInsets.zero,
                          shrinkWrap: true,
                          itemCount: vm.searchSuggestions.length,
                          separatorBuilder: (_, _) =>
                              const Divider(height: 1, color: Colors.black12),
                          itemBuilder: (context, i) {
                            // จับ parcel ตอน build — ดึง live ตอนกด
                            // เสี่ยง index เพี้ยนถ้าผล remote มาแทรก
                            // ระหว่าง render กับ tap
                            final p = vm.searchSuggestions[i];
                            return InkWell(
                              onTap: () {
                                // เลือกแล้วใส่ชื่อแปลงลงช่องค้นหา
                                // (กรอง polygon เหลือแปลงนี้) +
                                // ปิดคีย์บอร์ด → dropdown ซ่อน +
                                // zoom ไปแปลงที่เลือก
                                // ผลจาก backend อาจยังไม่อยู่ใน
                                // _parcels — adopt ให้วาด/แตะได้ก่อน
                                vm.adoptSearchResult(p);
                                // ตั้ง .value ทั้งก้อน ล้าง composing
                                // ของ IME — เซ็ต .text อย่างเดียวคีย์บอร์ด
                                // ไทยจะส่งคำที่พิมพ์ค้างกลับมาทับตอนหลุด
                                // โฟกัส ช่องกลับเป็น "ดาว" แทนชื่อที่เลือก
                                _searchCtrl.value = TextEditingValue(
                                  text: p.name,
                                  selection: TextSelection.collapsed(
                                    offset: p.name.length,
                                  ),
                                );
                                vm.setSearchQuery(p.name);
                                vm.recordSearch(p.name);
                                FocusScope.of(context).unfocus();
                                _fitPoints(vm, p.points);
                                // เลือกแปลงเดียวเป๊ะ → เด้ง info sheet
                                // เลย (flow เดียวกับกดพิกัด) — delay
                                // พ้นหน้าต่าง _uiTapRecent
                                if (widget.parcelBrowser) {
                                  Future.delayed(
                                    const Duration(milliseconds: 450),
                                    () {
                                      if (mounted) _showParcelInfo(p, vm);
                                    },
                                  );
                                }
                              },
                              child: Padding(
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 14,
                                  vertical: 12,
                                ),
                                child: Row(
                                  children: [
                                    const Icon(
                                      Iconsax.location,
                                      size: 20,
                                      color: AppColors.green,
                                    ),
                                    const SizedBox(width: 10),
                                    Expanded(
                                      child: Column(
                                        crossAxisAlignment:
                                            CrossAxisAlignment.start,
                                        children: [
                                          Text(
                                            p.name,
                                            maxLines: 1,
                                            overflow: TextOverflow.ellipsis,
                                            style: const TextStyle(
                                              fontSize: 16,
                                              fontWeight: FontWeight.w600,
                                            ),
                                          ),
                                          const SizedBox(height: 2),
                                          Text(
                                            _suggestionSub(p),
                                            maxLines: 1,
                                            overflow: TextOverflow.ellipsis,
                                            style: const TextStyle(
                                              fontSize: 13,
                                              color: Colors.black54,
                                            ),
                                          ),
                                        ],
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                            );
                          },
                        ),
                      ),
                    ],
                  ),
          ),
        ),
      ),
    ),
  );

  /// ประวัติค้นหาล่าสุด — โชว์แทน suggestion ตอนช่องค้นหาว่าง;
  /// แตะ = ใส่คำลงช่องให้กรองต่อ, × ขวาสุด = ลบออกจากประวัติ
  Widget _searchHistoryList(MapViewModel vm) => ListView.separated(
    padding: EdgeInsets.zero,
    shrinkWrap: true,
    itemCount: vm.searchHistory.length,
    separatorBuilder: (_, _) => const Divider(height: 1, color: Colors.black12),
    itemBuilder: (context, i) {
      final q = vm.searchHistory[i];
      return InkWell(
        onTap: () {
          // .value ทั้งก้อน — เหตุผลเดียวกับ suggestion ข้างบน
          // (IME ไทยทับคำที่เลือกตอนหลุดโฟกัส)
          _searchCtrl.value = TextEditingValue(
            text: q,
            selection: TextSelection.collapsed(offset: q.length),
          );
          vm.setSearchQuery(q);
        },
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
          child: Row(
            children: [
              const Icon(Iconsax.clock, size: 20, color: Colors.black38),
              const SizedBox(width: 10),
              Expanded(
                child: Text(
                  q,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(fontSize: 16),
                ),
              ),
              GestureDetector(
                onTap: () => vm.removeSearchHistoryItem(q),
                behavior: HitTestBehavior.opaque,
                child: const Padding(
                  padding: EdgeInsets.all(4),
                  child: Icon(Icons.close, size: 22, color: Colors.black54),
                ),
              ),
            ],
          ),
        ),
      );
    },
  );

  /// tile "ไปยังพิกัด …" บนสุดของ dropdown เมื่อพิมพ์เป็นพิกัด —
  /// แตะ = บินไปจุดนั้น (แปลงที่ครอบจุดเด้ง info ใน _goToCoord)
  Widget _coordSuggestion(MapViewModel vm) {
    final pt = vm.coordQuery!;
    final hit = vm.parcelAt(pt);
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        InkWell(
          onTap: () => _goToCoord(vm),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
            child: Row(
              children: [
                const Icon(Iconsax.gps, size: 20, color: AppColors.gold),
                const SizedBox(width: 10),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        'ไปยังพิกัด ${pt.latitude.toStringAsFixed(5)}, '
                        '${pt.longitude.toStringAsFixed(5)}',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                          fontSize: 16,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                      const SizedBox(height: 2),
                      Text(
                        hit != null
                            ? 'อยู่ในแปลง ${hit.name}'
                            : vm.tileMode
                            ? 'แตะเพื่อดูแปลงที่จุดนี้'
                            : 'ไม่อยู่ในแปลงใด',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                          fontSize: 13,
                          color: Colors.black54,
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
        if (vm.searchSuggestions.isNotEmpty)
          const Divider(height: 1, color: Colors.black12),
      ],
    );
  }

  Widget _savingOverlay() => Positioned.fill(
    // กัน tap ทะลุถึงแผนที่ด้วย — overlay นี้มีหน้าที่บล็อก input
    child: _guardTap(
      Container(
        color: Colors.black38,
        child: const Center(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              CircularProgressIndicator(color: Colors.white),
              SizedBox(height: 12),
              Text(
                'กำลังบันทึกแปลง...',
                style: TextStyle(color: Colors.white, fontSize: 16),
              ),
            ],
          ),
        ),
      ),
    ),
  );
}
