import 'package:flutter/widgets.dart';

/// รอจน transition ของ route นี้จบ แล้วค่อย [onSettled]
///
/// สร้าง GoogleMap ระหว่างหน้ากำลังเลื่อนทำให้เฟรมตกบน Android
/// (platform view ไม่เลื่อนตามเฟรม) คืนฟังก์ชันยกเลิกสำหรับ dispose
VoidCallback mountMapAfterTransition(
  BuildContext context,
  VoidCallback onSettled,
) {
  final anim = ModalRoute.of(context)?.animation;
  if (anim == null || anim.status == AnimationStatus.completed) {
    var cancelled = false;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!cancelled) onSettled();
    });
    return () => cancelled = true;
  }
  void listener(AnimationStatus status) {
    if (status != AnimationStatus.completed) return;
    anim.removeStatusListener(listener);
    onSettled();
  }

  anim.addStatusListener(listener);
  return () => anim.removeStatusListener(listener);
}
