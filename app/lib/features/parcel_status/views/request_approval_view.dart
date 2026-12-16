import 'package:flutter/material.dart';
import 'package:iconsax/iconsax.dart';
import 'package:provider/provider.dart';

import 'package:brr/app_di.dart';
import 'package:brr/core/theme/app_theme.dart';
import 'package:brr/core/utils/fuzzy_search.dart';
import 'package:brr/core/widgets/brr_app_bar.dart';
import 'package:brr/core/widgets/result_dialog.dart';
import 'package:brr/features/map/models/parcel.dart';
import 'package:brr/features/parcel_status/models/plot_request.dart';
import 'package:brr/features/parcel_status/viewmodels/parcel_status_viewmodel.dart';
import 'package:brr/core/widgets/error_retry_view.dart';
import 'package:brr/core/widgets/dialog_title.dart';

/// หน้าตัดสินคำขอ — เข้าได้เฉพาะ OFFICER (เมนูกันไว้ + backend
/// บังคับ 403 อีกชั้น) แสดงเฉพาะคำขอ "รออนุมัติ"; กดอนุมัติ/
/// ไม่อนุมัติ = PATCH /plot-requests/:id ย้อนกลับไม่ได้เลยมี
/// confirm ทุกครั้ง
class RequestApprovalView extends StatelessWidget {
  const RequestApprovalView({super.key, this.focusId});

  /// เจาะจงคำขอ id เดียว — ใช้ตอนเปิดจากการ์ดแจ้งเตือน
  /// (null = แสดงทั้งหมด)
  final String? focusId;

  @override
  Widget build(BuildContext context) {
    return ChangeNotifierProvider(
      create: createParcelStatusViewModel,
      child: _Body(focusId: focusId),
    );
  }
}

class _Body extends StatefulWidget {
  const _Body({this.focusId});

  final String? focusId;

  @override
  State<_Body> createState() => _BodyState();
}

class _BodyState extends State<_Body> {
  /// id คำขอที่กำลัง PATCH — ปุ่มใบนั้น disable กันกดซ้ำ
  final Set<String> _busy = {};

  /// กรองเหลือคำขอเดียวตอนเปิดจากแจ้งเตือน — ปุ่ม "ดูทั้งหมด"
  /// เคลียร์กลับ list เต็ม
  String? _focusId;

  @override
  void initState() {
    super.initState();
    _focusId = widget.focusId;
  }

  /// เรียงคำขอตามเวลาส่ง — ใหม่สุดก่อนเป็นค่าเริ่มต้น
  bool _newestFirst = true;

  /// ค้นหาใน list — ชื่อแปลง/ผู้ส่ง/ประเภทคำขอ/ปีการผลิต
  /// (looseContains ทนพิมพ์วรรณยุกต์ผิดเหมือนช่องค้นหาหน้าอื่น)
  final _searchCtrl = TextEditingController();
  String _query = '';

  @override
  void dispose() {
    _searchCtrl.dispose();
    super.dispose();
  }

  String _thaiDate(DateTime? d) {
    if (d == null) return '';
    final l = d.toLocal();
    return '${l.day}/${l.month}/${l.year + 543} '
        '${l.hour.toString().padLeft(2, '0')}:'
        '${l.minute.toString().padLeft(2, '0')}';
  }

