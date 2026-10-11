import 'package:flutter/foundation.dart' show immutable;
import 'package:flutter/painting.dart';

/// Where a figure's shapes land on the canvas: a unit is [scale] logical
/// pixels, from [origin].
@immutable
class FigureFrame {
  const FigureFrame(this.origin, this.scale);

  /// Units as they are: for a canvas already translated and scaled.
  static const units = FigureFrame(Offset.zero, 1);

  final Offset origin;
  final double scale;

  Offset at(double x, double y) => origin + Offset(x * scale, y * scale);
}

/// One shape of a body figure, in the figure's own units: x from 0 to 100
/// with the body's middle at 50, drawn on both sides when [mirrored]
/// (x → 100 − x). The two figures the app draws are built of these, so
/// they are drawn the same way: the muscle map's front and back (P8, a
/// 100 × 200 box, `muscle_map.dart`) and the thumbnail pictogram's lifter
/// (UX round 1, 100 × 100, `muscle_pictogram.dart`).
@immutable
sealed class FigureShape {
  const FigureShape({this.mirrored = true});

  final bool mirrored;

  /// The shape in [frame]: once, or [mirrored] on both sides.
  Iterable<Path> paths(FigureFrame frame) sync* {
    yield path(frame, flip: false);
    if (mirrored) yield path(frame, flip: true);
  }

  /// One side of it; [flip] is the mirror image.
  Path path(FigureFrame frame, {required bool flip});

  /// Paints it in [color]: filled, or for a [FigureLimb] stroked with round
  /// ends.
  void paint(Canvas canvas, FigureFrame frame, Color color) {
    final paint = Paint()
      ..color = color
      ..isAntiAlias = true;
    for (final p in paths(frame)) {
      canvas.drawPath(p, paint);
    }
  }

  static double _x(double x, bool flip) => flip ? 100 - x : x;
}

/// An ellipse centred on ([cx], [cy]) with radii [rx] and [ry].
final class FigureOval extends FigureShape {
  const FigureOval(this.cx, this.cy, this.rx, this.ry, {super.mirrored});
  final double cx, cy, rx, ry;

  @override
  Path path(FigureFrame frame, {required bool flip}) => Path()
    ..addOval(
      Rect.fromCenter(
        center: frame.at(FigureShape._x(cx, flip), cy),
        width: 2 * rx * frame.scale,
        height: 2 * ry * frame.scale,
      ),
    );
}

/// A rounded rectangle from ([l], [t]) to ([r], [b]).
final class FigureBox extends FigureShape {
  const FigureBox(this.l, this.t, this.r, this.b, this.radius, {super.mirrored});
  final double l, t, r, b, radius;

  @override
  Path path(FigureFrame frame, {required bool flip}) {
    final a = frame.at(flip ? 100 - r : l, t);
    final z = frame.at(flip ? 100 - l : r, b);
    return Path()..addRRect(RRect.fromRectAndRadius(Rect.fromPoints(a, z), Radius.circular(radius * frame.scale)));
  }
}

/// A closed polygon through [points].
final class FigurePoly extends FigureShape {
  const FigurePoly(this.points, {super.mirrored});
  final List<(double, double)> points;

  @override
  Path path(FigureFrame frame, {required bool flip}) =>
      Path()..addPolygon([for (final (x, y) in points) frame.at(FigureShape._x(x, flip), y)], true);
}

/// A limb: a line from ([x1], [y1]) to ([x2], [y2]), [width] units wide with
/// round ends. Its [path] is the line; [paint] strokes it.
final class FigureLimb extends FigureShape {
  const FigureLimb(this.x1, this.y1, this.x2, this.y2, this.width, {super.mirrored});
  final double x1, y1, x2, y2, width;

  @override
  Path path(FigureFrame frame, {required bool flip}) {
    final a = frame.at(FigureShape._x(x1, flip), y1);
    final z = frame.at(FigureShape._x(x2, flip), y2);
    return Path()
      ..moveTo(a.dx, a.dy)
      ..lineTo(z.dx, z.dy);
  }

  @override
  void paint(Canvas canvas, FigureFrame frame, Color color) {
    final paint = Paint()
      ..color = color
      ..style = PaintingStyle.stroke
      ..strokeWidth = width * frame.scale
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round
      ..isAntiAlias = true;
    for (final p in paths(frame)) {
      canvas.drawPath(p, paint);
    }
  }
}
