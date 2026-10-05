import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';

/// Phones stay portrait; tablets (shortest side >= 600) may rotate freely.
/// Decided from the laid-out window, so it's right on tablets, foldables
/// (which change size when unfolded) and in split-screen.
class OrientationPolicy extends StatefulWidget {
  const OrientationPolicy({super.key, required this.child});
  final Widget child;

  @override
  State<OrientationPolicy> createState() => _OrientationPolicyState();
}

class _OrientationPolicyState extends State<OrientationPolicy> {
  bool? _isTablet;

  @override
  Widget build(BuildContext context) {
    final shortest = MediaQuery.sizeOf(context).shortestSide;
    if (shortest > 0) {
      final tablet = shortest >= 600;
      if (tablet != _isTablet) {
        _isTablet = tablet;
        SystemChrome.setPreferredOrientations(
          tablet ? const [] : const [DeviceOrientation.portraitUp],
        );
      }
    }
    return widget.child;
  }
}
