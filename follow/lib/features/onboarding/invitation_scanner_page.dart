import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:follow/core/l10n/l10n.dart';
import 'package:follow/core/theme/follow_theme_tokens.dart';
import 'package:follow/shared/widgets/orbit/form_page.dart';
import 'package:follow/shared/widgets/orbit/pill_buttons.dart';
import 'package:follow/shared/widgets/orbit/record_shelf.dart';
import 'package:follow/shared/widgets/orbit/spinning.dart';
import 'package:mobile_scanner/mobile_scanner.dart';

/// Closes with the scanned link. Phones have it checked by [onFound] first,
/// while the camera still shows, and then close without a result.
class InvitationScannerPage extends StatefulWidget {
  const InvitationScannerPage({super.key, required this.onFound});

  final Future<void> Function(String link) onFound;

  @override
  State<InvitationScannerPage> createState() => _InvitationScannerPageState();
}

class _InvitationScannerPageState extends State<InvitationScannerPage> {
  bool _handled = false;

  Future<void> _capture(BarcodeCapture capture) async {
    // Codes can still arrive while the page slides away.
    if (_handled || !mounted || !(ModalRoute.of(context)?.isCurrent ?? true)) {
      return;
    }
    String? value;
    for (final barcode in capture.barcodes) {
      final text = barcode.rawValue?.trim() ?? '';
      if (barcode.format == BarcodeFormat.qrCode && text.isNotEmpty) {
        value = text;
        break;
      }
    }
    if (value == null) return;
    if (!usesFormPages(context)) {
      _handled = true;
      Navigator.of(context).pop(value);
      return;
    }
    setState(() => _handled = true);
    await widget.onFound(value);
    if (mounted && (ModalRoute.of(context)?.isCurrent ?? false)) {
      Navigator.of(context).pop();
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    if (!usesFormPages(context)) {
      return Scaffold(
        appBar: AppBar(title: Text(l10n.get('scanInvitationQr'))),
        body: MobileScanner(onDetect: _capture),
      );
    }
    final background = context.followTokens.background;
    return Scaffold(
      backgroundColor: background,
      // The frame needs room, also on a small phone with the largest text.
      body: MediaQuery.withClampedTextScaling(
        maxScaleFactor: 1.5,
        child: MobileScanner(
          onDetect: _capture,
          placeholderBuilder: (_) => const _AroundMiddle(child: SizedBox()),
          errorBuilder: (_, error) => _AroundMiddle(
            child: _NoCamera(
              denied:
                  error.errorCode == MobileScannerErrorCode.permissionDenied,
            ),
          ),
          overlayBuilder: (_, _) => _Viewfinder(verifying: _handled),
        ),
      ),
    );
  }
}

class _Top extends StatelessWidget {
  const _Top();

  @override
  Widget build(BuildContext context) => SafeArea(
    bottom: false,
    child: FormPageHeader(
      title: AppLocalizations.of(context).get('scanQrCode'),
    ),
  );
}

class _Bottom extends StatelessWidget {
  const _Bottom();

  @override
  Widget build(BuildContext context) => SafeArea(
    top: false,
    child: Center(
      heightFactor: 1,
      child: Container(
        width: double.infinity,
        constraints: const BoxConstraints(
          maxWidth: 520 + recordShelfPadding * 2,
        ),
        padding: const EdgeInsets.fromLTRB(
          recordShelfPadding,
          0,
          recordShelfPadding,
          10,
        ),
        child: DecoratedBox(
          decoration: ShapeDecoration(
            color: context.followTokens.background,
            shape: const StadiumBorder(),
          ),
          child: OutlinedPill(
            label: AppLocalizations.of(context).get('pasteLinkInstead'),
            onPressed: () => Navigator.of(context).maybePop(),
          ),
        ),
      ),
    ),
  );
}

/// The title and the way out around something other than the camera.
class _AroundMiddle extends StatelessWidget {
  const _AroundMiddle({required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) => Column(
    children: [
      const _Top(),
      Expanded(
        child: Padding(
          padding: const EdgeInsets.symmetric(
            horizontal: recordShelfPadding,
            vertical: 8,
          ),
          child: Center(child: SingleChildScrollView(child: child)),
        ),
      ),
      const _Bottom(),
    ],
  );
}

/// The camera picture dimmed around a frame, with a hint below it.
class _Viewfinder extends StatelessWidget {
  const _Viewfinder({required this.verifying});

