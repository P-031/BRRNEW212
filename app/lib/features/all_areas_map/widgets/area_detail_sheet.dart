import 'package:flutter/material.dart';
import 'package:intl/intl.dart';

import 'package:brr/features/all_areas_map/models/area_map_model.dart';
import 'package:brr/features/all_areas_map/viewmodels/all_areas_map_viewmodel.dart';

class AreaDetailSheet extends StatelessWidget {
  const AreaDetailSheet({super.key, required this.vm});

  final AllAreasMapViewModel vm;

  @override
  Widget build(BuildContext context) {
    final area = vm.selected;
    if (area == null) return const SizedBox.shrink();
    return Material(
      color: Colors.grey.shade200,
      elevation: 8,
      borderRadius: const BorderRadius.vertical(top: Radius.circular(16)),
      child: SafeArea(
        top: false,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 12, 16, 16),
          child: vm.showDetail ? _full(context) : _summary(area),
        ),
      ),
    );
  }

  Widget _summary(AreaMapModel area) {
    final number = NumberFormat('#,##0.##');
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          children: [
            Expanded(
              child: Text(
                area.landNo.isEmpty ? 'แปลง' : area.landNo,
                style: const TextStyle(
                  fontSize: 18,
                  fontWeight: FontWeight.w700,
                  color: Colors.black,
                ),
              ),
            ),
            IconButton(
              onPressed: vm.clearSelection,
              icon: const Icon(Icons.close, color: Colors.black87),
            ),
          ],
        ),
        _line('ชื่อแปลง', area.name),
        _line('ชาวไร่', area.farmerName),
        _line(
          'พื้นที่',
          area.areaAmt == null ? '-' : '${number.format(area.areaAmt)} ไร่',
        ),
        _line(
          'ประมาณการ',
          area.yieldAmt == null ? '-' : '${number.format(area.yieldAmt)} ตัน',
        ),
        _line('โซน', area.zoneName),
        _line(
          'ประเภทอ้อย',
          [
            area.mainPlantCategoryName,
            area.plantCategoryName,
          ].where((s) => s.isNotEmpty).join(' · '),
        ),
        const SizedBox(height: 10),
        FilledButton(
          onPressed: vm.loadingDetail ? null : vm.loadDetail,
          child: const Text(
            'ดูรายละเอียดเพิ่มเติม',
            style: TextStyle(fontSize: 16, fontWeight: FontWeight.w700),
          ),
        ),
      ],
    );
  }

  Widget _full(BuildContext context) {
    if (vm.loadingDetail) {
      return const Padding(
        padding: EdgeInsets.all(24),
        child: Center(child: CircularProgressIndicator()),
      );
    }
    if (vm.detailError != null) {
      return Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(
            vm.detailError!,
            style: const TextStyle(fontSize: 16, color: Colors.black),
          ),
          const SizedBox(height: 8),
          FilledButton(onPressed: vm.loadDetail, child: const Text('ลองใหม่')),
        ],
      );
    }
    final detail = vm.detail;
    if (detail == null) return const SizedBox.shrink();
    return ConstrainedBox(
      constraints: BoxConstraints(
        maxHeight: MediaQuery.sizeOf(context).height * 0.62,
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              const Expanded(
                child: Text(
                  'รายละเอียดแปลง',
                  style: TextStyle(
                    fontSize: 18,
                    fontWeight: FontWeight.w700,
                    color: Colors.black,
                  ),
                ),
              ),
              IconButton(
                onPressed: vm.closeDetail,
                icon: const Icon(Icons.close, color: Colors.black87),
              ),
            ],
          ),
          Expanded(
            child: ListView(
              children: [
                for (final row in detail.rows)
                  _line(row.$1, _display(row.$1, row.$2)),
                if (detail.imageUrls.isNotEmpty) ...[
                  const SizedBox(height: 8),
                  const Text(
                    'รูปแปลง',
                    style: TextStyle(
                      fontSize: 16,
                      fontWeight: FontWeight.w700,
                      color: Colors.black,
                    ),
                  ),
                  const SizedBox(height: 8),
                  for (final url in detail.imageUrls)
                    Padding(
                      padding: const EdgeInsets.only(bottom: 8),
                      child: ClipRRect(
                        borderRadius: BorderRadius.circular(8),
                        child: Image.network(
                          url,
                          height: 180,
                          fit: BoxFit.cover,
                          errorBuilder: (_, _, _) => const Text(
                            'โหลดรูปไม่ได้',
                            style: TextStyle(
                              fontSize: 15,
                              color: Colors.black87,
                            ),
                          ),
                        ),
                      ),
                    ),
                ],
              ],
            ),
          ),
        ],
      ),
    );
  }

  String _display(String label, String value) {
    if (label == 'วันปลูก') {
      final parsed = DateTime.tryParse(value);
      if (parsed != null) {
        return DateFormat('dd/MM/yyyy').format(parsed.toLocal());
      }
    }
    if (label == 'พื้นที่ (ไร่)' || label == 'ประมาณการ (ตัน)') {
      final number = double.tryParse(value);
      if (number != null) return NumberFormat('#,##0.##').format(number);
    }
    return value;
  }

  Widget _line(String label, String value) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 4),
      child: Text(
        '$label  ${value.isEmpty ? '-' : value}',
        style: const TextStyle(
          fontSize: 16,
          fontWeight: FontWeight.w600,
          color: Colors.black87,
        ),
      ),
    );
  }
}
