import 'dart:math' as math;
import 'dart:ui' show lerpDouble;

import 'package:flutter/material.dart';
import 'package:follow/core/l10n/l10n.dart';
import 'package:follow/core/theme/follow_theme_tokens.dart';
import 'package:follow/shared/widgets/orbit/album_stage.dart';
import 'package:follow/shared/widgets/orbit/spinning.dart';

/// The login button on a curve above a rising record, with joining and the
/// server to either side of it.
///
/// While the keyboard is open only the button and the curve are left.
class LoginDial extends StatelessWidget {
  const LoginDial({
    super.key,
    required this.keyboard,
    required this.busy,
    required this.onLogin,
    required this.onJoin,
    required this.onServer,
    required this.server,
  });

  /// How far the keyboard is open, from 0 to 1.
  final double keyboard;

  /// Shows a turning record on the button and ignores further taps.
  final bool busy;
  final VoidCallback onLogin;
  final VoidCallback onJoin;
  final VoidCallback onServer;

  /// The server in use, for screen readers.
  final String server;

  static const _height = 300.0;
  static const _keyboardHeight = 120.0;
  static const _orbitRadius = 250.0;
  static const _recordRadius = 180.0;

  /// The room above the button when space is short.
  static const _gap = 12.0;

  @override
  Widget build(BuildContext context) {
    final height = lerpDouble(_height, _keyboardHeight, keyboard)!;
    // As much as has to stay in sight: the names below the small discs, or
    // the button. The record gives way first.
    final needed = lerpDouble(
      176 + MediaQuery.paddingOf(context).bottom,
      98,
      keyboard,
    )!;
    return ConstrainedBox(
      constraints: BoxConstraints(minHeight: _gap + needed),
      child: CustomSingleChildLayout(
        delegate: _BottomDelegate(height: height, gap: _gap),
        child: MediaQuery.withClampedTextScaling(
          maxScaleFactor: 1.3,
          child: LayoutBuilder(
            builder: (context, constraints) =>
                _buildDial(context, constraints.maxWidth),
          ),
        ),
      ),
    );
  }

  Widget _buildDial(BuildContext context, double width) {
    final l10n = AppLocalizations.of(context);
    final tokens = context.followTokens;
    final dark = Theme.of(context).brightness == Brightness.dark;
    final middle = width / 2;
    final buttonY = lerpDouble(56, 48, keyboard)!;
    final center = Offset(middle, buttonY + _orbitRadius);
    // Closer together on narrow phones. They leave down the curve.
    final resting = math.asin(math.min(147, middle - 48) / _orbitRadius);
    final angle = lerpDouble(resting, math.pi / 3, keyboard)!;
    final button = lerpDouble(100, 84, keyboard)!;

    Widget satellite({
      Key? key,
      required double angle,
      required Color color,
      required IconData icon,
      required String text,
      required String label,
      String? value,
      required VoidCallback onTap,
    }) {
      final at =
          center + Offset(math.sin(angle), -math.cos(angle)) * _orbitRadius;
      return Positioned(
        left: at.dx - _Satellite.width / 2,
        top: at.dy - _Satellite.disc / 2,
        width: _Satellite.width,
        child: IgnorePointer(
          ignoring: keyboard > 0,
          child: ExcludeFocus(
            excluding: keyboard > 0,
            child: Opacity(
              opacity: 1 - keyboard,
              child: _Satellite(
                key: key,
                color: color,
                icon: icon,
                text: text,
                label: label,
                value: value,
                onTap: busy ? null : onTap,
              ),
            ),
          ),
        ),
      );
    }

    return Stack(
      clipBehavior: Clip.none,
      children: [
        Positioned.fill(
          child: CustomPaint(
            painter: _CurvePainter(
              center: center,
              radius: _orbitRadius,
              reach: angle,
              line: tokens.plankEdge,
              accent: tokens.brandPrimary,
            ),
          ),
        ),
        Positioned(
          left: center.dx - _recordRadius,
          // Out of sight behind the keyboard.
          top: center.dy - _recordRadius + 8 * keyboard,
          width: _recordRadius * 2,
          height: _recordRadius * 2,
          child: ExcludeSemantics(
            child: IgnorePointer(
              child: Spinning(
                spinning: true,
                turn: const Duration(seconds: 12),
                child: VinylDisc(
                  label: tokens.plank,
                  edge: tokens.vinyl,
                  child: const _Label(),
                ),
              ),
            ),
          ),
        ),
        satellite(
          key: const ValueKey('login-join-with-invitation'),
          angle: -angle,
          color: FollowThemeTokens.loginSpines[1],
          icon: Icons.qr_code_2_rounded,
          text: l10n.get('loginInvitation'),
          label: l10n.get('joinWithInvitation'),
          onTap: onJoin,
        ),
        satellite(
          angle: angle,
          // Violet is too close to the login button in light mode.
          color: FollowThemeTokens.loginSpines[dark ? 4 : 5],
          icon: Icons.dns_outlined,
          text: l10n.get('loginServer'),
          label: l10n.get('serverAddress'),
          value: server,
          onTap: onServer,
        ),
        Positioned(
          left: middle - button / 2,
          top: buttonY - button / 2,
          width: button,
          height: button,
          child: LoginButton(label: l10n.login, busy: busy, onPressed: onLogin),
        ),
      ],
    );
  }
}

