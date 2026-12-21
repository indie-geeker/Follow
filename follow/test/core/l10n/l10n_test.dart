import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:follow/core/l10n/l10n.dart';
import 'package:follow/core/theme/theme_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  group('AppLocalizations', () {
    test('zh and en maps have 100% key parity and non-empty values', () {
      final values = AppLocalizations.localizedValues;
      final en = values['en']!;
      final zh = values['zh']!;

      final missingInZh = en.keys.where((k) => !zh.containsKey(k)).toList();
      final missingInEn = zh.keys.where((k) => !en.containsKey(k)).toList();

      expect(missingInZh, isEmpty, reason: 'Keys missing in zh: $missingInZh');
      expect(missingInEn, isEmpty, reason: 'Keys missing in en: $missingInEn');

      for (final entry in en.entries) {
        expect(
          entry.value.trim(),
          isNotEmpty,
          reason: 'Empty en value for key "${entry.key}"',
        );
      }
      for (final entry in zh.entries) {
        expect(
          entry.value.trim(),
          isNotEmpty,
          reason: 'Empty zh value for key "${entry.key}"',
        );
      }
    });

    test('zh and en preserve matching placeholder parameters', () {
      final values = AppLocalizations.localizedValues;
      final en = values['en']!;
      final zh = values['zh']!;
      final placeholderPattern = RegExp(r'\{(\w+)\}');

      for (final key in en.keys) {
        final enPlaceholders = placeholderPattern
            .allMatches(en[key]!)
            .map((m) => m.group(1)!)
            .toSet();
        final zhPlaceholders = placeholderPattern
            .allMatches(zh[key]!)
            .map((m) => m.group(1)!)
            .toSet();

        expect(
          zhPlaceholders,
          equals(enPlaceholders),
          reason: 'Placeholder mismatch for key "$key"',
        );
      }
    });

    test('format substitutes placeholders and unknown keys fall back to key', () {
      final en = AppLocalizations(const Locale('en', 'US'));
      final zh = AppLocalizations(const Locale('zh', 'CN'));

      expect(en.format('helloUser', {'name': 'Alice'}), 'Hello, Alice');
      expect(zh.format('helloUser', {'name': 'Alice'}), '你好, Alice');
      expect(en.get('nonExistentKeyForTest'), 'nonExistentKeyForTest');
    });

    testWidgets(
      'AppLocalizations.of falls back to zh without localization delegates',
      (tester) async {
        late AppLocalizations resolved;

        await tester.pumpWidget(
          MaterialApp(
            home: Builder(
              builder: (context) {
                resolved = AppLocalizations.of(context);
                return Text(resolved.library);
              },
            ),
          ),
        );

        expect(resolved.locale.languageCode, 'zh');
        expect(find.text('音乐库'), findsOneWidget);
      },
    );

    testWidgets('AppLocalizations.of resolves English when locale is en_US', (
      tester,
    ) async {
      await tester.pumpWidget(
        MaterialApp(
          locale: const Locale('en', 'US'),
          supportedLocales: AppLocalizations.supportedLocales,
          localizationsDelegates: const [
            AppLocalizations.delegate,
            GlobalMaterialLocalizations.delegate,
            GlobalWidgetsLocalizations.delegate,
            GlobalCupertinoLocalizations.delegate,
          ],
          home: Builder(
            builder: (context) {
              final l10n = AppLocalizations.of(context);
              return Text('${l10n.library} / ${l10n.get('clearCache')}');
            },
          ),
        ),
      );

      expect(find.text('Library / Clear Cache'), findsOneWidget);
    });

    test(
      'AppLocale and AppThemeMode read synchronously from preloaded prefs',
      () async {
        SharedPreferences.setMockInitialValues({
          'locale': 'en',
          'theme_mode': 'dark',
        });
        final prefs = await SharedPreferences.getInstance();
        final container = ProviderContainer(
          overrides: [sharedPreferencesProvider.overrideWithValue(prefs)],
        );
        addTearDown(container.dispose);

        expect(container.read(appLocaleProvider), const Locale('en', 'US'));
        expect(container.read(appThemeModeProvider), ThemeMode.dark);
      },
    );
  });
}
