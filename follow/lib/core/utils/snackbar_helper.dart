import 'package:flutter/material.dart';
import 'package:follow/core/theme/follow_theme_tokens.dart';

/// Helper functions for showing styled SnackBars
class SnackBarHelper {
  SnackBarHelper._();

  /// Shows a success SnackBar with high-contrast text and a semantic success icon
  static void showSuccess(BuildContext context, String message) {
    if (!context.mounted) return;
    final tokens = context.followTokens;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Row(
          children: [
            Icon(
              Icons.check_circle_rounded,
              color: tokens.success,
              size: 20,
            ),
            const SizedBox(width: 10),
            Expanded(
              child: Text(
                message,
                style: TextStyle(color: tokens.textPrimary),
              ),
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
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(
          message,
          style: TextStyle(color: colorScheme.onError),
        ),
        backgroundColor: colorScheme.error,
        duration: const Duration(seconds: 3),
      ),
    );
  }

  /// Shows an info SnackBar with default styling
  static void showInfo(BuildContext context, String message) {
    if (!context.mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(message),
        duration: const Duration(seconds: 2),
      ),
    );
  }
}
