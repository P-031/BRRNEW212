import 'package:brr/core/widgets/app_image.dart';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:iconsax/iconsax.dart';

import 'package:brr/core/utils/thai_date.dart';
import 'package:brr/core/theme/app_theme.dart';
import 'package:brr/core/widgets/brr_app_bar.dart';
import 'package:brr/core/widgets/result_dialog.dart';
import 'package:brr/core/widgets/server_image.dart';
import 'package:brr/core/widgets/skeleton.dart';
import 'package:brr/features/map/models/activity_draft.dart';
import 'package:brr/features/map/models/parcel_meta.dart';
import 'package:brr/features/map/models/plot_detail.dart';
import 'package:brr/features/map/viewmodels/parcel_detail_viewmodel.dart';
import 'package:brr/features/map/views/parcel_edit_views.dart';
import 'package:brr/features/map/widgets/satellite_thumb.dart';

/// หน้ารายละเอียดแปลงเต็มจอ (ตาม ref แอปจริง) — เปิดจากปุ่ม "เพิ่มเติม"
/// ใน info sheet — section cards: ข้อมูลแปลง / การปลูก / ชาวไร่ /
/// นักส่งเสริม / สถานที่ / รูท & ลำดับ / ข้อมูลกลุ่ม / เพิ่มเติม
class ParcelDetailView extends StatelessWidget {
  const ParcelDetailView({super.key, required this.vm});

  /// VM เดียวกับ info sheet — detail future แชร์กันและ PATCH จาก
  /// หน้าในเมนู ⋮ จะ notify ให้หน้านี้โหลดข้อมูลใหม่อัตโนมัติ
  final ParcelDetailViewModel vm;

  static String? _str(dynamic v) {
    final s = '$v';
    return (v == null || s.isEmpty) ? null : s;
  }

  /// ค่าตัวเลขล้วนเติมหน่วยท้าย (ไร่/ตัน) — ค่าว่างคืน null
  static String? _withUnit(dynamic v, String unit) {
    final s = _str(v);
    return s == null ? null : '$s $unit';
  }

  /// วันปลูกอ่าน meta.plantedAt (มีใน schema แล้ว)
  /// ไม่มีค่าจึงใช้ createdAt ของ record
  static DateTime? _plantedDate(ParcelMeta meta, PlotDetail? detail) {
    for (final k in ['plantedAt', 'plantDate', 'plantedDate']) {
      final d = DateTime.tryParse('${meta[k]}');
      if (d != null) return d;
    }
    return detail?.createdAt;
  }

  static String _fmtDate(DateTime d) => formatThaiDate(d);

