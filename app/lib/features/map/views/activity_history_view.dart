import 'package:brr/core/widgets/app_image.dart';

import 'package:flutter/material.dart';
import 'package:iconsax/iconsax.dart';

import 'package:brr/core/theme/app_theme.dart';
import 'package:brr/core/widgets/brr_app_bar.dart';
import 'package:brr/features/auth/models/user_profile.dart';
import 'package:brr/features/map/models/activity_draft.dart';
import 'package:brr/features/map/viewmodels/parcel_detail_viewmodel.dart';
import 'package:brr/features/map/views/activity_view_view.dart';

/// หน้า "ประวัติบันทึกกิจกรรม" — list กิจกรรมที่บันทึกในเครื่อง
/// ของแปลง (เลขแปลง + เวลาบันทึก + ผู้บันทึก + สถานะ + รูป)
/// แตะรายการเพื่อเปิดดู/แก้รายละเอียดผ่านหน้าบันทึกกิจกรรม
class ActivityHistoryView extends StatefulWidget {
  const ActivityHistoryView({super.key, required this.vm});

  final ParcelDetailViewModel vm;

  @override
  State<ActivityHistoryView> createState() => _ActivityHistoryViewState();
}

class _ActivityHistoryViewState extends State<ActivityHistoryView> {
  late Future<List<ActivityDraft>> _items = widget.vm.activityDrafts();
  bool _newestFirst = true;

  void _reload() => setState(() {
    _items = widget.vm.activityDrafts();
  });

  static String _fmtThaiTime(String? iso) {
    final d = DateTime.tryParse('$iso');
    if (d == null) return '—';
    return '${d.day}/${d.month}/${d.year + 543} '
        '${d.hour.toString().padLeft(2, '0')}:'
        '${d.minute.toString().padLeft(2, '0')}';
  }

  static String _roleLabel(String? role) => switch (role) {
    UserProfile.roleOfficer => 'นักส่งเสริม',
    UserProfile.roleFarmer => 'ชาวไร่',
    _ => '',
  };

  /// chip สถานะตาม ref — ค้างกรอก / รอดำเนินการอ้อยพันธุ์ / ครบ
  (String, Color) _status(ActivityDraft a) {
    if (a.detailPending) {
      return ('รอกรอกรายละเอียด', const Color(0xFFE65100));
    }
    if (a.seedCane) {
      return ('รอดำเนินการอ้อยพันธุ์', const Color(0xFFE65100));
    }
    return ('บันทึกเรียบร้อย', AppColors.green);
  }

  Future<void> _openItem(ActivityDraft a) async {
    await Navigator.of(context).push<void>(
      MaterialPageRoute(
        builder: (_) => ActivityViewView(vm: widget.vm, activity: a),
      ),
    );
    if (!mounted) return;
    _reload();
  }

  Widget _thumb(ActivityDraft a) {
    final photos = a.photos;
    if (photos.isEmpty) {
      return Container(
        width: 96,
        height: 96,
        decoration: BoxDecoration(
          color: Colors.grey.shade200,
          borderRadius: BorderRadius.circular(10),
        ),
        child: const Icon(Iconsax.gallery, size: 32, color: Colors.black38),
      );
    }
    return ClipRRect(
      borderRadius: BorderRadius.circular(10),
      child: appFileImage(
        photos.first,
        width: 96,
        height: 96,
        cacheWidth: 192,
        fit: BoxFit.cover,
        errorBuilder: (_, _, _) => Container(
          width: 96,
          height: 96,
          color: Colors.grey.shade200,
          child: const Icon(
            Iconsax.gallery_slash,
            size: 32,
            color: Colors.black38,
          ),
        ),
      ),
    );
  }

