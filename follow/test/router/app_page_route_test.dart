import 'package:auto_route/auto_route.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:follow/core/theme/app_theme.dart';
import 'package:follow/core/theme/follow_theme_tokens.dart';
import 'package:follow/router/app_page_route.dart';
import 'package:follow/router/app_router.dart';

class _TestRouter extends RootStackRouter {
  // The production default, so this fails if it stops using the app theme.
  @override
  RouteType get defaultRouteType => AppRouter().defaultRouteType;

  static final first = PageInfo(
    'First',
    builder: (_) => const Scaffold(body: Text('first')),
  );
  static final second = PageInfo(
    'Second',
    builder: (_) => const Scaffold(body: Text('second')),
  );

  @override
  List<AutoRoute> get routes => [
    AutoRoute(page: first, path: '/', initial: true),
    AutoRoute(page: second, path: '/second'),
  ];
}

void main() {
  testWidgets(
    'page transitions never blend over a light surface in dark mode',
    (tester) async {
      final router = _TestRouter();
      addTearDown(router.dispose);
      await tester.pumpWidget(
        MaterialApp.router(
          theme: AppTheme.light,
          darkTheme: AppTheme.dark,
          themeMode: ThemeMode.dark,
          routerConfig: router.config(),
        ),
      );
      await tester.pumpAndSettle();

      var sawBackdrop = false;
      Future<void> expectDarkTransition() async {
        await tester.pump();
        for (var i = 0; i < 10; i++) {
          await tester.pump(const Duration(milliseconds: 40));
          for (final box in tester.widgetList<ColoredBox>(
            find.byType(ColoredBox, skipOffstage: false),
          )) {
            if (box.color.a == 0) continue;
            sawBackdrop |= box.color == FollowThemeTokens.dark.background;
            expect(box.color.computeLuminance(), lessThan(0.1));
          }
        }
        await tester.pumpAndSettle();
      }

      router.pushPath('/second');
      await expectDarkTransition();
      expect(find.text('second'), findsOneWidget);
      expect(
        ModalRoute.of(tester.element(find.text('second'))),
        isA<AppPageRoute<Object?>>(),
      );

      router.maybePop();
      await expectDarkTransition();
      expect(find.text('first'), findsOneWidget);
      expect(sawBackdrop, isTrue);
    },
    variant: TargetPlatformVariant.only(TargetPlatform.android),
  );
}