  @override
  Widget build(BuildContext context) {
    final p = vm.parcel;
    return Scaffold(
      backgroundColor: const Color(0xFFF4F4F4),
      appBar: brrAppBar(
        'รายละเอียด',
        actions: [
          ListenableBuilder(
            listenable: vm,
            builder: (context, _) => vm.canEdit
                ? IconButton(
                    onPressed: () => _openMenu(context),
                    icon: const Icon(Icons.more_vert, size: 36),
                  )
                : const SizedBox.shrink(),
          ),
        ],
      ),
      body: ListenableBuilder(
        listenable: vm,
        builder: (context, _) => FutureBuilder<PlotDetail?>(
          future: vm.detail,
          builder: (context, snap) {
            if (snap.connectionState != ConnectionState.done && !p.isDraft) {
              // skeleton เลียนหน้าจริง — บล็อกรูปถ่าย + การ์ด
              // section (หัวข้อ + แถว label:value)
              return const _DetailSkeleton();
            }
            final detail = snap.data;
            final meta = detail?.meta ?? p.meta ?? const ParcelMeta();
            final farmer = detail?.farmer;
            final landNo = p.landNo;
            final plotCode = p.plotCode;
            final variety = detail?.variety ?? meta.caneVariety ?? p.variety;
            final planted = _plantedDate(meta, detail);
            final ageDays = planted == null
                ? null
                : DateTime.now().difference(planted).inDays;
            final areaText = detail?.area?.label ?? p.areaThai;
            final grade = meta.grade;
            final status = p.isDraft
                ? 'แปลงร่าง (ยังไม่บันทึก)'
                : _str(p.status) ?? detail?.status;
            final caneGroup = meta.caneGroup;
            // รูปถ่ายแปลงจาก backend — schema ยังไม่มี ลองหลาย key
            // เผื่ออนาคต; ไม่มี → placeholder กล้อง
            final photoUrl = detail?.photoUrl ?? meta.photoUrl;

            // meta ที่ยังไม่ได้โชว์ใน section ไหน — รวมไว้ท้ายหน้า
            final misc = <(String, String?)>[
              ('โครงการ', meta.project),
              ('แปลงก่อนหน้า', meta.prevPlotNo),
              ('กรรมสิทธิ์', meta.ownership),
              ('ภูมิประเทศ', meta.terrain),
              ('พื้นที่สูญเสีย', meta.hasLoss),
              ('สูญเสีย', _withUnit(meta.lossRai, 'ไร่')),
              ('ผลผลิตเป้าหมาย', _withUnit(meta.targetYield, 'ตัน')),
              ('หมายเหตุ', meta.note),
            ].where((r) => r.$2 != null).toList();

            return ListView(
              padding: const EdgeInsets.fromLTRB(12, 12, 12, 32),
              children: [
                // รูปถ่ายแปลง — backend ก่อน; ไม่มี → รูปล่าสุดจาก
                // กิจกรรมที่บันทึกในเครื่อง; ไม่มีอีก → ภาพดาวเทียม
                // ของแปลง (cache ลงเครื่องอยู่แล้ว) → placeholder
                Container(
                  decoration: BoxDecoration(
                    color: Colors.white,
                    borderRadius: BorderRadius.circular(14),
                  ),
                  padding: const EdgeInsets.all(10),
                  child: ClipRRect(
                    borderRadius: BorderRadius.circular(10),
                    child: photoUrl != null
                        // /uploads ต้องมี base URL + Bearer — ServerImage จัดการ
                        ? ServerImage(
                            photoUrl,
                            load: vm.loadServerImage,
                            height: 170,
                            width: double.infinity,
                            fit: BoxFit.cover,
                            cacheWidth: 800,
                            errorBuilder: (_) => _photoPlaceholder(),
                          )
                        : FutureBuilder<List<ActivityDraft>>(
                            future: vm.activityDrafts(),
                            builder: (context, s) {
                              String? local;
                              for (final a in s.data ?? const []) {
                                if (a.photos.isNotEmpty) {
                                  local = a.photos.first;
                                  break;
                                }
                              }
                              if (local != null) {
                                return appFileImage(
                                  local,
                                  height: 170,
                                  width: double.infinity,
                                  fit: BoxFit.cover,
                                  cacheWidth: 800,
                                  errorBuilder: (_, _, _) =>
                                      _photoPlaceholder(),
                                );
                              }
                              return SatelliteThumb(
                                points: p.points,
                                cacheKey: p.id,
                                loader: vm.satThumb,
                                width: double.infinity,
                                height: 170,
                                radius: 10,
                                fallback: _photoPlaceholder(),
                              );
                            },
                          ),
                  ),
                ),
                const SizedBox(height: 10),
                _Section(
                  rows: [
                    _row('ปีการผลิต', meta.productionYear),
                    _row('ชื่อแปลง', landNo),
                    _row('รหัสแปลง', plotCode, blue: true),
                    _row('ประเภทอ้อย', meta.caneType),
                    _row('พื้นที่(ไร่)', areaText, blue: true),
                    _row('พันธุ์อ้อย', variety),
                    _row('สถานะแปลง', status),
                    _row(
                      'เกรดแปลง',
                      grade == null ? null : 'เกรด $grade',
                      color: AppColors.gold,
                    ),
                  ],
                ),
                _Section(
                  title: 'การปลูก',
                  rows: [
                    _row(
                      'วันที่ปลูก',
                      planted == null ? null : _fmtDate(planted),
                    ),
                    _row(
                      'อายุอ้อย',
                      ageDays == null || ageDays < 0
                          ? null
                          : 'อายุ $ageDays วัน',
                      blue: true,
                    ),
                  ],
                ),
                _Section(
                  title: 'ข้อมูลชาวไร่',
                  rows: [
                    _row('รหัส', farmer?.username ?? farmer?.id, blue: true),
                    _row('ชื่อ', farmer?.displayName ?? p.owner),
                    _row('อีเมล', farmer?.email),
                  ],
                ),
                _Section(
                  title: 'ข้อมูลนักส่งเสริม',
                  rows: [
                    _row('รหัส', meta.officerCode, blue: true),
                    _row('ชื่อ', meta.officerName),
                    _row('อีเมล', meta.officerEmail),
                  ],
                ),
                _Section(
                  title: 'สถานที่',
                  rows: [
                    _row('เขต', meta.zone),
                    _row('จังหวัด', meta.province),
                    _row('อำเภอ', meta.district),
                    _row('ตำบล', meta.subdistrict),
                    _row('หมู่บ้าน', meta.village),
                    _row(
                      'พิกัด',
                      '${p.center.latitude.toStringAsFixed(5)}, '
                          '${p.center.longitude.toStringAsFixed(5)}',
                      copyText:
                          '${p.center.latitude.toStringAsFixed(6)},'
                          '${p.center.longitude.toStringAsFixed(6)}',
                    ),
                  ],
                ),
                _Section(
                  title: 'รูท & ลำดับ',
                  rows: [
                    _row('รูท', meta.rootNo),
                    _row('ลำดับ', meta.sequenceNo),
                  ],
                ),
                _Section(
                  title: 'ข้อมูลกลุ่ม',
                  rows: const [],
                  // schema มี caneGroup ชุดเดียว — การ์ดไหนที่ชื่อกลุ่ม
                  // ตรงประเภทก็ใส่ให้ อีกใบรอ backend เพิ่มฟิลด์
                  // (maintainGroup/harvestGroup + *Code/*OwnerName)
                  child: Column(
                    children: [
                      _groupCard(
                        'กลุ่มบำรุง',
                        'maintainGroup',
                        caneGroup,
                        caneGroup?.contains('บำรุง') == true,
                        meta,
                      ),
                      const SizedBox(height: 8),
                      _groupCard(
                        'กลุ่มตัด',
                        'harvestGroup',
                        caneGroup,
                        caneGroup?.contains('ตัด') == true,
                        meta,
                      ),
                    ],
                  ),
                ),
                if (misc.isNotEmpty)
                  _Section(
                    title: 'ข้อมูลเพิ่มเติม',
                    rows: [for (final r in misc) _row(r.$1, r.$2)],
                  ),
                // เวลาของข้อมูลที่แสดง — ของ cache เก่าแค่ไหนรู้ได้
                if (vm.dataAsOf != null)
                  Center(
                    child: Text(
                      'ข้อมูลล่าสุด ${formatThaiDateTime(vm.dataAsOf!)}',
                      style: const TextStyle(
                        fontSize: 12,
                        color: Colors.black45,
                      ),
                    ),
                  ),
              ],
            );
          },
        ),
      ),
    );
  }

