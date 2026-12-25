import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:follow/core/l10n/l10n.dart';
import 'package:follow/core/theme/app_theme.dart';
import 'package:follow/shared/widgets/orbit/orbit_dock.dart';

const _items = [
  OrbitDockItem(icon: OrbitDockIcon.home, label: 'Home'),
  OrbitDockItem(icon: OrbitDockIcon.library, label: 'Library'),
  OrbitDockItem(icon: OrbitDockIcon.downloads, label: 'Downloads'),
  OrbitDockItem(icon: OrbitDockIcon.settings, label: 'Settings'),
];

Future<void> _pump(
  WidgetTester tester, {
  double width = 390,
  double inset = 34,
  double textScale = 1,
  required ValueChanged<int> onSelected,
  VoidCallback? onBehind,
}) async {
  tester.view.devicePixelRatio = 1;
  tester.view.physicalSize = Size(width, 844);
  addTearDown(tester.view.reset);
  await tester.pumpWidget(
    MaterialApp(
      theme: AppTheme.dark,
      locale: const Locale('en', 'US'),
      supportedLocales: AppLocalizations.supportedLocales,
      localizationsDelegates: const [
        AppLocalizations.delegate,
        GlobalMaterialLocalizations.delegate,
        GlobalWidgetsLocalizations.delegate,
        GlobalCupertinoLocalizations.delegate,
      ],
      home: Builder(
        builder: (context) => MediaQuery(
          data: MediaQuery.of(context).copyWith(
            viewPadding: EdgeInsets.only(bottom: inset),
            textScaler: TextScaler.linear(textScale),
          ),
          child: Scaffold(
            extendBody: true,
            body: GestureDetector(
              behavior: HitTestBehavior.opaque,
              onTap: onBehind,
              child: const SizedBox.expand(),
            ),
            bottomNavigationBar: OrbitDock(
              items: _items,
              selectedIndex: 0,
              onSelected: onSelected,
            ),
          ),
        ),
      ),
    ),
  );
}

void main() {
  test('the edge is a shallow curve at every phone width', () {
    for (final width in [320.0, 390.0, 799.0]) {
      expect(orbitDockEdge(width / 2, width), closeTo(0, 0.01));
      expect(orbitDockEdge(0, width), closeTo(35, 0.01));
      expect(orbitDockEdge(width, width), closeTo(35, 0.01));
    }
  });

  testWidgets('every item is reachable and reports its own index', (
    tester,
  ) async {
    final selected = <int>[];
    for (final width in [320.0, 390.0, 799.0]) {
      selected.clear();
      await _pump(tester, width: width, onSelected: selected.add);
      for (final item in _items) {
        await tester.tap(find.text(item.label));
      }
      expect(selected, [0, 1, 2, 3], reason: 'width $width');
      expect(tester.takeException(), isNull);
    }
  });

  testWidgets('items stay above the home indicator and on phones without one', (
    tester,
  ) async {
    for (final inset in [0.0, 34.0]) {
      await _pump(tester, inset: inset, onSelected: (_) {});
      expect(
        tester.getBottomLeft(find.text('Home')).dy,
        lessThanOrEqualTo(844 - (inset == 0 ? 0 : 22)),
      );
    }
    expect(tester.getSize(find.byType(OrbitDock)).height, 112);
  });

  testWidgets('taps in the empty corners reach the page behind', (
    tester,
  ) async {
    var behind = 0;
    await _pump(tester, onSelected: (_) {}, onBehind: () => behind++);
    await tester.tapAt(const Offset(3, 844 - 112 + 6));
    expect(behind, 1);
  });

  testWidgets('the current tab is announced and large text fits', (
    tester,
  ) async {
    final semantics = tester.ensureSemantics();
    await _pump(tester, width: 320, textScale: 3, onSelected: (_) {});
    expect(tester.takeException(), isNull);
    expect(
      tester.getSemantics(find.text('Home')),
      isSemantics(isButton: true, isSelected: true, label: 'Home'),
    );
    semantics.dispose();
  });
}
