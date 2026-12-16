import 'package:flutter/material.dart';

import 'package:brr/features/all_areas_map/viewmodels/all_areas_map_viewmodel.dart';

class AreaFilterBar extends StatefulWidget {
  const AreaFilterBar({super.key, required this.vm});

  final AllAreasMapViewModel vm;

  @override
  State<AreaFilterBar> createState() => _AreaFilterBarState();
}

class _AreaFilterBarState extends State<AreaFilterBar> {
  late final TextEditingController _search;

  @override
  void initState() {
    super.initState();
    _search = TextEditingController(text: widget.vm.searchText);
  }

  @override
  void dispose() {
    _search.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final vm = widget.vm;
    return Material(
      color: Colors.grey.shade200,
      elevation: 2,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(12, 8, 12, 10),
        child: Column(
          children: [
            TextField(
              controller: _search,
              textInputAction: TextInputAction.search,
              style: const TextStyle(fontSize: 16, color: Colors.black),
              decoration: InputDecoration(
                hintText: 'ค้นหารหัสแปลง หรือชื่อชาวไร่',
                hintStyle: const TextStyle(fontSize: 16, color: Colors.black87),
                filled: true,
                fillColor: Colors.white,
                isDense: true,
                suffixIcon: IconButton(
                  tooltip: 'ค้นหา',
                  onPressed: () => vm.search(_search.text),
                  icon: const Icon(Icons.search, color: Colors.black87),
                ),
                border: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(10),
                ),
              ),
              onSubmitted: vm.search,
            ),
            const SizedBox(height: 8),
            Row(
              children: [
                Expanded(
                  child: _Dropdown(
                    label: 'ปีการผลิต',
                    value: vm.yearId,
                    items: [for (final year in vm.years) (year.id, year.name)],
                    onChanged: (id) {
                      if (id != null) vm.selectYear(id);
                    },
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: _Dropdown(
                    label: 'เขต',
                    value: vm.zoneId ?? '',
                    items: [
                      ('', 'ทั้งหมด'),
                      for (final zone in vm.zones) (zone.id, zone.name),
                    ],
                    onChanged: vm.selectZone,
                  ),
                ),
              ],
            ),
            const SizedBox(height: 8),
            Row(
              children: [
                Expanded(
                  child: _Dropdown(
                    label: 'สถานะอนุมัติ',
                    value: vm.approveSts ?? '',
                    items: [('', 'ทั้งหมด'), ...vm.approveOptions],
                    onChanged: vm.selectApprove,
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: _Dropdown(
                    label: 'ประเภทอ้อย',
                    value: vm.mainPlantCategory ?? '',
                    items: [('', 'ทั้งหมด'), ...vm.plantOptions],
                    onChanged: vm.selectPlantCategory,
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

class _Dropdown extends StatelessWidget {
  const _Dropdown({
    required this.label,
    required this.value,
    required this.items,
    required this.onChanged,
  });

  final String label;
  final String? value;
  final List<(String, String)> items;
  final ValueChanged<String?> onChanged;

  @override
  Widget build(BuildContext context) {
    final ids = {for (final item in items) item.$1};
    final selected = value != null && ids.contains(value) ? value : null;
    return InputDecorator(
      decoration: InputDecoration(
        labelText: label,
        labelStyle: const TextStyle(fontSize: 15, color: Colors.black87),
        filled: true,
        fillColor: Colors.white,
        isDense: true,
        border: OutlineInputBorder(borderRadius: BorderRadius.circular(10)),
        contentPadding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
      ),
      child: DropdownButtonHideUnderline(
        child: DropdownButton<String>(
          isExpanded: true,
          value: selected,
          items: [
            for (final item in items)
              DropdownMenuItem(
                value: item.$1,
                child: Text(
                  item.$2,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    fontSize: 15,
                    fontWeight: FontWeight.w600,
                    color: Colors.black,
                  ),
                ),
              ),
          ],
          onChanged: onChanged,
        ),
      ),
    );
  }
}
