import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:follow/core/cache/cache_settings_provider.dart';
import 'package:follow/core/cache/disk_cache.dart';
import 'package:follow/core/config/app_config.dart';
import 'package:follow/core/l10n/l10n.dart';
import 'package:follow/core/platform/download_locations.dart';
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

const _locations = [
  DownloadLocation(kind: DownloadLocationKind.appStorage, path: '/app/music'),
  DownloadLocation(
    kind: DownloadLocationKind.sharedStorage,
    path: '/storage/emulated/0/Android/data/app/files/Music',
  ),
  DownloadLocation(
    kind: DownloadLocationKind.sdCard,
    path: '/storage/1234-5678/Android/data/app/files/Music',
  ),
];

class _SelectableDownloadPath extends DownloadPath {
  DownloadLocation? selected;
  bool writable = true;

  @override
  Future<String> build() async => '/app/music/server';

  @override
  Future<bool> selectLocation(DownloadLocation location) async {
    if (!writable) return false;
    selected = location;
    state = AsyncData('${location.path}/server');
    return true;
  }
}

void main() {
  Future<void> pumpSettingsPage(
    WidgetTester tester, {
    required String localeCode,
    Future<void> Function()? clearDiskCache,
    Future<int> Function()? cacheSize,
    List<DownloadLocation>? locations,
    DownloadPath Function()? downloadPath,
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
          downloadPathProvider.overrideWith(
            downloadPath ?? _FixedDownloadPath.new,
          ),
          if (locations != null)
            downloadLocationsProvider.overrideWith((ref) async => locations),
          // Real file access never completes inside the fake test clock.
          diskCacheSizeProvider.overrideWithValue(
            cacheSize ?? () async => 0,
          ),
          if (clearDiskCache != null)
            clearDiskCacheProvider.overrideWithValue(clearDiskCache),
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
    testWidgets('shows the cache size and reports what clearing freed', (
      tester,
    ) async {
      var bytes = 34 * 1024 * 1024;
      await pumpSettingsPage(
        tester,
        localeCode: 'en',
        cacheSize: () async => bytes,
        clearDiskCache: () async => bytes = 0,
      );
      expect(find.text('34.0 MB of cached songs and artwork'), findsOneWidget);

      await tester.ensureVisible(find.text('Clear Cache'));
      await tester.tap(find.text('Clear Cache'));
      await tester.pumpAndSettle();
      expect(find.text('Cleared 34.0 MB'), findsOneWidget);
      expect(find.text('0 B of cached songs and artwork'), findsOneWidget);
    });

    testWidgets('the cache limit and preloading can be changed', (
      tester,
    ) async {
      await pumpSettingsPage(tester, localeCode: 'en');
      expect(find.text('Up to 1 GB'), findsOneWidget);
      final container = ProviderScope.containerOf(
        tester.element(find.byType(SettingsPage)),
      );

      await tester.ensureVisible(find.text('Cache Limit'));
      await tester.tap(find.text('Cache Limit'));
      await tester.pumpAndSettle();
      expect(find.text('10 GB'), findsOneWidget);
      await tester.tap(find.text('5 GB'));
      await tester.pumpAndSettle();
      expect(find.text('Up to 5 GB'), findsOneWidget);
      expect(
        readCacheLimitBytes(container.read(sharedPreferencesProvider)),
        5 * 1024 * DiskCache.megabyte,
      );

      expect(container.read(preloadNextSongProvider), isTrue);
      await tester.ensureVisible(find.text('Preload Next Song'));
      await tester.tap(find.text('Preload Next Song'));
      await tester.pumpAndSettle();
      expect(container.read(preloadNextSongProvider), isFalse);
    });

    testWidgets('a failed cleanup is reported instead of claimed', (
      tester,
    ) async {
      await pumpSettingsPage(
        tester,
        localeCode: 'en',
        cacheSize: () async => 2048,
        clearDiskCache: () async => throw StateError('locked'),
      );
      await tester.ensureVisible(find.text('Clear Cache'));
      await tester.tap(find.text('Clear Cache'));
      await tester.pumpAndSettle();
      expect(find.textContaining('Operation failed'), findsOneWidget);
      expect(find.text('2 KB of cached songs and artwork'), findsOneWidget);
    });

    testWidgets('Android switches between phone storage and SD card', (
      tester,
    ) async {
      final path = _SelectableDownloadPath();
      await pumpSettingsPage(
        tester,
        localeCode: 'en',
        downloadPath: () => path,
        locations: _locations,
      );
      expect(find.text('App storage (default)'), findsOneWidget);

      await tester.tap(find.text('Download Location'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('SD card'));
      await tester.pumpAndSettle();
      expect(path.selected?.kind, DownloadLocationKind.sdCard);
      expect(find.text('SD card'), findsOneWidget);
      expect(find.text('Download location updated'), findsOneWidget);

      await tester.pump(const Duration(seconds: 5));
      await tester.pumpAndSettle();
      path.writable = false;
      await tester.tap(find.text('Download Location'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Phone storage'));
      await tester.pumpAndSettle();
      expect(find.text('SD card'), findsOneWidget);
      expect(find.textContaining('Cannot save files there'), findsOneWidget);
    }, variant: TargetPlatformVariant.only(TargetPlatform.android));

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

        await tester.ensureVisible(find.text('清除缓存'));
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

        await tester.ensureVisible(find.text('Clear Cache'));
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
