import 'package:flutter/material.dart';
import 'package:iconsax/iconsax.dart';

import 'package:brr/core/widgets/result_dialog.dart';
import 'package:brr/features/home/views/home_view.dart';
import 'package:brr/features/map/viewmodels/failed_edits_viewmodel.dart';
import 'package:brr/features/menu/views/menu_view.dart';
import 'package:brr/features/parcel_status/views/parcel_status_view.dart';

/// Root scaffold after sign-in — swaps the body between three tabs.
/// Bottom nav matches the home cards: grey.shade200 bar, selected
/// tab is the app's deep green.
class MainView extends StatefulWidget {
  const MainView({super.key});

  @override
  State<MainView> createState() => _MainViewState();
}

class _MainViewState extends State<MainView> {
  int _index = 0;
  int _prevFailed = 0;

  @override
  void initState() {
    super.initState();
    FailedEditsViewModel.countListenable.addListener(_onFailedEdits);
  }

  @override
  void dispose() {
    FailedEditsViewModel.countListenable.removeListener(_onFailedEdits);
    super.dispose();
  }

  /// เตือนทันทีที่มี PATCH โดน server ปฏิเสธ — เดิมผู้ใช้ต้อง
  /// เปิดเมนูเองถึงจะเห็น badge; เตือนเฉพาะตอนจำนวนเพิ่ม
  /// (retry/discard ลดลงไม่ต้องแจ้ง)
  void _onFailedEdits() {
    final n = FailedEditsViewModel.countListenable.value;
    if (n > _prevFailed && mounted) {
      showResultDialog(
        context,
        success: false,
        title: 'มีการแก้ไขที่ส่งไม่สำเร็จ',
        message: 'ตรวจสอบได้ในเมนู',
      );
    }
    _prevFailed = n;
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body: IndexedStack(
        index: _index,
        children: [
          const HomeView(),
          const ParcelStatusView(),
          const MenuView(),
        ],
      ),
      bottomNavigationBar: SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(20, 0, 20, 10),
          child: Container(
            padding: const EdgeInsets.all(6),
            decoration: BoxDecoration(
              color: Colors.grey.shade200,
              borderRadius: BorderRadius.circular(28),
              border: Border.all(color: Colors.grey.shade400),
            ),
            child: Row(
              children: [
                _navItem(0, Iconsax.home, 'หน้าหลัก'),
                _navItem(1, Iconsax.document_text, 'สถานะแปลง'),
                _navItem(2, Iconsax.element_3, 'เมนู'),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _navItem(int index, IconData icon, String label) {
    final selected = _index == index;
    return Expanded(
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 4),
        child: Material(
          color: selected ? const Color(0xFF173F2A) : Colors.transparent,
          borderRadius: BorderRadius.circular(22),
          child: InkWell(
            onTap: () => setState(() => _index = index),
            borderRadius: BorderRadius.circular(22),
            child: Padding(
              padding: const EdgeInsets.symmetric(vertical: 8, horizontal: 4),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(
                    icon,
                    size: 24,
                    color: selected ? Colors.white : Colors.black87,
                  ),
                  const SizedBox(height: 2),
                  FittedBox(
                    fit: BoxFit.scaleDown,
                    child: Text(
                      label,
                      maxLines: 1,
                      style: TextStyle(
                        fontSize: 15,
                        fontWeight: FontWeight.w500,
                        color: selected ? Colors.white : Colors.black87,
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}
