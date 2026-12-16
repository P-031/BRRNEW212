import 'package:flutter/material.dart';
import 'package:iconsax/iconsax.dart';
import 'package:google_maps_flutter/google_maps_flutter.dart';
import 'package:latlong2/latlong.dart' as ll;
import 'package:provider/provider.dart';

import 'package:brr/app_di.dart';
import 'package:brr/core/services/app_route_observer.dart';
import 'package:brr/core/theme/app_theme.dart';
import 'package:brr/core/utils/fuzzy_search.dart';
import 'package:brr/core/widgets/result_dialog.dart';
import 'package:brr/core/widgets/skeleton.dart';
import 'package:brr/features/map/models/parcel.dart';
import 'package:brr/features/map/models/parcel_meta.dart';
import 'package:brr/features/map/widgets/map_mount.dart';
import 'package:brr/features/map/widgets/parcel_outline.dart';
import 'package:brr/features/map/viewmodels/plot_download_viewmodel.dart';
import 'package:brr/features/map/views/map_view.dart';
import 'package:brr/features/map/views/plot_download_view.dart';
import 'package:brr/features/map/views/web_map_kick_stub.dart'
    if (dart.library.js_interop) 'package:brr/features/map/views/web_map_kick_web.dart';
import 'package:brr/features/plot_activities/models/plot_list_item.dart';
import 'package:brr/features/plot_activities/viewmodels/plot_activities_viewmodel.dart';

part 'plot_activities_filters.dart';
part 'plot_activities_interactions.dart';
part 'plot_activities_widgets.dart';

/// กิจกรรมแปลง — หน้าค้นหา: ตัวกรองสองคอลัมน์ + แผนที่ย่อ + การ์ดแปลง
class PlotActivitiesView extends StatelessWidget {
  const PlotActivitiesView({super.key});

  @override
  Widget build(BuildContext context) => ChangeNotifierProvider(
    // DI ผ่าน app_di — VM ไม่เห็น BuildContext
    create: createPlotActivitiesViewModel,
    child: const _Body(),
  );
}

class _Body extends StatefulWidget {
  const _Body();

  @override
  State<_Body> createState() => _BodyState();
}

class _BodyState extends State<_Body> with RouteAware {
  GoogleMapController? _mapCtrl;
  final _listCtrl = ScrollController();
  final _searchCtrl = TextEditingController();
  final _searchFocus = FocusNode();
  List<PlotListItem>? _fittedItems;
  String? _lastFocusedId;
  final _mapType = MapType.satellite;
  bool _downloading = false;

  /// แผนที่ย่อสร้างหลัง transition จบ — สร้างระหว่างหน้าเลื่อน
  /// ทำให้กดเข้าหน้านี้แล้วเฟรมค้าง
  bool _mapReady = false;
  VoidCallback? _cancelMapMount;

  /// setState ผ่าน method ธรรมดา — part files เรียก setState ตรงๆ
  /// ไม่ได้ (protected member ข้าม extension boundary)
  void _rebuild(VoidCallback fn) => setState(fn);

  /// Route อื่น (sheet/dialog/หน้า push) กำลังทับ mini-map — ตัด
  /// pointer-events ของ platform view เพื่อ DOM event ไม่ทะลุลง
  /// map div (web: ลาก sheet แล้วแผนที่เลื่อนตาม)
  bool _routeCovered = false;

  @override
  void initState() {
    super.initState();
    // rebuild ให้ปุ่ม × โผล่ตอนโฟกัสช่องค้น (แม้ยังไม่พิมพ์)
    _searchFocus.addListener(() => setState(() {}));
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final route = ModalRoute.of(context);
    if (route != null) appRouteObserver.subscribe(this, route);
    _cancelMapMount ??= mountMapAfterTransition(context, () {
      if (mounted) setState(() => _mapReady = true);
    });
  }

  @override
  void didPushNext() {
    _routeCovered = true;
    setMapPointerEvents(false);
  }

  @override
  void didPopNext() {
    _routeCovered = false;
    setMapPointerEvents(true);
  }