  final bool verifying;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final tokens = context.followTokens;
    final still = MediaQuery.disableAnimationsOf(context);
    return CustomMultiChildLayout(
      delegate: _ViewfinderLayout(),
      children: [
        LayoutId(
          id: _Part.frame,
          child: TweenAnimationBuilder<double>(
            tween: Tween(end: verifying ? 0.84 : 1),
            duration: still ? Duration.zero : const Duration(milliseconds: 250),
            builder: (context, scale, _) => CustomPaint(
              painter: _FramePainter(
                veil: tokens.background.withValues(alpha: 0.88),
                line: tokens.brandPrimary,
                scale: scale,
              ),
            ),
          ),
        ),
        LayoutId(
          id: _Part.hint,
          child: Semantics(
            container: true,
            liveRegion: true,
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                if (verifying) ...[
                  RecordSpinner(
                    disc: tokens.surface,
                    lines: tokens.brandPrimary,
                  ),
                  const SizedBox(width: 10),
                ],
                Flexible(
                  child: Text(
                    l10n.get(verifying ? 'verifyingInvitation' : 'scanQrHint'),
                    textAlign: TextAlign.center,
                    style: Theme.of(context).textTheme.bodyLarge?.copyWith(
                      fontSize: 18,
                      height: 25 / 18,
                      color: tokens.textPrimary,
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
        LayoutId(id: _Part.top, child: const _Top()),
        LayoutId(id: _Part.bottom, child: const _Bottom()),
      ],
    );
  }
}

enum _Part { frame, hint, top, bottom }

/// Centres a square frame and the hint below it between the title and the
/// button.
class _ViewfinderLayout extends MultiChildLayoutDelegate {
  static const _gap = 28.0;
  static const _margin = 10.0;

  @override
  void performLayout(Size size) {
    final row = BoxConstraints.tightFor(width: size.width);
    final top = layoutChild(_Part.top, row).height;
    final bottom = size.height - layoutChild(_Part.bottom, row).height;
    positionChild(_Part.top, Offset.zero);
    positionChild(_Part.bottom, Offset(0, bottom));

    final hint = layoutChild(
      _Part.hint,
      BoxConstraints(maxWidth: size.width - recordShelfPadding * 2),
    );
    final room = bottom - top - _margin * 2;
    final side = math
        .min(size.width - 126, room - _gap - hint.height)
        .clamp(80.0, 264.0);
    layoutChild(_Part.frame, BoxConstraints.tight(Size.square(side)));
    final y = top + _margin + math.max(0, room - side - _gap - hint.height) / 2;
    positionChild(_Part.frame, Offset((size.width - side) / 2, y));
    positionChild(
      _Part.hint,
      Offset((size.width - hint.width) / 2, y + side + _gap),
    );
  }

  @override
  bool shouldRelayout(_ViewfinderLayout oldDelegate) => false;
}

class _FramePainter extends CustomPainter {
  const _FramePainter({
    required this.veil,
    required this.line,
    required this.scale,
  });

  final Color veil;
  final Color line;

  /// How far the corners stand apart.
  final double scale;

  @override
  void paint(Canvas canvas, Size size) {
    const radius = 30.0;
    final hole = RRect.fromRectAndRadius(
      Offset.zero & size,
      const Radius.circular(radius),
    );
    // Reaches past the edges of any phone.
    canvas.drawDRRect(
      RRect.fromRectAndRadius(hole.outerRect.inflate(2000), Radius.zero),
      hole,
      Paint()..color = veil,
    );

    final paint = Paint()
      ..color = line
      ..style = PaintingStyle.stroke
      ..strokeWidth = 4
      ..strokeCap = StrokeCap.round;
    final half = size.width / 2;
    final arm = math.min(58.0, half * 0.7);
    final corner = Path()
      ..moveTo(-half + 2, -half + arm)
      ..lineTo(-half + 2, -half + radius)
      ..arcToPoint(
        Offset(-half + radius, -half + 2),
        radius: const Radius.circular(radius - 2),
      )
      ..lineTo(-half + arm, -half + 2);
    canvas
      ..save()
      ..translate(half, half)
      ..scale(scale);
    for (var i = 0; i < 4; i++) {
      canvas
        ..drawPath(corner, paint)
        ..rotate(math.pi / 2);
    }
    canvas.restore();
  }

  @override
  bool shouldRepaint(_FramePainter oldDelegate) =>
      veil != oldDelegate.veil ||
      line != oldDelegate.line ||
      scale != oldDelegate.scale;
}

/// Shown where the camera picture would be.
class _NoCamera extends StatelessWidget {
  const _NoCamera({required this.denied});

  /// Whether the camera is only waiting for permission.
  final bool denied;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final tokens = context.followTokens;
    final textTheme = Theme.of(context).textTheme;
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        Icon(
          Icons.no_photography_outlined,
          size: 64,
          color: tokens.textSecondary,
        ),
        const SizedBox(height: 20),
        Text(
          l10n.get(denied ? 'cameraOff' : 'cameraUnavailable'),
          textAlign: TextAlign.center,
          style: textTheme.titleLarge?.copyWith(
            fontSize: 24,
            height: 30 / 24,
            fontWeight: FontWeight.w500,
            color: tokens.textPrimary,
          ),
        ),
        const SizedBox(height: 12),
        Text(
          l10n.get(denied ? 'cameraOffHint' : 'cameraUnavailableHint'),
          textAlign: TextAlign.center,
          style: textTheme.bodyLarge?.copyWith(
            fontSize: 17,
            height: 24 / 17,
            color: tokens.textSecondary,
          ),
        ),
      ],
    );
  }
}