  /// ⋮ → sheet เมนูแบบ ref — แก้ไขรูท&ลำดับ / คำขอสถานะแปลง1,2
  void _openMenu(BuildContext context) {
    Widget item(IconData icon, String label, Widget page) => Padding(
      padding: const EdgeInsets.only(bottom: 10),
      child: Container(
        decoration: BoxDecoration(
          color: const Color(0xFFF7F7F7),
          borderRadius: BorderRadius.circular(14),
          border: Border.all(color: const Color(0xFFE0E0E0)),
        ),
        child: ListTile(
          contentPadding: const EdgeInsets.symmetric(
            horizontal: 14,
            vertical: 8,
          ),
          leading: CircleAvatar(
            radius: 26,
            backgroundColor: AppColors.green.withValues(alpha: 0.12),
            child: Icon(icon, color: AppColors.green, size: 26),
          ),
          title: Text(
            label,
            style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w600),
          ),
          onTap: () async {
            Navigator.of(context).pop();
            final saved = await Navigator.of(context)
                .push<Object>(MaterialPageRoute(builder: (_) => page));
            if (saved != null && context.mounted) {
              final text = saved is String ? saved : 'บันทึกสำเร็จ';
              final i = text.indexOf('\n');
              showResultDialog(
                context,
                success: true,
                title: i < 0 ? text : text.substring(0, i),
                message: i < 0 ? null : text.substring(i + 1),
              );
            }
          },
        ),
      ),
    );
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
              const SizedBox(height: 14),
              const Text(
                'เมนู',
                style: TextStyle(fontSize: 19, fontWeight: FontWeight.bold),
              ),
              const SizedBox(height: 10),
              item(
                Iconsax.edit_2,
                'แก้ไข รูท & ลำดับ',
                EditRouteSeqView(vm: vm),
              ),
              item(
                Icons.autorenew,
                'ยื่นคำขออัปเดตสถานะแปลง1',
                StatusRequestView(vm: vm),
              ),
              item(
                Iconsax.clock,
                'ยื่นคำขออัปเดตสถานะแปลง2',
                EditRequestView(vm: vm),
              ),
              if (vm.isFarmer)
                Padding(
                  padding: const EdgeInsets.only(bottom: 10),
                  child: Container(
                    decoration: BoxDecoration(
                      color: const Color(0xFFF7F7F7),
                      borderRadius: BorderRadius.circular(14),
                      border: Border.all(color: const Color(0xFFE0E0E0)),
                    ),
                    child: ListTile(
                      contentPadding: const EdgeInsets.symmetric(
                        horizontal: 14,
                        vertical: 8,
                      ),
                      leading: CircleAvatar(
                        radius: 26,
                        backgroundColor: Colors.red.shade50,
                        child: Icon(
                          Icons.delete_outline,
                          color: Colors.red.shade700,
                          size: 26,
                        ),
                      ),
                      title: Text(
                        'ลบแปลง',
                        style: TextStyle(
                          fontSize: 17,
                          fontWeight: FontWeight.w600,
                          color: Colors.red.shade700,
                        ),
                      ),
                      onTap: () async {
                        final ok = await showDialog<bool>(
                          context: context,
                          builder: (dCtx) => AlertDialog(
                            title: const Text('ลบแปลง'),
                            content: const Text('ลบแล้วกู้คืนไม่ได้'),
                            actions: [
                              TextButton(
                                onPressed: () => Navigator.pop(dCtx, false),
                                child: const Text('ยกเลิก'),
                              ),
                              TextButton(
                                onPressed: () => Navigator.pop(dCtx, true),
                                child: const Text('ลบ'),
                              ),
                            ],
                          ),
                        );
                        if (ok != true || !context.mounted) return;
                        try {
                          await vm.deleteParcel();
                        } catch (e) {
                          if (!context.mounted) return;
                          ScaffoldMessenger.of(context)
                              .showSnackBar(SnackBar(content: Text('$e')));
                          return;
                        }
                        if (!context.mounted) return;
                        Navigator.of(context).pop();
                        Navigator.of(context).pop();
                      },
                    ),
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }

  /// ช่องรูปเมื่อ backend ยังไม่มีรูปถ่ายแปลง
  static Widget _photoPlaceholder() {
    return Container(
      height: 170,
      width: double.infinity,
      color: const Color(0xFFE8E8E8),
      child: const Column(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          Icon(Icons.photo_camera_outlined, size: 40, color: Colors.black38),
          SizedBox(height: 6),
          Text(
            'ยังไม่มีรูปถ่าย',
            style: TextStyle(fontSize: 16, color: Colors.black45),
          ),
        ],
      ),
    );
  }

