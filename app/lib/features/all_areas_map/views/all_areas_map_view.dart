import 'dart:async';

import 'package:flutter/material.dart';
import 'package:google_maps_flutter/google_maps_flutter.dart';
import 'package:provider/provider.dart';

import 'package:brr/features/all_areas_map/models/area_map_model.dart';
import 'package:brr/features/all_areas_map/utils/polygon_helper.dart';
import 'package:brr/features/all_areas_map/viewmodels/all_areas_map_viewmodel.dart';
import 'package:brr/features/all_areas_map/widgets/area_detail_sheet.dart';
import 'package:brr/features/all_areas_map/widgets/area_filter_bar.dart';
import 'package:brr/features/all_areas_map/widgets/map_legend_card.dart';
import 'package:brr/features/map/widgets/plot_tile_provider.dart';

const _areaTilesId = TileOverlayId('area-tiles');

class AllAreasMapView extends StatefulWidget {
  const AllAreasMapView({super.key});

  @override
  State<AllAreasMapView> createState() => _AllAreasMapViewState();
}

class _AllAreasMapViewState extends State<AllAreasMapView> {
  GoogleMapController? _map;
  AllAreasMapViewModel? _vm;
  int _seenCamera = 0;
  int _tileRevisionSeen = -1;
  double _zoom = 11;
  LatLng? _target;

