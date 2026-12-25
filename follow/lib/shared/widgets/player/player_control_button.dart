import 'package:flutter/material.dart';

/// A reusable control button used in player controls.
/// Wraps an icon in a styled container with tap handling.
class PlayerControlButton extends StatelessWidget {
  final IconData icon;
  final double size;
  final VoidCallback onPressed;
  final bool isActive;
  final String? tooltip;

  /// Paints the resting background. The active one is always painted.
  final bool filled;
  final double padding;

  /// Marks the active state by tinting the icon instead of its background.
  final Color? activeColor;

  const PlayerControlButton({
    super.key,
    required this.icon,
    required this.size,
    required this.onPressed,
    this.isActive = false,
    this.tooltip,
    this.filled = true,
    this.padding = 12,
    this.activeColor,
  });

  Color _foregroundColor(BuildContext context, {double alpha = 1.0}) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final baseColor = isDark ? Colors.white : Colors.black87;
    return alpha < 1.0 ? baseColor.withValues(alpha: alpha) : baseColor;
  }

  @override
  Widget build(BuildContext context) {
    final button = GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: onPressed,
      child: Container(
        padding: EdgeInsets.all(padding),
        decoration: BoxDecoration(
          color: isActive && activeColor == null
              ? _foregroundColor(context, alpha: 0.2)
              : filled
              ? _foregroundColor(context, alpha: 0.1)
              : null,
          borderRadius: BorderRadius.circular(12),
        ),
        child: Icon(
          icon,
          color: isActive
              ? activeColor ?? _foregroundColor(context)
              : _foregroundColor(context, alpha: 0.8),
          size: size,
        ),
      ),
    );

    final message = tooltip;
    if (message == null) return button;

    return Tooltip(
      message: message,
      // Named below; both together would be read out twice.
      excludeFromSemantics: true,
      child: Semantics(button: true, label: message, child: button),
    );
  }
}