  @override
  void dispose() {
    appRouteObserver.unsubscribe(this);
    _cancelMapMount?.call();
    if (_routeCovered) setMapPointerEvents(true);
    _listCtrl.dispose();
    _searchCtrl.dispose();
    _searchFocus.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final vm = context.watch<PlotActivitiesViewModel>();
    _maybeFit(vm);
    _maybeFocusSelected(vm);
    final kb = MediaQuery.viewInsetsOf(context).bottom;
    return Scaffold(
      backgroundColor: Colors.white,
      appBar: AppBar(
        backgroundColor: Colors.white,
        surfaceTintColor: Colors.white,
        foregroundColor: Colors.black87,
        elevation: 0.4,
        title: const Text(
          'ค้นหา',
          style: TextStyle(
            fontSize: 18,
            fontWeight: FontWeight.w600,
            color: Colors.black87,
          ),
        ),
        actions: [
          IconButton(
            tooltip: 'ดาวน์โหลดข้อมูลแปลง',
            onPressed: _downloading ? null : () => _openDownload(vm),
            icon: _downloading
                ? const SizedBox(
                    width: 18,
                    height: 18,
                    child: CircularProgressIndicator(strokeWidth: 2),
                  )
                : const Icon(Iconsax.import, color: Colors.black87),
          ),
        ],
      ),
      body: LayoutBuilder(
        builder: (context, constraints) {
          // เหลือที่ให้การ์ดอย่างน้อย ~40% ของจอ แผนที่ย่อหดก่อน
          final listMin = constraints.maxHeight * 0.42;
          var mapH = kb > 0 ? 0.0 : 120.0;
          if (constraints.maxHeight - mapH - listMin < 160) {
            mapH = (constraints.maxHeight - listMin - 160).clamp(0.0, 120.0);
          }
          return Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              _filterPanel(vm),
              Padding(
                padding: const EdgeInsets.fromLTRB(12, 4, 12, 0),
                child: TextField(
                  controller: _searchCtrl,
                  focusNode: _searchFocus,
                  textAlign: TextAlign.start,
                  onChanged: (v) {
                    vm.setSearch(v);
                    setState(() {});
                  },
                  onSubmitted: (_) => vm.submitSearch(),
                  textInputAction: TextInputAction.search,
                  style: const TextStyle(fontSize: 16, color: Colors.black87),
                  decoration: InputDecoration(
                    hintText: 'ค้นหาจาก ชื่อ, รหัสพื้นที่ รหัสชาวไร่',
                    hintStyle: const TextStyle(
                      fontSize: 16,
                      color: Colors.black87,
                    ),
                    prefixIcon: _searchCtrl.text.isEmpty
                        ? null
                        : IconButton(
                            onPressed: () {
                              _searchCtrl.clear();
                              vm.setSearch('');
                              vm.submitSearch();
                              FocusScope.of(context).unfocus();
                            },
                            icon: const Icon(
                              Icons.close,
                              color: Colors.black87,
                            ),
                          ),
                    suffixIcon: IconButton(
                      onPressed: vm.submitSearch,
                      icon: const Icon(
                        Iconsax.search_normal_1,
                        color: Colors.black87,
                      ),
                    ),
                    filled: true,
                    fillColor: Colors.grey.shade200,
                    contentPadding: const EdgeInsets.symmetric(
                      horizontal: 12,
                      vertical: 12,
                    ),
                    border: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(24),
                      borderSide: const BorderSide(color: Color(0xFFBDBDBD)),
                    ),
                    enabledBorder: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(24),
                      borderSide: const BorderSide(color: Color(0xFFBDBDBD)),
                    ),
                  ),
                ),
              ),
              Padding(
                padding: const EdgeInsets.fromLTRB(0, 8, 0, 0),
                child: FilledButton(
                  onPressed: () => _openFullMap(vm),
                  style: FilledButton.styleFrom(
                    backgroundColor: AppColors.green,
                    padding: const EdgeInsets.symmetric(vertical: 12),
                    shape: const RoundedRectangleBorder(),
                  ),
                  child: Text(
                    'แสดงผลบนแผนที่ จำนวน [${vm.total}] รายการ',
                    style: const TextStyle(
                      fontSize: 16,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ),
              ),
              SizedBox(
                height: mapH,
                child: Stack(
                  children: [
                    if (_mapReady)
                      GoogleMap(
                        initialCameraPosition: const CameraPosition(
                          target: LatLng(15.2, 103.1),
                          zoom: 10,
                        ),
                        // แผนที่ถนน — ภาพดาวเทียมพื้นที่ไร่อ้อยเขียวล้วน
                        // ดูเหมือนพื้นสีเขียวเปล่าๆ ไม่ใช่แผนที่
                        mapType: _mapType,
                        markers: _miniMarkers(vm),
                        // polygon แปลงที่วัดจริง — เห็นขอบแปลงตอนซูม
                        // แปลงที่เลือกเขียวหนา แปลงอื่นเส้นบางจางๆ
                        polygons: {
                          for (final p in vm.items)
                            if (p.points.length >= 3)
                              Polygon(
                                polygonId: PolygonId(p.id),
                                points: [
                                  for (final pt in p.points)
                                    LatLng(pt.latitude, pt.longitude),
                                ],
                                strokeColor: vm.selectedId == p.id
                                    ? AppColors.gold
                                    : const Color(0x66FFFFFF),
                                strokeWidth: vm.selectedId == p.id ? 3 : 1,
                                fillColor: vm.selectedId == p.id
                                    ? AppColors.gold.withValues(alpha: 0.3)
                                    : const Color(0x22FFFFFF),
                              ),
                        },
                        // เลื่อนดู + ซูม + หมุนได้ตามปกติ — บน web wheel
                        // ไม่ซูม (cooperative) ต้อง Ctrl+wheel กัน scroll
                        // หน้า list แล้วแผนที่โดนซูมตาม
                        // คีย์บอร์ดเด้ง → แผนที่เหลือแถบบาง ปิด gesture
                        // กันแตะ/ลากเผลอตอนพิมพ์ค้น (tap ทะลุไม่ให้แกว่งแผนที่)
                        scrollGesturesEnabled: kb <= 0,
                        zoomGesturesEnabled: kb <= 0,
                        webGestureHandling: WebGestureHandling.cooperative,
                        rotateGesturesEnabled: kb <= 0,
                        tiltGesturesEnabled: false,
                        myLocationButtonEnabled: false,
                        zoomControlsEnabled: false,
                        compassEnabled: false,
                        mapToolbarEnabled: false,
                        onMapCreated: (c) {
                          _mapCtrl = c;
                          _fittedItems = null;
                          _maybeFit(vm);
                          // remount ตอนถูก route อื่นทับ — element ใหม่
                          // เริ่ม pointer-events:auto ต้องปิดคืน
                          if (_routeCovered) setMapPointerEvents(false);
                        },
                      )
                    else
                      const ColoredBox(color: Color(0xFFE0E0E0)),
                  ],
                ),
              ),
              Expanded(child: _listBody(vm)),
            ],
          );
        },
      ),
    );
  }

  Widget _listBody(PlotActivitiesViewModel vm) {
    // skeleton เฉพาะตอนยังไม่มีของโชว์ — ถ้า SWR cache เติม items
    // แล้วให้เห็น list เก่าระหว่าง fetch สด (loading ทับ cache ทิ้ง
    // ทำ SWR ไม่เคยแสดงผลเลย)
    if (vm.loading && vm.items.isEmpty) {
      // skeleton รูปการ์ดจริง — thumb ซ้าย + ข้อความ + ปุ่ม
      // เลือกขวา ตำแหน่งเดียวกับ _PlotCard
      return SkeletonPulse(
        child: ListView.builder(
          padding: const EdgeInsets.fromLTRB(12, 12, 12, 24),
          itemCount: 4,
          itemBuilder: (_, _) => const _PlotCardSkeleton(),
        ),
      );
    }
    if (vm.items.isEmpty) {
      if (vm.error != null) {
        return _ErrorState(message: vm.error!, onRetry: vm.refresh);
      }
      return const Center(
        child: Text('ไม่พบแปลงตามเงื่อนไข', style: TextStyle(fontSize: 16)),
      );
    }
    // แปลงที่เลือกขึ้นการ์ดแรกของ list — เรียงเฉพาะชั้นแสดงผล
    // (ไม่ยุ่งลำดับ items จริงที่ backend ใช้ cursor แบ่งหน้า)
    final selIdx = vm.selectedId == null
        ? -1
        : vm.items.indexWhere((p) => p.id == vm.selectedId);
    int displayIndex(int i) {
      if (selIdx <= 0) return i;
      if (i == 0) return selIdx;
      return i <= selIdx ? i - 1 : i;
    }

    return RefreshIndicator(
      onRefresh: vm.refresh,
      child: ListView.builder(
        controller: _listCtrl,
        physics: const AlwaysScrollableScrollPhysics(),
        padding: const EdgeInsets.fromLTRB(12, 12, 12, 24),
        itemCount: vm.items.length + 1,
        itemBuilder: (ctx, i) {
          if (i == vm.items.length) {
            if (vm.loadingMore) {
              return const Padding(
                padding: EdgeInsets.all(16),
                child: Center(child: CircularProgressIndicator()),
              );
            }
            if (!vm.hasMore) {
              return Padding(
                padding: const EdgeInsets.all(16),
                child: Center(
                  child: Text(
                    'แสดงครบ ${vm.items.length} แปลงแล้ว',
                    style: const TextStyle(color: Colors.black45, fontSize: 14),
                  ),
                ),
              );
            }
            return Padding(
              padding: const EdgeInsets.symmetric(vertical: 10),
              child: SizedBox(
                width: double.infinity,
                child: FilledButton.icon(
                  onPressed: vm.loadMore,
                  icon: const Icon(Iconsax.arrow_down, size: 24),
                  label: const Text(
                    'โหลดเพิ่ม',
                    style: TextStyle(fontSize: 17, fontWeight: FontWeight.w700),
                  ),
                  style: FilledButton.styleFrom(
                    backgroundColor: AppColors.green,
                    padding: const EdgeInsets.symmetric(vertical: 14),
                  ),
                ),
              ),
            );
          }
          final item = vm.items[displayIndex(i)];
          return _PlotCard(
            item: item,
            showRoot: vm.showRoots,
            selected: vm.selectedId == item.id,
            onSelect: () => _openParcelMap(item, vm),
            onTap: () {
              // แตะการ์ดเดิมซ้ำก็ซูมใหม่ — reset guard ก่อน select
              _lastFocusedId = null;
              vm.select(item.id);
            },
          );
        },
      ),
    );
  }
}
