import 'package:flutter/material.dart';

class MapLegendCard extends StatelessWidget {
  const MapLegendCard({super.key});

  @override
  Widget build(BuildContext context) {
    return Material(
      color: Colors.grey.shade200,
      elevation: 2,
      borderRadius: BorderRadius.circular(12),
      child: const Padding(
        padding: EdgeInsets.fromLTRB(14, 12, 14, 12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(
              'สีของแปลง',
              style: TextStyle(
                fontSize: 16,
                fontWeight: FontWeight.w700,
                color: Colors.black,
              ),
            ),
            SizedBox(height: 8),
            _LegendRow(color: Colors.green, label: 'อ้อยปลูกใหม่'),
            _LegendRow(color: Colors.yellow, label: 'อ้อยตอ'),
            _LegendRow(color: Colors.red, label: 'สถานะพิเศษ'),
            _LegendRow(color: Color(0xFF424242), label: 'อื่น ๆ'),
          ],
        ),
      ),
    );
  }
}

class _LegendRow extends StatelessWidget {
  const _LegendRow({required this.color, required this.label});

  final Color color;
  final String label;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 6),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Container(
            width: 18,
            height: 18,
            decoration: BoxDecoration(
              color: color.withValues(alpha: 0.7),
              border: Border.all(color: Colors.white, width: 2),
              borderRadius: BorderRadius.circular(4),
            ),
          ),
          const SizedBox(width: 8),
          Text(
            label,
            style: const TextStyle(
              fontSize: 15,
              fontWeight: FontWeight.w600,
              color: Colors.black87,
            ),
          ),
        ],
      ),
    );
  }
}