  Future<void> _decide(
    PlotRequestEntry r,
    String status,
    ParcelStatusViewModel vm,
  ) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: dialogTitle(
          Iconsax.tick_circle,
          AppColors.green,
          'ยืนยันการตัดสิน',
        ),
        content: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 360),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                '$status คำขอ "${r.kindLabel}" ของแปลง ${r.plotName}',
                style: const TextStyle(
                  fontSize: 18,
                  height: 1.5,
                  color: Colors.black87,
                ),
              ),
              const SizedBox(height: 10),
              const Text(
                'ตัดสินแล้วเปลี่ยนไม่ได้',
                style: TextStyle(
                  fontSize: 17,
                  height: 1.5,
                  color: Color(0xFFD84315),
                ),
              ),
            ],
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('ยกเลิก', style: TextStyle(fontSize: 18)),
          ),
          FilledButton(
            style: FilledButton.styleFrom(
              backgroundColor: status == 'อนุมัติ'
                  ? AppColors.green
                  : Colors.red.shade700,
              padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 12),
            ),
            onPressed: () => Navigator.pop(ctx, true),
            child: Text(status, style: const TextStyle(fontSize: 18)),
          ),
        ],
      ),
    );
    if (ok != true || !mounted) return;
    setState(() => _busy.add(r.id));
    try {
      await vm.decideRequest(r.id, status);
      if (mounted) {
        await showResultDialog(
          context,
          success: true,
          title: '$status แล้ว',
          message: r.plotName,
        );
      }
    } catch (e) {
      if (mounted) {
        await showResultDialog(
          context,
          success: false,
          title: 'ตัดสินไม่สำเร็จ',
          message: '$e'.replaceFirst('Exception: ', ''),
        );
      }
    } finally {
      if (mounted) setState(() => _busy.remove(r.id));
    }
  }

  @override
  Widget build(BuildContext context) {
    final vm = context.watch<ParcelStatusViewModel>();
    final pending = vm.pending
      ..sort((a, b) {
        final ta = a.createdAt ?? DateTime(0);
        final tb = b.createdAt ?? DateTime(0);
        return _newestFirst ? tb.compareTo(ta) : ta.compareTo(tb);
      });
    final shown = [
      for (final r in pending)
        if ((_focusId == null || r.id == _focusId) &&
            (_query.isEmpty ||
                looseContains(
                  '${r.plotName} ${r.requester ?? ''} ${r.kindLabel} '
                  '${r.productionYear ?? ''}',
                  _query,
                )))
          r,
    ];
    return Scaffold(
      appBar: brrAppBar('อนุมัติคำขอ'),
      body: Column(
        children: [
          // ช่องค้นหา — list คำขอยาวขึ้นเรื่อยๆ ค้นจากชื่อแปลง/
          // ผู้ส่ง/ประเภทคำขอ/ปีการผลิต
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 10, 16, 0),
            child: TextField(
              controller: _searchCtrl,
              onChanged: (v) => setState(() => _query = v.trim()),
              textInputAction: TextInputAction.search,
              decoration: InputDecoration(
                hintText: 'ค้นหา ชื่อแปลง, ผู้ส่ง, ประเภทคำขอ',
                hintStyle: const TextStyle(fontSize: 14, color: Colors.black38),
                prefixIcon: const Icon(
                  Iconsax.search_normal_1,
                  size: 24,
                  color: AppColors.green,
                ),
                suffixIcon: _searchCtrl.text.isEmpty
                    ? null
                    : GestureDetector(
                        onTap: () {
                          _searchCtrl.clear();
                          setState(() => _query = '');
                          FocusScope.of(context).unfocus();
                        },
                        child: const Icon(
                          Icons.close,
                          size: 30,
                          color: Colors.black87,
                        ),
                      ),
                filled: true,
                fillColor: Colors.white,
                contentPadding: const EdgeInsets.symmetric(
                  horizontal: 12,
                  vertical: 12,
                ),
                enabledBorder: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(14),
                  borderSide: BorderSide(color: Colors.grey.shade300),
                ),
                focusedBorder: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(14),
                  borderSide: const BorderSide(
                    color: AppColors.green,
                    width: 1.5,
                  ),
                ),
              ),
            ),
          ),
          // เปิดจากการ์ดแจ้งเตือน — กรองเหลือคำขอใบนั้นใบเดียว
          // แถบนี้ให้ทางกลับไป list เต็ม
          if (_focusId != null)
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 8, 8, 0),
              child: Row(
                children: [
                  const Expanded(
                    child: Text(
                      'แสดงเฉพาะคำขอจากการแจ้งเตือน',
                      style: TextStyle(fontSize: 15, color: Colors.black54),
                    ),
                  ),
                  TextButton(
                    onPressed: () => setState(() => _focusId = null),
                    child: const Text('ดูทั้งหมด'),
                  ),
                ],
              ),
            ),
          // แถบเครื่องมือ — เรียงใหม่/เก่า + รีเฟรช
          // ชุดเดียวกับหน้าสถานะแปลง
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 4, 6, 0),
            child: Row(
              mainAxisAlignment: MainAxisAlignment.end,
              children: [
                TextButton.icon(
                  onPressed: () => setState(() => _newestFirst = !_newestFirst),
                  icon: const Icon(Iconsax.sort, size: 24),
                  label: Text(
                    _newestFirst ? 'ใหม่สุด' : 'เก่าสุด',
                    style: const TextStyle(
                      fontSize: 17,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                  style: TextButton.styleFrom(foregroundColor: Colors.black87),
                ),
                IconButton(
                  iconSize: 32,
                  padding: const EdgeInsets.all(12),
                  icon: const Icon(Icons.autorenew),
                  tooltip: 'รีเฟรช',
                  onPressed: vm.load,
                ),
              ],
            ),
          ),
          Expanded(
            child: vm.loading
                ? const Center(child: CircularProgressIndicator())
                : vm.requestsError != null
                ? ErrorRetryView('โหลดรายการไม่สำเร็จ', onRetry: vm.load)
                : shown.isEmpty
                ? Center(
                    child: Text(
                      _focusId != null
                          ? 'คำขอนี้ถูกตัดสินไปแล้ว'
                          : _query.isEmpty
                          ? 'ไม่มีคำขอรอตัดสิน'
                          : 'ไม่พบคำขอที่ค้นหา',
                      style: const TextStyle(fontSize: 19),
                    ),
                  )
                : ListView.builder(
                    padding: const EdgeInsets.all(16),
                    itemCount: shown.length,
                    itemBuilder: (context, i) => _ApproveCard(
                      r: shown[i],
                      busy: _busy.contains(shown[i].id),
                      dateText: _thaiDate(shown[i].createdAt),
                      onDecide: (status) => _decide(shown[i], status, vm),
                    ),
                  ),
          ),
        ],
      ),
    );
  }
}

