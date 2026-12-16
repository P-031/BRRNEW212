part of 'plot_activities_view.dart';

/// แถบตัวกรองหน้าค้นหา + popup เลือกค่า — method ของ _BodyState
extension _PlotActivitiesFilters on _BodyState {
  /// ตัวเลือกเด้งเป็น popup กลางจอ — เลือกได้หลายค่า (toggle)
  /// "ทั้งหมด" = ล้าง selection; กด "เสร็จ" หรือแตะพื้นหลังเพื่อปิด
  Future<void> _pickMulti<T>({
    required String label,
    required Set<T> selected,
    required Map<T, String> options,
    required ValueChanged<Set<T>> onChanged,
  }) {
    return showDialog<void>(
      context: context,
      builder: (ctx) {
        // query อยู่นอก StatefulBuilder — ไม่งั้นโดน reset ทุก rebuild
        var query = '';
        return StatefulBuilder(
          builder: (ctx, setSheet) {
            // ตรงก่อน — ไม่เจอค่อยหาคำใกล้เคียง (helper กลาง)
            final filtered = fuzzySearch(
              options.entries,
              query,
              (e) => e.value,
            );
            void toggle(T key) {
              setSheet(() {
                if (selected.contains(key)) {
                  selected.remove(key);
                } else {
                  selected.add(key);
                }
              });
              onChanged(selected); // อัปเดตข้อความบนช่องใน filter sheet
            }

            Widget tile(String text, bool on, VoidCallback onTap) => Padding(
              padding: const EdgeInsets.fromLTRB(12, 0, 12, 8),
              child: InkWell(
                borderRadius: BorderRadius.circular(12),
                onTap: onTap, // toggle เฉยๆ ไม่ปิด dialog
                child: Container(
                  width: double.infinity,
                  padding: const EdgeInsets.symmetric(
                    horizontal: 14,
                    vertical: 14,
                  ),
                  decoration: BoxDecoration(
                    color: on ? const Color(0xFFE8F5E9) : Colors.white,
                    borderRadius: BorderRadius.circular(12),
                    border: Border.all(
                      color: on ? AppColors.green : const Color(0xFFDDDDDD),
                      width: on ? 1.5 : 1,
                    ),
                  ),
                  child: Row(
                    children: [
                      Expanded(
                        child: Text(
                          text,
                          style: TextStyle(
                            fontSize: 19,
                            fontWeight: on ? FontWeight.w700 : FontWeight.w400,
                            color: on ? AppColors.green : Colors.black87,
                          ),
                        ),
                      ),
                      if (on)
                        const Icon(
                          Iconsax.tick_circle,
                          color: AppColors.green,
                          size: 24,
                        ),
                    ],
                  ),
                ),
              ),
            );
            return Dialog(
              backgroundColor: Colors.white,
              insetPadding: const EdgeInsets.symmetric(
                horizontal: 24,
                vertical: 24,
              ),
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(16),
              ),
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxHeight: 480),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Padding(
                      padding: const EdgeInsets.fromLTRB(20, 14, 8, 6),
                      child: Row(
                        children: [
                          Expanded(
                            child: Text(
                              label,
                              style: const TextStyle(
                                fontSize: 21,
                                fontWeight: FontWeight.w700,
                              ),
                            ),
                          ),
                          TextButton(
                            onPressed: () => Navigator.of(ctx).pop(),
                            child: const Text(
                              'เสร็จ',
                              style: TextStyle(
                                fontSize: 17,
                                fontWeight: FontWeight.w700,
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                    const Divider(height: 1),
                    Padding(
                      padding: const EdgeInsets.fromLTRB(12, 10, 12, 2),
                      child: TextField(
                        textAlign: TextAlign.start,
                        style: const TextStyle(fontSize: 18),
                        onChanged: (q) => setSheet(() => query = q),
                        decoration: InputDecoration(
                          hintText: 'ค้นหา',
                          hintStyle: const TextStyle(fontSize: 17),
                          prefixIcon: const Icon(Iconsax.search_normal),
                          isDense: true,
                          border: OutlineInputBorder(
                            borderRadius: BorderRadius.circular(10),
                          ),
                        ),
                      ),
                    ),
                    Flexible(
                      child: ListView(
                        shrinkWrap: true,
                        padding: const EdgeInsets.only(top: 12),
                        children: [
                          tile('ทั้งหมด', selected.isEmpty, () {
                            setSheet(() => selected.clear());
                            onChanged(selected);
                          }),
                          for (final e in filtered)
                            tile(
                              e.value,
                              selected.contains(e.key),
                              () => toggle(e.key),
                            ),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
            );
          },
        );
      },
    );
  }

  Future<void> _commitFilters(
    PlotActivitiesViewModel vm, {
    Set<String?>? years,
    Set<String>? zones,
    Set<String>? caneTypes,
    Set<bool>? planted,
    Set<String>? groupKinds,
  }) {
    vm.applyFilters(
      years: years ?? {...vm.years},
      zones: zones ?? {...vm.zones},
      caneTypes: caneTypes ?? {...vm.caneTypes},
      planted: planted ?? {...vm.planted},
      groupKinds: groupKinds ?? {...vm.groupKinds},
    );
    return Future.value();
  }

  String _setLabel(Set<String> values) {
    if (values.isEmpty) return 'ทั้งหมด';
    if (values.length == 1) return values.first;
    return 'เลือกแล้ว ${values.length}';
  }

  Widget _filterPanel(PlotActivitiesViewModel vm) {
    final yearText = vm.years.isEmpty
        ? 'ทั้งหมด'
        : vm.years.length == 1
        ? (vm.years.first ?? 'ไม่มีปีการผลิต')
        : 'เลือกแล้ว ${vm.years.length}';
    final plantedText = vm.planted.length == 1
        ? (vm.planted.contains(true) ? 'ปลูกแล้ว' : 'ยังไม่ปลูก')
        : 'ทั้งหมด';
    final cutOn = vm.groupKinds.contains('harvest');
    final keepOn = vm.groupKinds.contains('maintain');
    return Padding(
      padding: const EdgeInsets.fromLTRB(12, 8, 12, 0),
      child: Column(
        children: [
          _filterRow(
            _filterCell(
              Iconsax.calendar_1,
              vm.years.isEmpty ? 'ปีการผลิต: ทั้งหมด' : 'ปีการผลิต $yearText',
              vm.years.isNotEmpty,
              () async {
                final next = {...vm.years};
                await _pickMulti<String?>(
                  label: 'ปีการผลิต',
                  selected: next,
                  options: {
                    null: 'ไม่มีปีการผลิต',
                    for (final y in vm.yearOptions) y: y,
                  },
                  onChanged: (_) {},
                );
                if (!mounted) return;
                await _commitFilters(vm, years: next);
              },
            ),
            _filterCell(
              Iconsax.location,
              'เขต: ${_setLabel(vm.zones)}',
              vm.zones.isNotEmpty,
              () async {
                final next = {...vm.zones};
                await _pickMulti<String>(
                  label: 'เขต',
                  selected: next,
                  options: {for (final z in vm.zoneOptions) z: z},
                  onChanged: (_) {},
                );
                if (!mounted) return;
                await _commitFilters(vm, zones: next);
              },
            ),
          ),
          const SizedBox(height: 8),
          _filterRow(
            _filterCell(
              Iconsax.hierarchy,
              'ประเภทปลูก: ${_setLabel(vm.caneTypes)}',
              vm.caneTypes.isNotEmpty,
              () async {
                final next = {...vm.caneTypes};
                await _pickMulti<String>(
                  label: 'ประเภทปลูก',
                  selected: next,
                  options: {for (final t in vm.caneTypeOptions) t: t},
                  onChanged: (_) {},
                );
                if (!mounted) return;
                await _commitFilters(vm, caneTypes: next);
              },
            ),
            _filterCell(
              Iconsax.tree,
              'สถานะปลูก: $plantedText',
              vm.planted.isNotEmpty,
              () async {
                final next = {...vm.planted};
                await _pickMulti<bool>(
                  label: 'สถานะปลูก',
                  selected: next,
                  options: const {true: 'ปลูกแล้ว', false: 'ยังไม่ปลูก'},
                  onChanged: (_) {},
                );
                if (!mounted) return;
                await _commitFilters(vm, planted: next);
              },
            ),
          ),
          const SizedBox(height: 8),
          _filterRow(
            _filterCell(
              Iconsax.people,
              'กลุ่มตัด: ${cutOn ? 'กลุ่มตัด' : 'ทั้งหมด'}',
              cutOn,
              () async {
                final next = {...vm.groupKinds};
                final cut = next.contains('harvest') ? {'harvest'} : <String>{};
                await _pickMulti<String>(
                  label: 'กลุ่มตัด',
                  selected: cut,
                  options: const {'harvest': 'กลุ่มตัด'},
                  onChanged: (_) {},
                );
                if (!mounted) return;
                if (cut.contains('harvest')) {
                  next.add('harvest');
                } else {
                  next.remove('harvest');
                }
                await _commitFilters(vm, groupKinds: next);
              },
            ),
            _filterCell(
              Iconsax.people,
              'กลุ่มบำรุง: ${keepOn ? 'กลุ่มบำรุง' : 'ทั้งหมด'}',
              keepOn,
              () async {
                final next = {...vm.groupKinds};
                final keep = next.contains('maintain')
                    ? {'maintain'}
                    : <String>{};
                await _pickMulti<String>(
                  label: 'กลุ่มบำรุง',
                  selected: keep,
                  options: const {'maintain': 'กลุ่มบำรุง'},
                  onChanged: (_) {},
                );
                if (!mounted) return;
                if (keep.contains('maintain')) {
                  next.add('maintain');
                } else {
                  next.remove('maintain');
                }
                await _commitFilters(vm, groupKinds: next);
              },
            ),
          ),
          InkWell(
            onTap: vm.toggleShowRoots,
            child: Padding(
              padding: const EdgeInsets.symmetric(vertical: 6),
              child: Row(
                children: [
                  Icon(
                    vm.showRoots
                        ? Icons.check_box
                        : Icons.check_box_outline_blank,
                    color: vm.showRoots ? AppColors.green : Colors.black87,
                    size: 26,
                  ),
                  const SizedBox(width: 6),
                  Text(
                    'แสดงรูท ${vm.rootLabelCount}',
                    style: const TextStyle(
                      fontSize: 16,
                      fontWeight: FontWeight.w500,
                      color: Colors.black87,
                    ),
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _filterRow(Widget a, Widget b) => Row(
    children: [
      Expanded(child: a),
      const SizedBox(width: 8),
      Expanded(child: b),
    ],
  );

  Widget _filterCell(
    IconData icon,
    String label,
    bool active,
    VoidCallback onTap,
  ) {
    final border = active ? const Color(0xFF1565C0) : const Color(0xFFBDBDBD);
    return Material(
      color: Colors.white,
      borderRadius: BorderRadius.circular(12),
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(12),
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 8),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(12),
            border: Border.all(color: border, width: active ? 1.5 : 1),
          ),
          child: Row(
            children: [
              Icon(icon, size: 18, color: AppColors.green),
              const SizedBox(width: 4),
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
              const Icon(Iconsax.arrow_down_1, size: 16, color: Colors.black87),
            ],
          ),
        ),
      ),
    );
  }
}
