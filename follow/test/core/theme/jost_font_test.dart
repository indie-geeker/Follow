import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:follow/core/theme/app_theme.dart';

void main() {
  testWidgets('the bundled font draws each weight differently', (tester) async {
    await (FontLoader(
      AppTheme.fontFamily,
    )..addFont(rootBundle.load('assets/fonts/Jost.ttf'))).load();

    double width(FontWeight weight) {
      final painter = TextPainter(
        text: TextSpan(
          text: 'Every Lamp On',
          style: TextStyle(
            fontFamily: AppTheme.fontFamily,
            fontSize: 40,
            fontWeight: weight,
          ),
        ),
        textDirection: TextDirection.ltr,
      )..layout();
      addTearDown(painter.dispose);
      return painter.width;
    }

    final widths = [
      FontWeight.w400,
      FontWeight.w500,
      FontWeight.w600,
      FontWeight.w700,
    ].map(width).toList();
    for (var i = 1; i < widths.length; i++) {
      expect(widths[i], greaterThan(widths[i - 1]), reason: '$widths');
    }
  });

  test('every style of both themes uses the bundled font', () {
    for (final theme in [AppTheme.light, AppTheme.dark]) {
      final text = theme.textTheme;
      for (final style in [
        text.displayLarge,
        text.headlineMedium,
        text.titleLarge,
        text.titleSmall,
        text.bodyLarge,
        text.bodyMedium,
        text.labelLarge,
        text.labelSmall,
        theme.appBarTheme.titleTextStyle,
        theme.snackBarTheme.contentTextStyle,
        theme.dialogTheme.titleTextStyle,
        theme.popupMenuTheme.textStyle,
        theme.filledButtonTheme.style?.textStyle?.resolve({}),
        theme.navigationBarTheme.labelTextStyle?.resolve({}),
      ]) {
        expect(style?.fontFamily, AppTheme.fontFamily);
      }
    }
  });

  test('the font licence ships with the app', () async {
    TestWidgetsFlutterBinding.ensureInitialized();
    expect(
      await rootBundle.loadString('assets/fonts/Jost-OFL.txt'),
      contains('SIL Open Font License'),
    );
  });
}