/// Keeps the dial at the bottom, and lets it run out of sight below when
/// there is less room than it is tall.
class _BottomDelegate extends SingleChildLayoutDelegate {
  const _BottomDelegate({required this.height, required this.gap});

  final double height;
  final double gap;

  @override
  BoxConstraints getConstraintsForChild(BoxConstraints constraints) =>
      BoxConstraints.tightFor(width: constraints.maxWidth, height: height);

  @override
  Offset getPositionForChild(Size size, Size childSize) =>
      Offset(0, math.max(gap, size.height - childSize.height));

  @override
  bool shouldRelayout(_BottomDelegate oldDelegate) =>
      height != oldDelegate.height || gap != oldDelegate.gap;
}

class LoginButton extends StatelessWidget {
  const LoginButton({
    super.key,
    required this.label,
    required this.busy,
    required this.onPressed,
  });

  final String label;
  final bool busy;
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) {
    final tokens = context.followTokens;
    return DecoratedBox(
      // Parts the button from the curve it stands on.
      decoration: BoxDecoration(
        shape: BoxShape.circle,
        border: Border.all(
          color: tokens.background,
          width: 6,
          strokeAlign: BorderSide.strokeAlignOutside,
        ),
      ),
      child: FilledButton(
        style: FilledButton.styleFrom(
          shape: const CircleBorder(),
          padding: const EdgeInsets.all(10),
          minimumSize: Size.zero,
          textStyle: Theme.of(context).textTheme.titleLarge?.copyWith(
            fontSize: 22,
            fontWeight: FontWeight.w600,
          ),
        ),
        onPressed: busy ? () {} : onPressed,
        child: busy
            ? Semantics(
                label: label,
                child: Transform.scale(
                  scale: 1.6,
                  child: RecordSpinner(
                    disc: tokens.onBrandPrimary,
                    lines: tokens.brandPrimary,
                  ),
                ),
              )
            : FittedBox(fit: BoxFit.scaleDown, child: Text(label)),
      ),
    );
  }
}

/// A small disc on the curve with its name below.
class _Satellite extends StatelessWidget {
  const _Satellite({
    super.key,
    required this.color,
    required this.icon,
    required this.text,
    required this.label,
    required this.value,
    required this.onTap,
  });

  static const width = 92.0;
  static const disc = 54.0;

  final Color color;
  final IconData icon;
  final String text;

  /// What a screen reader says in place of [text].
  final String label;
  final String? value;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final tokens = context.followTokens;
    return Semantics(
      container: true,
      button: true,
      enabled: onTap != null,
      label: label,
      value: value,
      onTap: onTap,
      excludeSemantics: true,
      child: InkResponse(
        onTap: onTap,
        radius: width / 2,
        child: Column(
          children: [
            Container(
              width: disc,
              height: disc,
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                color: color,
                border: Border.all(
                  color: tokens.background,
                  width: 5,
                  strokeAlign: BorderSide.strokeAlignOutside,
                ),
              ),
              child: Icon(icon, size: 28, color: FollowThemeTokens.spineInk),
            ),
            const SizedBox(height: 9),
            Text(
              text,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: Theme.of(context).textTheme.bodyLarge?.copyWith(
                fontSize: 15,
                height: 20 / 15,
                fontWeight: FontWeight.w500,
                color: tokens.textPrimary,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// The picture in the middle of the record, with the hole.
class _Label extends StatelessWidget {
  const _Label();

  @override
  Widget build(BuildContext context) => Center(
    child: FractionallySizedBox(
      widthFactor: 0.5,
      heightFactor: 0.5,
      child: Stack(
        alignment: Alignment.center,
        children: [
          ClipOval(child: Image.asset('assets/images/login_cover.png')),
          const FractionallySizedBox(
            widthFactor: 0.12,
            heightFactor: 0.12,
            child: DecoratedBox(
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                color: FollowThemeTokens.spinePaper,
              ),
            ),
          ),
        ],
      ),
    ),
  );
}

class _CurvePainter extends CustomPainter {
  const _CurvePainter({
    required this.center,
    required this.radius,
    required this.reach,
    required this.line,
    required this.accent,
  });

  final Offset center;
  final double radius;

  /// How far the curve goes to either side of the top, in radians.
  final double reach;
  final Color line;
  final Color accent;

  @override
  void paint(Canvas canvas, Size size) {
    final rect = Rect.fromCircle(center: center, radius: radius);
    const top = -math.pi / 2;
    final paint = Paint()
      ..style = PaintingStyle.stroke
      ..strokeCap = StrokeCap.round;
    canvas
      ..drawArc(
        rect,
        top,
        reach,
        false,
        paint
          ..color = line
          ..strokeWidth = 2,
      )
      ..drawArc(
        rect,
        top - reach,
        reach,
        false,
        paint
          ..color = accent
          ..strokeWidth = 5,
      );
  }

  @override
  bool shouldRepaint(_CurvePainter oldDelegate) =>
      center != oldDelegate.center ||
      radius != oldDelegate.radius ||
      reach != oldDelegate.reach ||
      line != oldDelegate.line ||
      accent != oldDelegate.accent;
}
