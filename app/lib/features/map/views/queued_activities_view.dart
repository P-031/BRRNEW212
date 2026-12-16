import 'package:flutter/material.dart';
import 'package:iconsax/iconsax.dart';

import 'package:brr/core/theme/app_theme.dart';
import 'package:brr/core/widgets/brr_app_bar.dart';
import 'package:brr/core/widgets/result_dialog.dart';
import 'package:brr/features/map/models/activity_draft.dart';
import 'package:brr/features/map/viewmodels/drafts_viewmodel.dart';

/// หน้า "รอส่งขึ้นระบบ" — กิจกรรมที่คิวไว้ตอนกดนำส่งแล้วเน็ต
/// หลุด (submitStatus 'queued'); chip บน home กดเข้าหน้านี้
/// ดูว่าอะไรค้างอยู่ + กดส่งทันทีไม่ต้องรอ connectivity กลับเอง
class QueuedActivitiesView extends StatefulWidget {
  const QueuedActivitiesView({super.key, required this.vm});

  final DraftsViewModel vm;

  @override
  State<QueuedActivitiesView> createState() => _QueuedActivitiesViewState();
}

class _QueuedActivitiesViewState extends State<QueuedActivitiesView> {
  late Future<List<ActivityDraft>> _items = _load();
  Map<String, String> _plotNames = const {};
  bool _sending = false;

  Future<List<ActivityDraft>> _load() async {
    // ชื่อแปลง resolve จาก cache ในเครื่อง — ออฟไลน์ก็โชว์ชื่อได้
    // (queued เกิดจากเน็ตหลุดเป็นหลัก endpoint อาจยิงไม่ได้)
    _plotNames = await widget.vm.cachedPlotNames();
    return widget.vm.queuedActivityList();
  }

  void _reload() => setState(() => _items = _load());

  static String _fmtDate(String? iso) {
    final d = DateTime.tryParse('$iso');
    if (d == null) return '—';
    return '${d.day}/${d.month}/${d.year + 543}';
  }

  static String _fmtDateTime(String? iso) {
    final d = DateTime.tryParse('$iso');
    if (d == null) return '—';
    return '${d.day}/${d.month}/${d.year + 543} '
        '${d.hour.toString().padLeft(2, '0')}:'
        '${d.minute.toString().padLeft(2, '0')}';
  }

  /// ส่งคิวทั้งหมดทันที — flush จบแล้ว reload; ที่ยังส่งไม่ได้
  /// (เน็ตยังหลุด) ค้างใน list ต่อ ไม่โดนนับว่าล้มเหลว
  Future<void> _flushNow() async {
    if (_sending) return;
    setState(() => _sending = true);
    try {
      final err = await widget.vm.flushQueue();
      if (!mounted) return;
      final remaining = (await widget.vm.queuedActivityList()).length;
      if (!mounted) return;
      _reload();
      await showResultDialog(
        context,
        success: err == null && remaining == 0,
        title: err != null
            ? 'ส่งไม่สำเร็จ'
            : remaining == 0
            ? 'ส่งกิจกรรมครบแล้ว'
            : 'ส่งแล้วบางส่วน',
        message:
            err ??
            (remaining > 0
                ? 'เหลือ $remaining รายการ — จะส่งต่ออัตโนมัติเมื่อออนไลน์'
                : null),
      );
    } finally {
      if (mounted) setState(() => _sending = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: brrAppBar('รอส่งขึ้นระบบ'),
      body: Column(
        children: [
          Expanded(
            child: FutureBuilder<List<ActivityDraft>>(
              future: _items,
              builder: (context, snap) {
                if (!snap.hasData) {
                  return const Center(child: CircularProgressIndicator());
                }
                final items = snap.data!;
                if (items.isEmpty) {
                  return const Center(
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Icon(
                          Iconsax.cloud_change,
                          size: 64,
                          color: Colors.black26,
                        ),
                        SizedBox(height: 12),
                        Text(
                          'ไม่มีกิจกรรมค้างส่ง',
                          style: TextStyle(fontSize: 19, color: Colors.black45),
                        ),
                      ],
                    ),
                  );
                }
                return ListView.builder(
                  padding: const EdgeInsets.all(16),
                  itemCount: items.length,
                  itemBuilder: (context, i) => _card(items[i]),
                );
              },
            ),
          ),
          SafeArea(
            child: Padding(
              padding: const EdgeInsets.fromLTRB(16, 4, 16, 16),
              child: SizedBox(
                width: double.infinity,
                child: FilledButton.icon(
                  style: FilledButton.styleFrom(
                    backgroundColor: AppColors.green,
                    padding: const EdgeInsets.symmetric(vertical: 14),
                  ),
                  onPressed: _sending ? null : _flushNow,
                  icon: _sending
                      ? const SizedBox(
                          width: 20,
                          height: 20,
                          child: CircularProgressIndicator(
                            strokeWidth: 2,
                            color: Colors.white,
                          ),
                        )
                      : const Icon(Iconsax.send_2, size: 22),
                  label: Text(
                    _sending ? 'กำลังส่ง…' : 'ส่งตอนนี้',
                    style: const TextStyle(
                      fontSize: 18,
                      fontWeight: FontWeight.bold,
                    ),
                  ),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _card(ActivityDraft a) {
    final plotId = a.str('plotId') ?? '';
    final name =
        _plotNames[plotId] ??
        'แปลง ${plotId.length > 8 ? '${plotId.substring(0, 8)}…' : plotId}';
    return Container(
      margin: const EdgeInsets.only(bottom: 12),
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: Colors.grey.shade300, width: 1.5),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const CircleAvatar(
            radius: 24,
            backgroundColor: AppColors.goldLight,
            child: Icon(Iconsax.cloud_change, color: AppColors.green, size: 26),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  name,
                  style: const TextStyle(
                    fontSize: 17,
                    fontWeight: FontWeight.bold,
                  ),
                ),
                const SizedBox(height: 4),
                Text(
                  'บันทึกเมื่อ ${_fmtDateTime(a.createdAt)}',
                  style: const TextStyle(fontSize: 15, color: Colors.black54),
                ),
                if (a.plantedAt != null)
                  Text(
                    'วันปลูก ${_fmtDate(a.plantedAt)}',
                    style: const TextStyle(fontSize: 15, color: Colors.black54),
                  ),
                if (a.photoCount > 0)
                  Text(
                    'รูป ${a.photoCount} ใบ',
                    style: const TextStyle(fontSize: 15, color: Colors.black54),
                  ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}
