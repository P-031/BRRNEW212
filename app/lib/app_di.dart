/// Dependency-injection glue — จุดเดียวของแอปที่ wire Provider deps
/// เข้า ViewModel: VM ทุกตัวรับเฉพาะ typed dependency (ApiClient/
/// service/VM อื่น) ผ่าน constructor เท่านั้น ไม่เห็น BuildContext
/// (MVVM เคร่งครัด — VM testable โดยไม่ต้องมี widget tree)
///
/// View เรียก helper พวกนี้ตอนสร้าง VM — ไม่ต้องถือ type ชั้น data
/// (ApiClient/Service) เองเลย
library;

import 'package:flutter/widgets.dart';
import 'package:provider/provider.dart';

import 'package:brr/core/services/api_client.dart';
import 'package:brr/features/auth/models/user_profile.dart';
import 'package:brr/features/auth/viewmodels/auth_viewmodel.dart';
import 'package:brr/features/home/viewmodels/home_viewmodel.dart';
import 'package:brr/features/all_areas_map/data/area_map_service.dart';
import 'package:brr/features/all_areas_map/viewmodels/all_areas_map_viewmodel.dart';
import 'package:brr/features/map/data/location_service.dart';
import 'package:brr/features/map/data/parcel_service.dart';
import 'package:brr/features/map/models/parcel.dart';
import 'package:brr/features/map/viewmodels/deleted_plots_viewmodel.dart';
import 'package:brr/features/map/viewmodels/drafts_viewmodel.dart';
import 'package:brr/features/map/viewmodels/failed_edits_viewmodel.dart';
import 'package:brr/features/map/viewmodels/map_viewmodel.dart';
import 'package:brr/features/plot_activities/viewmodels/plot_activities_viewmodel.dart';
import 'package:brr/features/menu/viewmodels/menu_viewmodel.dart';
import 'package:brr/features/notifications/viewmodels/notifications_viewmodel.dart';
import 'package:brr/features/parcel_status/viewmodels/parcel_status_viewmodel.dart';

/// session user ปัจจุบัน — view ใช้เติม dep `user` ของ
/// ParcelDetailViewModel (recordedBy/recordedByRole ตอนบันทึก)
UserProfile? sessionUser(BuildContext context) =>
    context.read<AuthViewModel>().user;

HomeViewModel createHomeViewModel(BuildContext context) =>
    HomeViewModel(context.read<AuthViewModel>());

MenuViewModel createMenuViewModel(BuildContext context) =>
    MenuViewModel(context.read<AuthViewModel>(), context.read<ApiClient>());

AllAreasMapViewModel createAllAreasMapViewModel(BuildContext context) =>
    AllAreasMapViewModel(AreaMapService(), LocationService());

MapViewModel createMapViewModel(
  BuildContext context, {
  ParcelService? service,
  LocationService? location,
  bool canDrawManually = true,
  List<Parcel>? initialParcels,
  Set<String?>? yearAllowlist,
  bool initialCoverageComplete = false,
}) => MapViewModel(
  api: context.read<ApiClient>(),
  service: service,
  location: location,
  canDrawManually: canDrawManually,
  initialParcels: initialParcels,
  yearAllowlist: yearAllowlist,
  initialCoverageComplete: initialCoverageComplete,
);

DraftsViewModel createDraftsViewModel(BuildContext context) =>
    DraftsViewModel.forApi(context.read<ApiClient>());

DeletedPlotsViewModel createDeletedPlotsViewModel(BuildContext context) =>
    DeletedPlotsViewModel.forApi(context.read<ApiClient>());

FailedEditsViewModel createFailedEditsViewModel(BuildContext context) =>
    FailedEditsViewModel.forApi(context.read<ApiClient>());

NotificationsViewModel createNotificationsViewModel(BuildContext context) =>
    NotificationsViewModel.forApi(context.read<ApiClient>());

PlotActivitiesViewModel createPlotActivitiesViewModel(BuildContext context) =>
    PlotActivitiesViewModel.forApi(context.read<ApiClient>());

ParcelStatusViewModel createParcelStatusViewModel(BuildContext context) =>
    ParcelStatusViewModel.forApi(context.read<ApiClient>());