  /// ช่องแผนที่แปลงทั้งหมด วาดจาก SQLite ผ่าน ViewModel
  late final PlotTileProvider _tiles = PlotTileProvider(
    (x, y, zoom) async => _vm?.loadTile(x, y, zoom),
  );

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final vm = context.read<AllAreasMapViewModel>();
    if (!identical(vm, _vm)) {
      _vm?.removeListener(_onVm);
      _vm = vm;
      _vm!.addListener(_onVm);
    }
  }

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      context.read<AllAreasMapViewModel>().loadInitial();
    });
  }

  @override
  void dispose() {
    _vm?.removeListener(_onVm);
    _map?.dispose();
    super.dispose();
  }

  void _onVm() {
    _syncTiles();
    final move = _vm?.cameraMove;
    if (move == null || move.token == _seenCamera) return;
    _seenCamera = move.token;
    _applyCamera(move);
  }

  /// ข้อมูล/ตัวกรองเปลี่ยน — ให้แผนที่ขอช่องใหม่ (ตามแบบ plot-tiles ของแผนที่หลัก)
  void _syncTiles() {
    final vm = _vm;
    if (vm == null || vm.tileRevision == _tileRevisionSeen) return;
    _tileRevisionSeen = vm.tileRevision;
    final map = _map;
    if (map == null) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || _map == null) return;
      unawaited(map.clearTileCache(_areaTilesId).catchError((_) {}));
    });
  }

  Future<void> _applyCamera(MapCameraMove move) async {
    final map = _map;
    if (map == null) return;
    if (move.fit.isNotEmpty) {
      final box = boundsOf(move.fit);
      if (box == null) return;
      if (box.south == box.north && box.west == box.east) {
        await map.animateCamera(
          CameraUpdate.newLatLngZoom(LatLng(box.south, box.west), 16),
        );
        return;
      }
      final bounds = CameraUpdate.newLatLngBounds(
        LatLngBounds(
          southwest: LatLng(box.south, box.west),
          northeast: LatLng(box.north, box.east),
        ),
        48,
      );
      try {
        await map.animateCamera(bounds);
      } catch (_) {
        await Future<void>.delayed(const Duration(milliseconds: 300));
        if (_map == null) return;
        try {
          await _map!.animateCamera(bounds);
        } catch (_) {}
      }
      return;
    }
    final center = move.center;
    if (center == null) return;
    await map.animateCamera(
      CameraUpdate.newLatLngZoom(
        LatLng(center.lat, center.lng),
        move.zoom ?? 14,
      ),
    );
  }

  MapType _mapType(String value) => switch (value) {
    'satellite' => MapType.satellite,
    'normal' => MapType.normal,
    _ => MapType.hybrid,
  };

  Color _fill(AreaMapModel area) => switch (areaFill(area)) {
    AreaFill.planted => Colors.green.withValues(alpha: 0.5),
    AreaFill.ratoon => Colors.yellow.withValues(alpha: 0.5),
    AreaFill.special => Colors.red.withValues(alpha: 0.5),
    AreaFill.other => const Color(0xFF424242).withValues(alpha: 0.5),
  };

  Set<Polygon> _polygons(AllAreasMapViewModel vm) {
    return {
      for (var i = 0; i < vm.zoneRings.length; i++)
        Polygon(
          polygonId: PolygonId('zone-$i'),
          points: [
            for (final point in vm.zoneRings[i]) LatLng(point.lat, point.lng),
          ],
          fillColor: const Color(0xFF424242).withValues(alpha: 0.18),
          strokeColor: Colors.white,
          strokeWidth: 1,
          zIndex: 0,
        ),
      // แปลงอื่นวาดเป็นช่องแผนที่แล้ว — เหลือ Polygon ชิ้นเดียวไว้ไฮไลต์แปลงที่เลือก
      if (vm.selected case final area? when area.points.length >= 3)
        Polygon(
          polygonId: PolygonId('selected-${area.id}'),
          points: [
            for (final point in area.points) LatLng(point.lat, point.lng),
          ],
          fillColor: _fill(area),
          strokeColor: Colors.white,
          strokeWidth: 4,
          zIndex: 2,
        ),
    };
  }

  Set<Marker> _markers(AllAreasMapViewModel vm) {
    final here = vm.myLocation;
    if (here == null) return const {};
    return {
      Marker(
        markerId: const MarkerId('me'),
        position: LatLng(here.lat, here.lng),
      ),
    };
  }

  @override
  Widget build(BuildContext context) {
    final vm = context.watch<AllAreasMapViewModel>();
    return Scaffold(
      backgroundColor: Colors.white,
      body: Column(
        children: [
          SafeArea(
            bottom: false,
            child: Row(
              children: [
                IconButton(
                  onPressed: () => Navigator.of(context).pop(),
                  icon: const Icon(Icons.arrow_back, color: Colors.black),
                ),
                const Expanded(
                  child: Text(
                    'แผนที่แปลงทั้งหมด',
                    style: TextStyle(
                      fontSize: 18,
                      fontWeight: FontWeight.w700,
                      color: Colors.black,
                    ),
                  ),
                ),
              ],
            ),
          ),
          AreaFilterBar(vm: vm),
          Container(
            width: double.infinity,
            color: const Color(0xFF1B7A3A),
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
            child: Text(
              vm.countLabel,
              style: const TextStyle(
                fontSize: 16,
                fontWeight: FontWeight.w700,
                color: Colors.white,
              ),
            ),
          ),
          Expanded(
            child: Stack(
              children: [
                GoogleMap(
                  initialCameraPosition: const CameraPosition(
                    target: LatLng(15.15, 103.2),
                    zoom: 11,
                  ),
                  mapType: _mapType(vm.mapType),
                  polygons: _polygons(vm),
                  tileOverlays: {
                    TileOverlay(
                      tileOverlayId: _areaTilesId,
                      tileProvider: _tiles,
                      fadeIn: false,
                      tileSize: 256,
                      zIndex: 1,
                    ),
                  },
                  markers: _markers(vm),
                  myLocationButtonEnabled: false,
                  zoomControlsEnabled: false,
                  tiltGesturesEnabled: false,
                  onMapCreated: (controller) {
                    _map = controller;
                    final move = vm.cameraMove;
                    if (move != null) {
                      _seenCamera = move.token;
                      _applyCamera(move);
                    }
                    _tileRevisionSeen = vm.tileRevision;
                  },
                  onCameraMove: (position) {
                    _zoom = position.zoom;
                    _target = position.target;
                  },
                  onCameraIdle: () {
                    final target = _target;
                    if (target != null) {
                      vm.setFocus(target.latitude, target.longitude);
                    }
                  },
                  onTap: (point) =>
                      vm.tapAt(point.latitude, point.longitude, _zoom),
                ),
                Positioned(
                  right: 12,
                  top: 12,
                  child: Column(
                    children: [
                      _MapButton(
                        icon: Icons.layers,
                        tooltip: 'ประเภทแผนที่',
                        onTap: vm.cycleMapType,
                      ),
                      const SizedBox(height: 8),
                      _MapButton(
                        icon: Icons.my_location,
                        tooltip: 'ตำแหน่งของฉัน',
                        onTap: vm.locateMe,
                      ),
                      const SizedBox(height: 8),
                      _MapButton(
                        icon: Icons.refresh,
                        tooltip: 'โหลดแปลงล่าสุด',
                        onTap: vm.refresh,
                      ),
                      const SizedBox(height: 8),
                      _MapButton(
                        icon: Icons.info_outline,
                        tooltip: 'คำอธิบายสี',
                        onTap: vm.toggleLegend,
                      ),
                    ],
                  ),
                ),
                if (vm.legendOpen)
                  const Positioned(
                    left: 12,
                    bottom: 16,
                    child: MapLegendCard(),
                  ),
                if (vm.syncing)
                  Positioned(
                    top: 0,
                    left: 0,
                    right: 0,
                    child: LinearProgressIndicator(
                      value: vm.syncProgress,
                      minHeight: 3,
                    ),
                  ),
                if (vm.loading || (vm.syncing && !vm.hasData))
                  const ColoredBox(
                    color: Color(0x66FFFFFF),
                    child: Center(child: CircularProgressIndicator()),
                  ),
                if (vm.notice != null && !vm.loading)
                  Positioned(
                    left: 12,
                    right: 72,
                    top: 12,
                    child: Material(
                      color: Colors.grey.shade200,
                      borderRadius: BorderRadius.circular(10),
                      child: Padding(
                        padding: const EdgeInsets.fromLTRB(12, 8, 4, 8),
                        child: Row(
                          children: [
                            Expanded(
                              child: Text(
                                vm.notice!,
                                style: const TextStyle(
                                  fontSize: 15,
                                  fontWeight: FontWeight.w600,
                                  color: Colors.black,
                                ),
                              ),
                            ),
                            IconButton(
                              onPressed: vm.clearNotice,
                              icon: const Icon(
                                Icons.close,
                                color: Colors.black87,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
                if (vm.error != null &&
                    !vm.loading &&
                    !vm.syncing &&
                    !vm.hasData)
                  Center(
                    child: Material(
                      color: Colors.grey.shade200,
                      borderRadius: BorderRadius.circular(12),
                      child: Padding(
                        padding: const EdgeInsets.all(16),
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Text(
                              vm.error!,
                              textAlign: TextAlign.center,
                              style: const TextStyle(
                                fontSize: 16,
                                fontWeight: FontWeight.w600,
                                color: Colors.black,
                              ),
                            ),
                            const SizedBox(height: 10),
                            FilledButton(
                              onPressed: vm.retry,
                              child: const Text(
                                'ลองใหม่',
                                style: TextStyle(
                                  fontSize: 16,
                                  fontWeight: FontWeight.w700,
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
                if (vm.selectedId != null)
                  Positioned(
                    left: 0,
                    right: 0,
                    bottom: 0,
                    child: AreaDetailSheet(vm: vm),
                  ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _MapButton extends StatelessWidget {
  const _MapButton({
    required this.icon,
    required this.tooltip,
    required this.onTap,
  });

  final IconData icon;
  final String tooltip;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Material(
      color: Colors.white,
      elevation: 2,
      shape: const CircleBorder(),
      child: IconButton(
        tooltip: tooltip,
        onPressed: onTap,
        icon: Icon(icon, color: Colors.black87),
      ),
    );
  }
}
