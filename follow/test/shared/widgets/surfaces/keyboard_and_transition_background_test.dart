import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:follow/core/platform/window_background.dart';
import 'package:follow/core/theme/app_theme.dart';
import 'package:follow/core/theme/follow_theme_tokens.dart';
import 'package:follow/shared/widgets/surfaces/aurora_background.dart';

void main() {
  test(
    'page transitions blend over the page background, not a lighter one',
    () {
      for (final (theme, tokens) in [
        (AppTheme.light, FollowThemeTokens.light),
        (AppTheme.dark, FollowThemeTokens.dark),
      ]) {
        final builders = theme.pageTransitionsTheme.builders;
        expect(
          (builders[TargetPlatform.android]!
                  as PredictiveBackPageTransitionsBuilder)
              .fallbackColor,
          tokens.background,
        );
        for (final platform in [TargetPlatform.windows, TargetPlatform.linux]) {
          expect(
            (builders[platform]! as ZoomPageTransitionsBuilder).backgroundColor,
            tokens.background,
          );
        }
      }
    },
  );

  testWidgets('the keyboard lifts the content but not the backdrop', (
    tester,
  ) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(390, 844);
    addTearDown(tester.view.reset);
    const content = ValueKey('content');
    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.dark,
        home: const Scaffold(
          resizeToAvoidBottomInset: false,
          body: AuroraBackground(
            avoidKeyboard: true,
            child: SizedBox.expand(key: content),
          ),
        ),
      ),
    );
    tester.view.viewInsets = const FakeViewPadding(bottom: 320);
    await tester.pump();

    expect(tester.getSize(find.byType(AuroraBackground)).height, 844);
    expect(tester.getSize(find.byKey(content)).height, 524);
  });

  testWidgets('the Android window follows the app theme color', (tester) async {
    final colors = <Object?>[];
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      WindowBackground.channel,
      (call) async {
        expect(call.method, 'setBackgroundColor');
        colors.add(call.arguments);
        return null;
      },
    );
    addTearDown(
      () => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        WindowBackground.channel,
        null,
      ),
    );
    for (final tokens in [
      FollowThemeTokens.dark,
      FollowThemeTokens.dark,
      FollowThemeTokens.light,
    ]) {
      await tester.pumpWidget(
        WindowBackground(color: tokens.background, child: const SizedBox()),
      );
    }
    expect(colors, [
      FollowThemeTokens.dark.background.toARGB32(),
      FollowThemeTokens.light.background.toARGB32(),
    ]);
  }, variant: TargetPlatformVariant.only(TargetPlatform.android));
}