  /// sub-card กลุ่ม (บำรุง/ตัด) — [keyPrefix] = maintainGroup/harvestGroup
  /// สำหรับฟิลด์แยกในอนาคต; ตอนนี้ [caneGroup] เดียว ใส่การ์ดที่ชื่อ
  /// มีคำตรงประเภท ([matches])
  static Widget _groupCard(
    String title,
    String keyPrefix,
    String? caneGroup,
    bool matches,
    ParcelMeta meta,
  ) {
    final name = _str(meta[keyPrefix]) ?? (matches ? caneGroup : null);
    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: const Color(0xFFF2F2F2),
        borderRadius: BorderRadius.circular(10),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            title,
            style: const TextStyle(
              fontSize: 17,
              fontWeight: FontWeight.bold,
              color: Colors.black87,
            ),
          ),
          const SizedBox(height: 8),
          _row('รหัสกลุ่ม', _str(meta['${keyPrefix}Code']) ?? meta.groupCode),
          _row('ชื่อกลุ่ม', name),
          _row(
            'ชื่อ',
            _str(meta['${keyPrefix}OwnerName']) ?? meta.str('groupOwnerName'),
          ),
        ],
      ),
    );
  }

  /// แถว label : value — label ความกว้างคงที่ให้ ':' ตรงกัน
  /// ค่าว่างแสดง '—'
  static Widget _row(
    String label,
    String? value, {
    bool blue = false,
    Color? color,
    String? copyText,
  }) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 8),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SizedBox(
            width: 132,
            child: Text(
              label,
              style: const TextStyle(fontSize: 17, color: Colors.black87),
            ),
          ),
          const Text(
            ' :  ',
            style: TextStyle(fontSize: 17, color: Colors.black87),
          ),
          Expanded(
            child: Text(
              value == null || value.isEmpty ? '—' : value,
              style: TextStyle(
                fontSize: 17,
                fontWeight: FontWeight.bold,
                color: color ?? (blue ? AppColors.sky : Colors.black87),
              ),
            ),
          ),
          if (copyText != null)
            Builder(
              builder: (ctx) => GestureDetector(
                onTap: () {
                  Clipboard.setData(ClipboardData(text: copyText));
                  ScaffoldMessenger.of(
                    ctx,
                  ).showSnackBar(const SnackBar(content: Text('คัดลอกแล้ว')));
                },
                child: const Padding(
                  padding: EdgeInsets.only(left: 6),
                  child: Icon(Iconsax.copy, size: 18, color: AppColors.green),
                ),
              ),
            ),
        ],
      ),
    );
  }
}

