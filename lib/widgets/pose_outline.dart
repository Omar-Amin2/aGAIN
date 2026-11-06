import 'package:flutter/material.dart';

import '../l10n/l10n.dart';
import '../models/checkin.dart';
import '../theme/app_palette.dart';

/// What to do for [pose]'s photo, in a line.
String poseHowTo(PhotoPose pose) => switch (pose) {
  PhotoPose.front => tr('Face the camera'),
  PhotoPose.side => tr('Turn your right side to the camera'),
  PhotoPose.back => tr('Turn your back to the camera'),
};

/// What every pose photo needs, so this week's matches last week's.
String get poseTips =>
    tr('Arms a little away from your body, your whole body in the photo, the same light as last time.');

/// "Front", "Side", "Back".
String poseName(PhotoPose pose) => switch (pose) {
  PhotoPose.front => tr('Front'),
  PhotoPose.side => tr('Side'),
  PhotoPose.back => tr('Back'),
};

/// "No front photo": where [pose]'s photo would be.
String poseMissing(PhotoPose pose) => switch (pose) {
  PhotoPose.front => tr('No front photo'),
  PhotoPose.side => tr('No side photo'),
  PhotoPose.back => tr('No back photo'),
};

/// A standing figure in outline, as the camera should see it for [pose]: from
/// the front or back, arms a little away from the body, or from the side.
/// Drawn, not a picture, so it follows the theme.
class PoseOutline extends StatelessWidget {
  const PoseOutline({super.key, required this.pose, this.height = 220});

  final PhotoPose pose;
  final double height;

  @override
  Widget build(BuildContext context) => Semantics(
        label: poseHowTo(pose),
        child: SizedBox(
          height: height,
          width: height * 0.55,
          child: CustomPaint(painter: _PosePainter(pose, context.palette.accentText)),
        ),
      );
}

class _PosePainter extends CustomPainter {
  _PosePainter(this.pose, this.color);

  final PhotoPose pose;
  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    final w = size.width, h = size.height;
    final paint = Paint()
      ..color = color
      ..style = PaintingStyle.stroke
      ..strokeWidth = 3
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round;
    final cx = w / 2;
    final head = h * 0.07;
    canvas.drawCircle(Offset(cx, head + 2), head, paint);
    final neck = head * 2 + 2;
    if (pose == PhotoPose.side) {
      // Seen from the side: a narrow body, the arm down along it.
      final body = Path()
        ..moveTo(cx - w * 0.08, neck)
        ..quadraticBezierTo(cx - w * 0.16, h * 0.3, cx - w * 0.1, h * 0.55)
        ..lineTo(cx - w * 0.08, h * 0.97)
        ..moveTo(cx + w * 0.08, neck)
        ..quadraticBezierTo(cx + w * 0.16, h * 0.32, cx + w * 0.1, h * 0.55)
        ..lineTo(cx + w * 0.06, h * 0.97)
        ..moveTo(cx, neck + h * 0.04)
        ..lineTo(cx + w * 0.02, h * 0.52);
      canvas.drawPath(body, paint);
      return;
    }
    // Front or back: shoulders, arms a little out, legs apart.
    final sh = w * 0.26;
    final body = Path()
      ..moveTo(cx - sh, neck + h * 0.03)
      ..lineTo(cx + sh, neck + h * 0.03)
      // The trunk.
      ..moveTo(cx - sh * 0.8, neck + h * 0.03)
      ..lineTo(cx - sh * 0.6, h * 0.52)
      ..lineTo(cx + sh * 0.6, h * 0.52)
      ..lineTo(cx + sh * 0.8, neck + h * 0.03)
      // The arms, away from the body.
      ..moveTo(cx - sh, neck + h * 0.03)
      ..lineTo(cx - sh * 1.55, h * 0.52)
      ..moveTo(cx + sh, neck + h * 0.03)
      ..lineTo(cx + sh * 1.55, h * 0.52)
      // The legs.
      ..moveTo(cx - sh * 0.5, h * 0.52)
      ..lineTo(cx - sh * 0.65, h * 0.97)
      ..moveTo(cx + sh * 0.5, h * 0.52)
      ..lineTo(cx + sh * 0.65, h * 0.97);
    canvas.drawPath(body, paint);
    if (pose == PhotoPose.back) {
      // The spine, so back reads as back.
      canvas.drawLine(Offset(cx, neck + h * 0.05), Offset(cx, h * 0.48), paint..strokeWidth = 1.5);
    }
  }

  @override
  bool shouldRepaint(_PosePainter old) => old.pose != pose || old.color != color;
}