/// การ์ดคำขอรอตัดสิน — แสดงรายละเอียดครบ (officer ต้องอ่านก่อน
/// ตัดสิน) + ปุ่ม อนุมัติ/ไม่อนุมัติ ใหญ่กดง่ายกลางแจ้ง
class _ApproveCard extends StatelessWidget {
  const _ApproveCard({
    required this.r,
    required this.busy,
    required this.dateText,
    required this.onDecide,
  });

  final PlotRequestEntry r;
  final bool busy;
  final String dateText;
  final void Function(String status) onDecide;

  String get _landNo => r.plotName.replaceAll(RegExp(r'\s*#\d+\s*$'), '');
  String get _plotCode =>
      RegExp(r'#\s*(\d+)\s*$').firstMatch(r.plotName)?.group(1) ?? '';

  @override
  Widget build(BuildContext context) {
    return Card(
      // เทาอ่อน + ขอบ — การ์ดต้องดูต่างจากพื้นหลังชัดเจน
      color: Colors.grey.shade200,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(20),
        side: BorderSide(color: Colors.grey.shade400, width: 1.5),
      ),
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text.rich(
              TextSpan(
                text: _landNo,
                style: const TextStyle(
                  fontSize: 20,
                  fontWeight: FontWeight.bold,
                  color: Colors.black87,
                ),
                children: [
                  if (_plotCode.isNotEmpty)
                    TextSpan(
                      text: '  #$_plotCode',
                      style: const TextStyle(
                        fontSize: 18,
                        fontWeight: FontWeight.w600,
                        color: AppColors.green,
                      ),
                    ),
                ],
              ),
            ),
            if (r.productionYear != null)
              Text(
                'ปีการผลิต ${r.productionYear}',
                style: TextStyle(
                  fontSize: 18,
                  color: Colors.black87,
                  height: 1.4,
                ),
              ),
            if (r.farmerName != null)
              Text(
                'ชาวไร่ ${r.farmerName}',
                style: TextStyle(
                  fontSize: 18,
                  color: Colors.black87,
                  height: 1.4,
                ),
              ),
            if (r.areaSqm != null)
              Text(
                'พื้นที่ ${Parcel.formatThaiArea(r.areaSqm!)}',
                style: TextStyle(
                  fontSize: 18,
                  color: Colors.black87,
                  height: 1.4,
                ),
              ),
            const SizedBox(height: 4),
            if (r.requester != null)
              Text(
                'โดย ${r.requester}',
                style: TextStyle(
                  fontSize: 18,
                  color: Colors.black87,
                  height: 1.4,
                ),
              ),
            Text(
              'วัน⁠ที่ $dateText',
              style: TextStyle(
                fontSize: 18,
                color: Colors.black87,
                height: 1.4,
              ),
            ),
            const Divider(height: 20),
            _infoRow('ประเภท', r.kindLabel),
            // รายละเอียดทุกฟิลด์ของคำขอ — officer ต้องเห็นครบ
            // ก่อนกดตัดสิน (ย้อนกลับไม่ได้)
            for (final (label, value) in r.detailRows) _infoRow(label, value),
            const SizedBox(height: 12),
            Row(
              children: [
                Expanded(
                  child: FilledButton.icon(
                    style: FilledButton.styleFrom(
                      backgroundColor: Colors.red.shade700,
                      foregroundColor: Colors.white,
                      padding: const EdgeInsets.symmetric(vertical: 12),
                    ),
                    onPressed: busy ? null : () => onDecide('ไม่อนุมัติ'),
                    // Material filled — หนากว่าเส้น iconsax
                    icon: const Icon(Icons.cancel, size: 28),
                    label: const Text(
                      'ไม่อนุมัติ',
                      style: TextStyle(
                        fontSize: 18,
                        fontWeight: FontWeight.bold,
                      ),
                    ),
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: FilledButton.icon(
                    style: FilledButton.styleFrom(
                      backgroundColor: AppColors.green,
                      padding: const EdgeInsets.symmetric(vertical: 12),
                    ),
                    onPressed: busy ? null : () => onDecide('อนุมัติ'),
                    icon: const Icon(Icons.check_circle, size: 28),
                    label: Text(
                      busy ? 'กำลังบันทึก…' : 'อนุมัติ',
                      style: const TextStyle(
                        fontSize: 18,
                        fontWeight: FontWeight.bold,
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }

  Widget _infoRow(String label, String value) => Padding(
    padding: const EdgeInsets.only(bottom: 6),
    child: Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          label,
          softWrap: false,
          style: const TextStyle(fontSize: 18, color: Colors.black87),
        ),
        const Text(' : ', style: TextStyle(fontSize: 18)),
        Expanded(
          child: Text(
            value,
            style: const TextStyle(
              fontSize: 18,
              fontWeight: FontWeight.w600,
              color: Colors.black87,
            ),
          ),
        ),
      ],
    ),
  );
}