/// การ์ดขาว section เดียว — title (ถ้ามี) + divider + rows
class _Section extends StatelessWidget {
  const _Section({this.title, required this.rows, this.child});

  final String? title;
  final List<Widget> rows;
  final Widget? child;

  @override
  Widget build(BuildContext context) {
    return Container(
      width: double.infinity,
      margin: const EdgeInsets.only(bottom: 10),
      padding: const EdgeInsets.fromLTRB(14, 12, 14, 8),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(14),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (title != null) ...[
            Text(
              title!,
              style: const TextStyle(fontSize: 18, fontWeight: FontWeight.bold),
            ),
            const Divider(height: 16, color: Colors.black12),
          ],
          ...rows,
          ?child,
        ],
      ),
    );
  }
}

/// skeleton หน้ารายละเอียด — เลียนโครงจริง: บล็อกรูปถ่ายสูง 170
/// + การ์ด section หลายใบ (หัวข้อ + แถว label:value)
class _DetailSkeleton extends StatelessWidget {
  const _DetailSkeleton();

  @override
  Widget build(BuildContext context) {
    return SkeletonPulse(
      child: ListView(
        padding: const EdgeInsets.fromLTRB(12, 12, 12, 32),
        children: const [
          SkelBox(height: 190, radius: 14),
          SizedBox(height: 10),
          _SectionSkeleton(rows: 5),
          _SectionSkeleton(rows: 4),
          _SectionSkeleton(rows: 3),
        ],
      ),
    );
  }
}

/// การ์ด section เทา — หัวข้อ + เส้นคั่น + แถว label:value
/// สัดส่วนเดียวกับ _Section จริง
class _SectionSkeleton extends StatelessWidget {
  const _SectionSkeleton({required this.rows});

  final int rows;

  @override
  Widget build(BuildContext context) {
    return Container(
      width: double.infinity,
      margin: const EdgeInsets.only(bottom: 10),
      padding: const EdgeInsets.fromLTRB(14, 12, 14, 8),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(14),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const SkelLine(width: 120, height: 15),
          const Divider(height: 16, color: Colors.black12),
          for (var i = 0; i < rows; i++)
            const Padding(
              padding: EdgeInsets.symmetric(vertical: 5),
              child: Row(
                children: [
                  SkelLine(width: 100),
                  SizedBox(width: 14),
                  Expanded(child: SkelLine()),
                ],
              ),
            ),
        ],
      ),
    );
  }
}
