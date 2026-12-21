import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:follow/core/config/app_config.dart';
import 'package:follow/core/l10n/l10n.dart';
import 'package:follow/core/theme/app_theme.dart';
import 'package:follow/core/theme/theme_provider.dart';
import 'package:follow/data/models/user.dart';
import 'package:follow/data/providers/auth_provider.dart';
import 'package:follow/data/providers/download_provider.dart';
import 'package:follow/features/settings/settings_page.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _AuthenticatedAuth extends Auth {
  @override
  AuthState build() => const AuthStateAuthenticated(
    User(
      id: 'user-1',
      username: 'indiegeeker',
      email: 'indie@follow.home',
      role: 'user',
    ),
  );
}

class _OfflineErrorAuth extends Auth {
  bool expiredCalled = false;
  bool retryCalled = false;

  @override
  AuthState build() => const AuthStateError('无法连接服务器');

  @override
  Future<void> retryRestore() async {
    retryCalled = true;
  }

  @override
  Future<void> sessionExpired() async {
    expiredCalled = true;
    state = const AuthStateUnauthenticated();
  }
}

class _FixedDownloadPath extends DownloadPath {
  @override
  Future<String> build() async => r'C:\Users\Listener\Music\Follow\Downloads';
}

void main() {
  Future<void> pumpSettingsPage(
    WidgetTester tester, {
    required String localeCode,
    Future<void> Function()? clearDiskCache,
  }) async {
    SharedPreferences.setMockInitialValues({
      'locale': localeCode,
      'theme_mode': 'dark',
    });
    final prefs = await SharedPreferences.getInstance();

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          sharedPreferencesProvider.overrideWithValue(prefs),
          authProvider.overrideWith(_AuthenticatedAuth.new),
          downloadPathProvider.overrideWith(_FixedDownloadPath.new),
          if (clearDiskCache != null)
            clearDiskImageCacheProvider.overrideWithValue(clearDiskCache),
        ],
        child: MaterialApp(
          theme: AppTheme.light,
          locale: localeCode == 'en'
              ? const Locale('en', 'US')
              : const Locale('zh', 'CN'),
          supportedLocales: AppLocalizations.supportedLocales,
          localizationsDelegates: const [
            AppLocalizations.delegate,
            GlobalMaterialLocalizations.delegate,
            GlobalWidgetsLocalizations.delegate,
            GlobalCupertinoLocalizations.delegate,
          ],
          home: const SettingsPage(),
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  group('SettingsPage', () {
    testWidgets(
      'renders all sections, version, and clears image cache in zh',
      (tester) async {
        var diskCacheCleared = false;
        await pumpSettingsPage(
          tester,
          localeCode: 'zh',
          clearDiskCache: () async {
            diskCacheCleared = true;
          },
        );

        expect(find.text('设置'), findsOneWidget);
        expect(find.text('外观'), findsOneWidget);
        expect(find.text('存储'), findsOneWidget);
        expect(find.text('清除缓存'), findsOneWidget);
        expect(find.text('账户'), findsOneWidget);
        expect(find.text('服务器地址'), findsOneWidget);
        expect(find.text(AppConfig.apiBaseUrl), findsOneWidget);
        expect(find.text('indiegeeker'), findsOneWidget);
        expect(find.text('关于'), findsOneWidget);
        expect(find.text(AppConfig.appVersion), findsOneWidget);

        await tester.tap(find.text('清除缓存'));
        await tester.pumpAndSettle();

        expect(diskCacheCleared, isTrue);
        expect(find.text('缓存已清除'), findsOneWidget);
      },
    );

    testWidgets(
      'renders localized English labels and triggers clear cache in en',
      (tester) async {
        var diskCacheCleared = false;
        await pumpSettingsPage(
          tester,
          localeCode: 'en',
          clearDiskCache: () async {
            diskCacheCleared = true;
          },
        );

        expect(find.text('Settings'), findsOneWidget);
        expect(find.text('Appearance'), findsOneWidget);
        expect(find.text('Theme'), findsOneWidget);
        expect(find.text('Dark'), findsOneWidget);
        expect(find.text('Language'), findsOneWidget);
        expect(find.text('Storage'), findsOneWidget);
        expect(find.text('Clear Cache'), findsOneWidget);
        expect(find.text('Account'), findsOneWidget);
        expect(find.text('Signed-in Devices'), findsOneWidget);
        expect(find.text('Logout'), findsOneWidget);
        expect(find.text('About'), findsOneWidget);
        expect(find.text('Version'), findsOneWidget);
        expect(find.text(AppConfig.appVersion), findsOneWidget);

        await tester.tap(find.text('Clear Cache'));
        await tester.pumpAndSettle();

        expect(diskCacheCleared, isTrue);
        expect(find.text('Cache cleared'), findsOneWidget);
      },
    );

    testWidgets(
      'shows server origin and Logout / Switch Server when authProvider is in AuthStateError',
      (tester) async {
        SharedPreferences.setMockInitialValues({
          'locale': 'zh',
          'theme_mode': 'dark',
        });
        final prefs = await SharedPreferences.getInstance();
        final offlineAuth = _OfflineErrorAuth();

        await tester.pumpWidget(
          ProviderScope(
            overrides: [
              sharedPreferencesProvider.overrideWithValue(prefs),
              authProvider.overrideWith(() => offlineAuth),
              downloadPathProvider.overrideWith(_FixedDownloadPath.new),
            ],
            child: MaterialApp(
              theme: AppTheme.light,
              locale: const Locale('zh', 'CN'),
              supportedLocales: AppLocalizations.supportedLocales,
              localizationsDelegates: const [
                AppLocalizations.delegate,
                GlobalMaterialLocalizations.delegate,
                GlobalWidgetsLocalizations.delegate,
                GlobalCupertinoLocalizations.delegate,
              ],
              home: const SettingsPage(),
            ),
          ),
        );
        await tester.pumpAndSettle();

        expect(find.text('服务器地址'), findsOneWidget);
        expect(find.text(AppConfig.apiBaseUrl), findsOneWidget);
        expect(find.text('重试连接'), findsOneWidget);
        expect(find.text('退出登录 / 切换服务器'), findsOneWidget);

        await tester.ensureVisible(find.text('退出登录 / 切换服务器'));
        await tester.pumpAndSettle();
        await tester.tap(find.text('退出登录 / 切换服务器'));
        await tester.pumpAndSettle();
        await tester.tap(find.widgetWithText(TextButton, '退出'));
        await tester.pumpAndSettle();

        expect(offlineAuth.expiredCalled, isTrue);
      },
    );
  });
}
