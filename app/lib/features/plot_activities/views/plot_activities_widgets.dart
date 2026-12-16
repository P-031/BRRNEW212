part of 'plot_activities_view.dart';

/// widget ย่อยของหน้ากิจกรรมแปลง — การ์ดแปลง/skeleton/ปุ่มเลือก/
/// error state แยกออกจากไฟล์หลักให้ _BodyState อ่านสั้นลง

class _PlotCard extends StatelessWidget {
  const _PlotCard({
    required this.item,
    required this.selected,
    required this.showRoot,
    required this.onSelect,
    required this.onTap,
  });

  final PlotListItem item;
  final bool selected;
  final bool showRoot;
  final VoidCallback onSelect;

  /// แตะตัวการ์ด — เลือกแปลงให้แผนที่ย่อซูมไปหา
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final p = item;
    final rai = p.areaSqm == null
        ? '-'
        : '${(p.areaSqm! / 1600).toStringAsFixed(2)} ไร่';
    return Card(
      margin: const EdgeInsets.only(bottom: 8),
      elevation: 0,
      color: const Color(0xFFF2F2F2),
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(12),
        side: BorderSide(
          color: selected ? AppColors.gold : const Color(0xFFE0E0E0),
          width: selected ? 2 : 1,
        ),
      ),
      child: InkWell(
        borderRadius: BorderRadius.circular(12),
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(8, 8, 8, 8),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.center,
            children: [
              ParcelOutline(points: p.points),
              const SizedBox(width: 10),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      p.name,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        fontSize: 16,
                        fontWeight: FontWeight.w700,
                        color: Colors.black,
                      ),
                    ),
                    Text(
                      rai,
                      style: const TextStyle(
                        fontSize: 15,
                        fontWeight: FontWeight.w700,
                        color: AppColors.green,
                      ),
                    ),
                    if (showRoot && p.rootNo != null && p.rootNo!.isNotEmpty)
                      Text(
                        'รูท ${p.rootNo}',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                          fontSize: 15,
                          color: Colors.black87,
                        ),
                      ),
                    Text(
                      'รหัสชาวไร่: ${p.farmerCode ?? '-'}',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        fontSize: 15,
                        color: Colors.black87,
                      ),
                    ),
                    Text(
                      'ชื่อชาวไร่: ${p.farmerName ?? '-'}',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        fontSize: 15,
                        color: Colors.black87,
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 6),
              _SelectButton(onPressed: onSelect),
            ],
          ),
        ),
      ),
    );
  }
}

/// skeleton การ์ดแปลง — รูปทรง/ตำแหน่งเดียวกับ _PlotCard จริง:
/// thumb 92×92 ซ้าย / ชื่อ + 3 บรรทัดข้อมูล + พื้นที่ชิดขวา /
/// ปุ่มเลือกกึ่งกลางขวา
class _PlotCardSkeleton extends StatelessWidget {
  const _PlotCardSkeleton();

  @override
  Widget build(BuildContext context) {
    return Card(
      margin: const EdgeInsets.only(bottom: 8),
      elevation: 0,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(12),
        side: const BorderSide(color: Color(0xFFE0E0E0)),
      ),
      child: const Padding(
        padding: EdgeInsets.all(8),
        child: Row(
          children: [
            SkelBox(width: 92, height: 92, radius: 10),
            SizedBox(width: 10),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  SkelLine(width: 160, height: 16),
                  SizedBox(height: 8),
                  SkelLine(width: 80),
                  SizedBox(height: 6),
                  SkelLine(width: 120),
                  SizedBox(height: 6),
                  SkelLine(width: 140),
                ],
              ),
            ),
            SizedBox(width: 6),
            SkelBox(width: 72, height: 40, radius: 12),
          ],
        ),
      ),
    );
  }
}

/// ปุ่มเลือก — นิ่งเดิมตลอด (ไม่มี animation) เขียวทึบ "เลือก"
/// กดแล้วเด้งไปแผนที่เต็มจอแสดงข้อมูลแปลงนั้น
class _SelectButton extends StatelessWidget {
  const _SelectButton({required this.onPressed});

  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) {
    return FilledButton(
      onPressed: onPressed,
      style: FilledButton.styleFrom(
        backgroundColor: AppColors.green,
        // theme ใช้ Size.fromHeight(52) = กว้าง infinity
        // ปุ่มนี้อยู่ใน Row — กว้าง infinity ทำให้การ์ดเลย์เอาต์ไม่ผ่าน
        // แล้ว list ทั้งก้อนไม่โชว์
        minimumSize: const Size(72, 48),
        tapTargetSize: MaterialTapTargetSize.shrinkWrap,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
        textStyle: const TextStyle(fontSize: 17, fontWeight: FontWeight.w700),
      ),
      child: const Text('เลือก'),
    );
  }
}

class _ErrorState extends StatelessWidget {
  const _ErrorState({required this.message, required this.onRetry});

  final String message;
  final VoidCallback onRetry;

  @override
  Widget build(BuildContext context) => Center(
    child: Padding(
      padding: const EdgeInsets.all(24),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          const Icon(Iconsax.warning_2, size: 56, color: Colors.black38),
          const SizedBox(height: 12),
          Text(
            message,
            textAlign: TextAlign.center,
            style: const TextStyle(fontSize: 16),
          ),
          const SizedBox(height: 16),
          SizedBox(
            width: double.infinity,
            child: FilledButton(
              onPressed: onRetry,
              style: FilledButton.styleFrom(
                backgroundColor: AppColors.green,
                padding: const EdgeInsets.symmetric(vertical: 14),
              ),
              child: const Text('ลองอีกครั้ง', style: TextStyle(fontSize: 18)),
            ),
          ),
        ],
      ),
    ),
  );
}
