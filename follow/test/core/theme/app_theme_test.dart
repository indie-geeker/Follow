import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:follow/core/theme/app_theme.dart';
import 'package:follow/core/theme/follow_theme_tokens.dart';
import 'package:follow/core/utils/snackbar_helper.dart';

double _contrastRatio(Color foreground, Color background) {
  final lighter = foreground.computeLuminance() > background.computeLuminance()
      ? foreground
      : background;
  final darker = identical(lighter, foreground) ? background : foreground;
  return (lighter.computeLuminance() + 0.05) /
      (darker.computeLuminance() + 0.05);
}

void main() {
  for (final theme in [AppTheme.light, AppTheme.dark]) {
    test(
      '${theme.brightness.name} theme keeps primary actions touch friendly',
      () {
        final buttonSize = theme.filledButtonTheme.style?.minimumSize?.resolve(
          const <WidgetState>{},
        );
        final iconConstraints = theme.iconButtonTheme.style?.minimumSize
            ?.resolve(const <WidgetState>{});

        expect(buttonSize?.height, greaterThanOrEqualTo(48));
        expect(iconConstraints?.height, greaterThanOrEqualTo(48));
        expect(theme.navigationBarTheme.height, greaterThanOrEqualTo(68));
        expect(theme.extension<FollowThemeTokens>(), isNotNull);
        expect(theme.textTheme.displayLarge?.fontSize, 32);
        expect(theme.textTheme.headlineLarge?.fontSize, 28);
        expect(theme.textTheme.headlineMedium?.fontSize, 24);
        expect(theme.textTheme.titleLarge?.fontSize, 20);
        expect(theme.textTheme.titleMedium?.fontSize, 16);
        expect(theme.textTheme.bodyLarge?.fontSize, 16);
        expect(theme.textTheme.bodyMedium?.fontSize, 14);
        expect(theme.textTheme.labelMedium?.fontSize, 12);
      },
    );

    test(
      '${theme.brightness.name} theme snackbar and error pairs meet WCAG AA',
      () {
        final tokens = theme.extension<FollowThemeTokens>()!;
        expect(
          _contrastRatio(theme.colorScheme.onError, theme.colorScheme.error),
          greaterThanOrEqualTo(4.5),
        );
        expect(
          _contrastRatio(tokens.textPrimary, tokens.surfaceElevated),
          greaterThanOrEqualTo(4.5),
        );
        expect(
          _contrastRatio(tokens.onBrandPrimary, tokens.brandSecondary),
          greaterThanOrEqualTo(4.5),
        );
      },
    );

    testWidgets(
      '${theme.brightness.name} SnackBarHelper uses high-contrast text colors',
      (tester) async {
        late BuildContext capturedContext;
        await tester.pumpWidget(
          MaterialApp(
            theme: theme,
            home: Scaffold(
              body: Builder(
                builder: (context) {
                  capturedContext = context;
                  return const SizedBox.shrink();
                },
              ),
            ),
          ),
        );

        SnackBarHelper.showError(capturedContext, 'error message');
        await tester.pump();
        final errorText = tester.widget<Text>(find.text('error message'));
        expect(errorText.style?.color, theme.colorScheme.onError);

        ScaffoldMessenger.of(capturedContext).hideCurrentSnackBar();
        await tester.pumpAndSettle();

        SnackBarHelper.showSuccess(capturedContext, 'success message');
        await tester.pump();
        final successText = tester.widget<Text>(find.text('success message'));
        expect(
          successText.style?.color,
          theme.extension<FollowThemeTokens>()!.textPrimary,
        );
      },
    );
  }
}