  Widget _card(ActivityDraft a) {
    final (label, color) = _status(a);
    final recordedBy = a.recordedBy ?? '';
    final role = _roleLabel(a.recordedByRole);
    return InkWell(
      borderRadius: BorderRadius.circular(12),
      onTap: () => _openItem(a),
      child: Container(
        margin: const EdgeInsets.only(bottom: 12),
        padding: const EdgeInsets.all(14),
        decoration: BoxDecoration(
          color: Colors.white,
          borderRadius: BorderRadius.circular(12),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        '${widget.vm.parcel.plotCode != null ? '[${widget.vm.parcel.plotCode}] ' : ''}'
                        '${widget.vm.parcel.landNo}',
                        style: const TextStyle(
                          fontSize: 16,
                          fontWeight: FontWeight.bold,
                        ),
                      ),
                      const SizedBox(height: 2),
                      Text(
                        'บันทึกเมื่อ: ${_fmtThaiTime(a.createdAt)}',
                        style: const TextStyle(
                          fontSize: 14,
                          color: Colors.black54,
                        ),
                      ),
                    ],
                  ),
                ),
                Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 10,
                    vertical: 4,
                  ),
                  decoration: BoxDecoration(
                    color: color == AppColors.green
                        ? const Color(0xFFE8F5E9)
                        : const Color(0xFFFFF3E0),
                    borderRadius: BorderRadius.circular(20),
                    border: Border.all(color: color),
                  ),
                  child: Text(
                    label,
                    style: TextStyle(
                      fontSize: 13,
                      fontWeight: FontWeight.bold,
                      color: color,
                    ),
                  ),
                ),
                const Icon(
                  Iconsax.arrow_right_3,
                  color: Colors.black38,
                  size: 22,
                ),
              ],
            ),
            const SizedBox(height: 6),
            Row(
              children: [
                const Icon(Iconsax.edit_2, size: 15, color: Colors.black45),
                const SizedBox(width: 6),
                Expanded(
                  child: Text(
                    'บันทึกโดย: '
                    '${recordedBy.isEmpty ? '—' : recordedBy}'
                    '${role.isEmpty ? '' : ' ($role)'}',
                    style: const TextStyle(fontSize: 14, color: Colors.black54),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 10),
            _thumb(a),
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    backgroundColor: const Color(0xFFF4F4F4),
    appBar: brrAppBar('ประวัติบันทึกกิจกรรม'),
    body: FutureBuilder<List<ActivityDraft>>(
      future: _items,
      builder: (context, snap) {
        if (snap.connectionState != ConnectionState.done) {
          return const Center(child: CircularProgressIndicator());
        }
        final raw = snap.data ?? const [];
        // service คืนใหม่สุดก่อนเสมอ — toggle กลับลำดับตามปุ่ม
        final items = _newestFirst ? raw : raw.reversed.toList(growable: false);
        return Column(
          children: [
            Container(
              width: double.infinity,
              color: Colors.white,
              padding: const EdgeInsets.fromLTRB(16, 12, 8, 12),
              child: Row(
                children: [
                  const Icon(
                    Iconsax.clipboard_text,
                    size: 28,
                    color: Colors.black54,
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Row(
                      children: [
                        const Flexible(
                          child: Text(
                            'กิจกรรมทั้งหมด',
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              fontSize: 16,
                              fontWeight: FontWeight.bold,
                            ),
                          ),
                        ),
                        const SizedBox(width: 8),
                        Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 10,
                            vertical: 3,
                          ),
                          decoration: BoxDecoration(
                            color: Colors.grey.shade200,
                            borderRadius: BorderRadius.circular(12),
                          ),
                          child: Text(
                            '${items.length}',
                            style: const TextStyle(
                              fontSize: 18,
                              fontWeight: FontWeight.bold,
                              color: Colors.black54,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                  TextButton.icon(
                    onPressed: () =>
                        setState(() => _newestFirst = !_newestFirst),
                    icon: const Icon(Iconsax.sort, size: 24),
                    label: Text(
                      _newestFirst ? 'ใหม่สุด' : 'เก่าสุด',
                      style: const TextStyle(
                        fontSize: 17,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                    style: TextButton.styleFrom(
                      foregroundColor: Colors.black87,
                    ),
                  ),
                  IconButton(
                    iconSize: 40,
                    padding: const EdgeInsets.all(12),
                    icon: const Icon(Icons.autorenew),
                    tooltip: 'รีเฟรช',
                    onPressed: _reload,
                  ),
                ],
              ),
            ),
            Expanded(
              child: items.isEmpty
                  ? const Center(
                      child: Text(
                        'ยังไม่มีประวัติการบันทึกกิจกรรม',
                        style: TextStyle(fontSize: 16, color: Colors.black45),
                      ),
                    )
                  : ListView.builder(
                      padding: const EdgeInsets.fromLTRB(12, 12, 12, 32),
                      itemCount: items.length,
                      itemBuilder: (_, i) => _card(items[i]),
                    ),
            ),
          ],
        );
      },
    ),
  );
}
