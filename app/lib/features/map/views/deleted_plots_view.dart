import 'package:flutter/material.dart';
import 'package:iconsax/iconsax.dart';
import 'package:provider/provider.dart';

import 'package:brr/app_di.dart';
import 'package:brr/core/theme/app_theme.dart';
import 'package:brr/core/utils/thai_date.dart';
import 'package:brr/core/widgets/brr_app_bar.dart';
import 'package:brr/core/widgets/error_retry_view.dart';
import 'package:brr/features/map/models/deleted_plot.dart';
import 'package:brr/features/map/viewmodels/deleted_plots_viewmodel.dart';

/// แปลงที่ถูกลบ — เฉพาะเจ้าหน้าที่ (เมนูซ่อนไว้ + backend ตอบ 403 อีกชั้น)
/// กู้คืนแล้วแปลงกลับขึ้นแผนที่แปลงทั้งหมดทันที (write-through) ไม่ต้องรอซิงก์
class DeletedPlotsView extends StatelessWidget {
  const DeletedPlotsView({super.key});

  @override
  Widget build(BuildContext context) {
    return ChangeNotifierProvider(
      create: (ctx) => createDeletedPlotsViewModel(ctx)..load(),
      child: const _Body(),
    );
  }
}

class _Body extends StatelessWidget {
  const _Body();

  Future<void> _confirmRestore(
    BuildContext context,
    DeletedPlotsViewModel vm,
    DeletedPlot plot,
  ) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('กู้คืนแปลงนี้?'),
        content: Text(
          'แปลง "${plot.name}" ของ ${plot.farmerName.isEmpty ? '-' : plot.farmerName} '
          'จะกลับขึ้นแผนที่ พร้อมกิจกรรม/ผลผลิตเดิมของแปลง',
          style: const TextStyle(fontSize: 16),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(false),
            child: const Text('ยกเลิก'),
          ),
          FilledButton(
            style: FilledButton.styleFrom(
              backgroundColor: AppColors.green,
              minimumSize: const Size(0, 44),
              padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 10),
            ),
            onPressed: () => Navigator.of(ctx).pop(true),
            child: const Text('กู้คืน'),
          ),
        ],
      ),
    );
    if (ok != true || !context.mounted) return;
    final error = await vm.restore(plot);
    if (!context.mounted) return;
    if (error == null) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text('กู้คืน "${plot.name}" แล้ว แปลงกลับขึ้นแผนที่ทันที'),
          backgroundColor: AppColors.green,
        ),
      );
      return;
    }
    await showDialog<void>(
      context: context,
      builder: (ctx) => AlertDialog(
        icon: Icon(
          error.overlap ? Iconsax.layer : Iconsax.warning_2,
          color: Colors.red,
          size: 40,
        ),
        title: Text(error.overlap ? 'มีแปลงอื่นทับพื้นที่เดิม' : 'กู้คืนไม่ได้'),
        content: Text(error.message, style: const TextStyle(fontSize: 16)),
        actions: [
          FilledButton(
            style: FilledButton.styleFrom(
              minimumSize: const Size(0, 44),
              padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 10),
            ),
            onPressed: () => Navigator.of(ctx).pop(),
            child: const Text('ตกลง'),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final vm = context.watch<DeletedPlotsViewModel>();
    return Scaffold(
      appBar: brrAppBar('แปลงที่ถูกลบ'),
      body: Builder(
        builder: (context) {
          if (vm.loading && vm.items.isEmpty) {
            return const Center(child: CircularProgressIndicator());
          }
          if (vm.error != null && vm.items.isEmpty) {
            return ErrorRetryView(vm.error!, onRetry: vm.load);
          }
          if (vm.items.isEmpty) {
            return RefreshIndicator(
              onRefresh: vm.load,
              child: ListView(
                children: const [
                  SizedBox(height: 120),
                  Icon(Iconsax.trash, size: 56, color: Colors.black26),
                  SizedBox(height: 12),
                  Center(
                    child: Text(
                      'ไม่มีแปลงที่ถูกลบ',
                      style: TextStyle(fontSize: 17, color: Colors.black54),
                    ),
                  ),
                ],
              ),
            );
          }
          return RefreshIndicator(
            onRefresh: vm.load,
            child: ListView.separated(
              padding: const EdgeInsets.all(16),
              itemCount: vm.items.length,
              separatorBuilder: (_, _) => const SizedBox(height: 10),
              itemBuilder: (context, i) {
                final plot = vm.items[i];
                final busy = vm.restoringId == plot.id;
                return Card(
                  child: Padding(
                    padding: const EdgeInsets.fromLTRB(16, 12, 12, 12),
                    child: Row(
                      children: [
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                plot.name.isEmpty ? '(ไม่มีชื่อแปลง)' : plot.name,
                                style: const TextStyle(
                                  fontSize: 17,
                                  fontWeight: FontWeight.bold,
                                ),
                              ),
                              const SizedBox(height: 4),
                              Text(
                                'ชาวไร่: ${plot.farmerName.isEmpty ? plot.farmerUsername : plot.farmerName}',
                                style: const TextStyle(fontSize: 15),
                              ),
                              Text(
                                'ปีการผลิต ${plot.season.isEmpty ? '-' : plot.season} · '
                                '${plot.areaRai.toStringAsFixed(2)} ไร่'
                                '${plot.published ? '' : ' · รออนุมัติ'}',
                                style: const TextStyle(
                                  fontSize: 14,
                                  color: Colors.black54,
                                ),
                              ),
                              if (plot.deletedAt != null)
                                Text(
                                  'ลบเมื่อ ${formatThaiDateTime(plot.deletedAt!)}',
                                  style: const TextStyle(
                                    fontSize: 14,
                                    color: Colors.black54,
                                  ),
                                ),
                            ],
                          ),
                        ),
                        const SizedBox(width: 8),
                        FilledButton.icon(
                          style: FilledButton.styleFrom(
                            backgroundColor: AppColors.green,
                            minimumSize: const Size(0, 44),
                            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
                          ),
                          onPressed: vm.restoring
                              ? null
                              : () => _confirmRestore(context, vm, plot),
                          icon: busy
                              ? const SizedBox(
                                  width: 16,
                                  height: 16,
                                  child: CircularProgressIndicator(
                                    strokeWidth: 2,
                                    color: Colors.white,
                                  ),
                                )
                              : const Icon(Iconsax.refresh, size: 18),
                          label: const Text('กู้คืน'),
                        ),
                      ],
                    ),
                  ),
                );
              },
            ),
          );
        },
      ),
    );
  }
}
