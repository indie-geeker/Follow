import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:follow/core/l10n/l10n.dart';
import 'package:follow/core/theme/app_theme.dart';
import 'package:follow/data/providers/connectivity_provider.dart';
import 'package:follow/shared/widgets/offline_banner.dart';

class _FakeOffline extends ServerOffline {
  int retries = 0;

  @override
  bool build() => false;

  void change(bool offline) => state = offline;

  @override
  Future<void> retry() async => retries++;
}

void main() {
  testWidgets('appears only while offline and retries on tap', (tester) async {
    final offline = _FakeOffline();
    await tester.pumpWidget(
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
          home: const Scaffold(
            body: SizedBox(width: 320, child: OfflineBanner()),
          ),
        ),
      ),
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
}
