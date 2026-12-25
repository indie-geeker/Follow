import 'package:flutter/material.dart';
import 'package:follow/core/theme/follow_theme_tokens.dart';
import 'package:follow/router/mobile_navigation.dart';

/// Short messages at the bottom of the screen: a rounded pill on phones, a
/// bar on wide screens.
class SnackBarHelper {
  SnackBarHelper._();

  /// Shows a success SnackBar with high-contrast text and a semantic success icon
  static void showSuccess(BuildContext context, String message) {
    if (!context.mounted) return;
    final tokens = context.followTokens;
    _show(
      ScaffoldMessenger.of(context),
      message,
      SnackBar(
        content: Row(
          children: [
            Icon(Icons.check_circle_rounded, color: tokens.success, size: 20),
            const SizedBox(width: 10),
            Expanded(
              child: Text(message, style: TextStyle(color: tokens.textPrimary)),
            ),
          ],
        ),
        backgroundColor: tokens.surfaceElevated,
        duration: const Duration(seconds: 2),
      ),
    );
  }

  /// Shows an error SnackBar with theme error/onError contrast pair
  static void showError(BuildContext context, String message) {
    if (!context.mounted) return;
    final colorScheme = Theme.of(context).colorScheme;
    _show(
      ScaffoldMessenger.of(context),
      message,
      SnackBar(
        content: Text(message, style: TextStyle(color: colorScheme.onError)),
        backgroundColor: colorScheme.error,
        duration: const Duration(seconds: 3),
      ),
    );
  }

  /// Shows an info SnackBar with default styling
  static void showInfo(
    BuildContext context,
    String message, {
    Duration duration = const Duration(seconds: 2),
  }) {
    if (!context.mounted) return;
    showIn(ScaffoldMessenger.of(context), message, duration: duration);
  }

  /// Like [showInfo], for code that only has the messenger of the app.
  static void showIn(
    ScaffoldMessengerState messenger,
    String message, {
    Duration duration = const Duration(seconds: 4),
  }) => _show(
    messenger,
    message,
    SnackBar(content: Text(message), duration: duration),
  );

  static void _show(
    ScaffoldMessengerState messenger,
    String message,
    SnackBar bar,
  ) {
    if (usesDesktopNavigation(MediaQuery.sizeOf(messenger.context).width)) {
      messenger.showSnackBar(bar);
      return;
    }
    messenger
      // The newest message takes over instead of waiting its turn.
      ..clearSnackBars()
      ..showSnackBar(
        SnackBar(
          content: _MessagePill(message),
          duration: bar.duration,
          behavior: SnackBarBehavior.floating,
          backgroundColor: Colors.transparent,
          elevation: 0,
          padding: EdgeInsets.zero,
          margin: const EdgeInsets.fromLTRB(24, 0, 24, 16),
        ),
      );
  }
}

class _MessagePill extends StatelessWidget {
  const _MessagePill(this.message);

  final String message;

  @override
  Widget build(BuildContext context) {
    final tokens = context.followTokens;
    return Center(
      heightFactor: 1,
      child: DecoratedBox(
        decoration: BoxDecoration(
          color: tokens.textPrimary,
          borderRadius: BorderRadius.circular(24),
        ),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 22, vertical: 12),
          child: Text(
            message,
            textAlign: TextAlign.center,
            style: Theme.of(context).textTheme.bodyLarge?.copyWith(
              fontSize: 17,
              height: 22 / 17,
              fontWeight: FontWeight.w500,
              color: tokens.background,
            ),
          ),
        ),
      ),
    );
  }
}
