import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:follow/core/l10n/l10n.dart';
import 'package:follow/core/theme/app_theme.dart';
import 'package:follow/data/providers/connectivity_provider.dart';
import 'package:follow/shared/widgets/offline_banner.dart';
import 'package:follow/shared/widgets/orbit/orbit_dock.dart';

class _FakeOffline extends ServerOffline {
  int retries = 0;

  @override
  bool build() => false;

  void change(bool offline) => state = offline;

  @override
  Future<void> retry() async => retries++;
}

Future<void> _pump(WidgetTester tester, _FakeOffline offline, Widget home) =>
    tester.pumpWidget(
      ProviderScope(
        overrides: [serverOfflineProvider.overrideWith(() => offline)],
        child: MaterialApp(
          theme: AppTheme.light,
          locale: const Locale('en', 'US'),
          supportedLocales: AppLocalizations.supportedLocales,
          localizationsDelegates: const [
            AppLocalizations.delegate,
            GlobalMaterialLocalizations.delegate,
            GlobalWidgetsLocalizations.delegate,
            GlobalCupertinoLocalizations.delegate,
          ],
          home: home,
        ),
      ),
    );

void main() {
  setUpAll(() async {
    final loader = FontLoader(AppTheme.fontFamily)
      ..addFont(rootBundle.load('assets/fonts/Jost.ttf'));
    await loader.load();
  });

  testWidgets('appears only while offline and retries on tap', (tester) async {
    final offline = _FakeOffline();
    await _pump(
      tester,
      offline,
      const Scaffold(body: SizedBox(width: 320, child: OfflineBanner())),
    );
    await tester.pumpAndSettle();
    expect(find.text('Retry'), findsNothing);

    offline.change(true);
    await tester.pump();
    expect(find.textContaining("Can't reach the server"), findsOneWidget);
    await tester.tap(find.text('Retry'));
    expect(offline.retries, 1);

    offline.change(false);
    await tester.pump();
    expect(find.text('Retry'), findsNothing);
  });

  testWidgets('floats clear of the dock and lets taps beside it through', (
    tester,
  ) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(390, 844);
    addTearDown(tester.view.reset);
    final offline = _FakeOffline();
    var behind = 0;
    await _pump(
      tester,
      offline,
      Scaffold(
        extendBody: true,
        body: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: () => behind++,
          child: const SizedBox.expand(),
        ),
        bottomNavigationBar: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const OfflineBanner(floating: true),
            OrbitDock(
              items: const [
                OrbitDockItem(icon: OrbitDockIcon.home, label: 'Home'),
                OrbitDockItem(icon: OrbitDockIcon.settings, label: 'Settings'),
              ],
              selectedIndex: 0,
              onSelected: (_) {},
            ),
          ],
        ),
      ),
    );
    offline.change(true);
    await tester.pump();

    final pill = tester.getRect(
      find.descendant(
        of: find.byType(OfflineBanner),
        matching: find.byType(InkWell),
      ),
    );
    final dock = tester.getRect(find.byType(OrbitDock));
    expect(pill.left, 12);
    expect(pill.right, 390 - 12);
    expect(dock.top - pill.bottom, 12);
    // The message fits on one line.
    expect(pill.height, 48);
    expect(tester.getSize(find.textContaining('reach')).height, lessThan(26));

    await tester.tapAt(Offset(8, pill.center.dy));
    await tester.tapAt(Offset(195, pill.bottom + 6));
    expect(behind, 2);
    expect(offline.retries, 0);
    await tester.tap(find.text('Retry'));
    expect(offline.retries, 1);
  });
}
