import 'package:flutter/material.dart';
import 'package:mobile_scanner/mobile_scanner.dart';

import '../../l10n/l10n.dart';
import '../../services/cloud/coach_api.dart';
import '../../state/client_coach_controller.dart' show messageFor;
import '../../theme/app_palette.dart';
import '../../theme/app_theme.dart';
import '../../widgets/buttons.dart';

/// Scans a coach's invite QR code. Pops with the 8-character code of the
/// first invite it reads; a QR code that is something else shows the
/// "not an AGAIN coach code" line and the camera keeps looking. Pops null if
/// the lifter leaves.
class ScanCodeScreen extends StatefulWidget {
  const ScanCodeScreen({super.key});

  /// What it pops when the lifter would rather type the code.
  static const typeInstead = '';

  static Future<String?> open(BuildContext context) =>
      Navigator.of(context).push<String>(MaterialPageRoute(builder: (_) => const ScanCodeScreen()));

  @override
  State<ScanCodeScreen> createState() => _ScanCodeScreenState();
}

class _ScanCodeScreenState extends State<ScanCodeScreen> {
  final _scanner = MobileScannerController(formats: const [BarcodeFormat.qrCode]);
  var _popped = false;
  var _wrong = false;
  var _noCamera = false;

  @override
  void dispose() {
    _scanner.dispose();
    super.dispose();
  }

  void _onDetect(BarcodeCapture capture) {
    if (_popped) return;
    for (final b in capture.barcodes) {
      final raw = b.rawValue;
      if (raw == null) continue;
      final code = CoachApi.codeFrom(raw);
      if (code != null) {
        _popped = true;
        Navigator.of(context).pop(code);
        return;
      }
    }
    if (!_wrong) setState(() => _wrong = true);
  }

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    return Scaffold(
      appBar: AppBar(title: Text(tr('Scan code'))),
      body: Stack(
        fit: StackFit.expand,
        children: [
          MobileScanner(
            controller: _scanner,
            onDetect: _onDetect,
            errorBuilder: (context, error) {
              // The overlay below would still tell them to point the camera.
              if (!_noCamera) {
                WidgetsBinding.instance.addPostFrameCallback((_) {
                  if (mounted) setState(() => _noCamera = true);
                });
              }
              return Center(
                child: Padding(
                  padding: const EdgeInsetsDirectional.all(AppSpacing.xl),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(
                        tr("The camera isn't available. Type the code instead."),
                        textAlign: TextAlign.center,
                        style: Theme.of(context).textTheme.titleMedium,
                      ),
                      const SizedBox(height: AppSpacing.lg),
                      GlassButton(
                        label: tr('Enter code'),
                        icon: Icons.keyboard_outlined,
                        onPressed: () => Navigator.of(context).pop(ScanCodeScreen.typeInstead),
                      ),
                    ],
                  ),
                ),
              );
            },
          ),
          if (!_noCamera)
            PositionedDirectional(
              start: AppSpacing.lg,
              end: AppSpacing.lg,
              bottom: AppSpacing.xl,
              child: SafeArea(
                child: Container(
                  padding: const EdgeInsetsDirectional.all(AppSpacing.md),
                  decoration: BoxDecoration(
                    color: p.base.withValues(alpha: 0.85),
                    borderRadius: BorderRadius.circular(AppRadii.md),
                  ),
                  child: Text(
                    _wrong ? messageFor(CoachApiError.invalidCode) : tr("Point the camera at your coach's QR code."),
                    textAlign: TextAlign.center,
                    style: TextStyle(
                      color: _wrong ? p.dangerText : p.textPrimary,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }
}
