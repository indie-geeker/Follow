import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:follow/core/theme/app_theme.dart';
import 'package:follow/core/theme/follow_theme_tokens.dart';
import 'package:follow/shared/widgets/surfaces/aurora_background.dart';

void main() {
  testWidgets('is one flat color unless a caller brings accents', (
    tester,
  ) async {
    Set<Color> glows() => tester
        .widgetList<DecoratedBox>(find.byType(DecoratedBox))
        .map((widget) => widget.decoration)
        .whereType<BoxDecoration>()
        .expand((decoration) => decoration.gradient?.colors ?? const <Color>[])
        .toSet();

    for (final theme in [AppTheme.light, AppTheme.dark]) {
      await tester.pumpWidget(
        MaterialApp(
          theme: theme,
          home: const AuroraBackground(child: SizedBox()),
        ),
      );
      expect(glows(), isEmpty);
    }

    const accent = FollowThemeTokens.spinePaper;
    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.light,
        home: const AuroraBackground(primaryAccent: accent, child: SizedBox()),
      ),
    );
    expect(glows(), contains(accent));
    expect(glows(), contains(FollowThemeTokens.light.auroraCyan));
  });

  testWidgets('reduced motion remains a complete static background', (
    tester,
  ) async {
    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.dark,
        home: const AuroraBackground(
          reduceMotion: true,
          child: Text('content'),
        ),
      ),
    );

    expect(find.text('content'), findsOneWidget);
    expect(
      find.descendant(
        of: find.byType(AuroraBackground),
        matching: find.byType(AnimatedBuilder),
      ),
      findsNothing,
    );
  });
}
