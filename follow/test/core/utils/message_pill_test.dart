import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:follow/core/theme/app_theme.dart';
import 'package:follow/core/theme/follow_theme_tokens.dart';
import 'package:follow/core/utils/snackbar_helper.dart';

late BuildContext _page;

Future<void> _pump(
  WidgetTester tester, {
  Size size = const Size(390, 844),
  double textScale = 1,
  ThemeData? theme,
}) async {
  tester.view.devicePixelRatio = 1;
  tester.view.physicalSize = size;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(
    MaterialApp(
      theme: theme ?? AppTheme.dark,
      builder: (context, child) => MediaQuery(
        data: MediaQuery.of(
          context,
        ).copyWith(textScaler: TextScaler.linear(textScale)),
        child: child!,
      ),
      home: Scaffold(
        extendBody: true,
        body: Builder(
          builder: (context) {
            _page = context;
            return const SizedBox.expand();
          },
        ),
        bottomNavigationBar: const SizedBox(key: ValueKey('dock'), height: 110),
      ),
    ),
  );
}

Finder _pill(String text) =>
    find.ancestor(of: find.text(text), matching: find.byType(DecoratedBox));

Color? _fill(WidgetTester tester, String text) =>
    (tester.widget<DecoratedBox>(_pill(text).first).decoration as BoxDecoration)
        .color;

void main() {
  setUpAll(() async {
    final loader = FontLoader(AppTheme.fontFamily)
      ..addFont(rootBundle.load('assets/fonts/Jost.ttf'));
    await loader.load();
  });

  final kinds = <String, void Function(String)>{
    'success': (text) => SnackBarHelper.showSuccess(_page, text),
    'error': (text) => SnackBarHelper.showError(_page, text),
    'info': (text) => SnackBarHelper.showInfo(_page, text),
    'app': (text) => SnackBarHelper.showIn(ScaffoldMessenger.of(_page), text),
  };

  for (final (name, theme) in [
    ('dark', AppTheme.dark),
    ('light', AppTheme.light),
  ]) {
    testWidgets('every kind of message is the same pill in $name mode', (
      tester,
    ) async {
      await _pump(tester, theme: theme);
      final tokens = theme.extension<FollowThemeTokens>()!;
      for (final MapEntry(key: kind, value: show) in kinds.entries) {
        show(kind);
        await tester.pumpAndSettle();
        expect(_fill(tester, kind), tokens.textPrimary, reason: kind);
        expect(
          tester.widget<Text>(find.text(kind)).style?.color,
          tokens.background,
          reason: kind,
        );
        final box = tester.getRect(_pill(kind).first);
        expect(box.center.dx, moreOrLessEquals(195, epsilon: 0.5));
        expect(box.width, lessThan(300), reason: 'hugs its text');
        expect(
          box.bottom,
          lessThan(tester.getTopLeft(find.byKey(const ValueKey('dock'))).dy),
          reason: 'stands above the dock',
        );
      }
    });
  }

  testWidgets('the newest message takes over at once', (tester) async {
    await _pump(tester);
    SnackBarHelper.showInfo(_page, 'first');
    await tester.pumpAndSettle();
    SnackBarHelper.showInfo(_page, 'second');
    SnackBarHelper.showInfo(_page, 'third');
    await tester.pumpAndSettle();
    expect(find.text('first'), findsNothing);
    expect(find.text('second'), findsNothing);
    expect(find.text('third'), findsOneWidget);
    await tester.pump(const Duration(seconds: 3));
    await tester.pumpAndSettle();
    expect(find.text('third'), findsNothing);
  });

  testWidgets('long text wraps on a small phone with large type', (
    tester,
  ) async {
    await _pump(tester, size: const Size(320, 568), textScale: 2);
    SnackBarHelper.showError(
      _page,
      'Could not verify the server. Check the address and network, then retry.',
    );
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    final pill = tester.getRect(
      _pill(
        'Could not verify the server. Check the address and network, then retry.',
      ).first,
    );
    expect(pill.left, greaterThanOrEqualTo(24));
    expect(pill.right, lessThanOrEqualTo(296));
  });

  testWidgets('it is announced to screen readers', (tester) async {
    final handle = tester.ensureSemantics();
    await _pump(tester);
    SnackBarHelper.showInfo(_page, 'Saved');
    await tester.pumpAndSettle();
    expect(find.bySemanticsLabel('Saved'), findsOneWidget);
    expect(
      tester.getSemantics(find.text('Saved')),
      isSemantics(label: 'Saved', isLiveRegion: true),
    );
    handle.dispose();
  });

  testWidgets('wide screens keep the bar', (tester) async {
    await _pump(tester, size: const Size(1200, 800));
    SnackBarHelper.showError(_page, 'Failed');
    await tester.pumpAndSettle();
    expect(
      tester.widget<SnackBar>(find.byType(SnackBar)).backgroundColor,
      AppTheme.dark.colorScheme.error,
    );
  });
}
