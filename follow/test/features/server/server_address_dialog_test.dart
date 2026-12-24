import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:follow/core/config/app_config.dart';
import 'package:follow/core/l10n/l10n.dart';
import 'package:follow/core/theme/app_theme.dart';
import 'package:follow/core/theme/theme_provider.dart';
import 'package:follow/data/models/server_instance.dart';
import 'package:follow/data/models/user.dart';
import 'package:follow/data/providers/auth_provider.dart';
import 'package:follow/data/providers/download_provider.dart';
import 'package:follow/data/services/server/server_discovery_service.dart';
import 'package:follow/features/server/server_address_dialog.dart';
import 'package:follow/features/settings/settings_page.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _SignedInAuth extends Auth {
  final changes = <(String, bool)>[];

  @override
  AuthState build() => const AuthStateAuthenticated(
    User(id: 'u', username: 'alice', email: 'a@example.com', role: 'user'),
  );

  @override
  Future<bool> changeServer(String input, {bool signOut = false}) async {
    changes.add((input, signOut));
    return true;
  }
}

class _FixedDownloadPath extends DownloadPath {
  @override
  Future<String> build() async => '/downloads';
}

ServerInstance _server(String origin) => ServerInstance(
  origin: Uri.parse(origin),
  instanceId: '6f7a1f0e-0c1c-4d38-9a51-0d5f0c1b2a3d',
  name: 'Home',
  protocolVersion: 1,
  minimumClientVersion: '0.1.0',
  apiBasePath: '/api',
  capabilities: const {},
  privacyPolicyUrl: Uri.parse('$origin/privacy'),
  termsUrl: Uri.parse('$origin/terms'),
  supportUrl: Uri.parse('$origin/support'),
  verifiedAt: DateTime.utc(2026),
);

void main() {
  Future<_SignedInAuth> openDialog(
    WidgetTester tester,
    Future<ServerInstance> Function(String) discover,
  ) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(390, 844);
    addTearDown(tester.view.reset);
    SharedPreferences.setMockInitialValues({});
    final prefs = await SharedPreferences.getInstance();
    final auth = _SignedInAuth();
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          sharedPreferencesProvider.overrideWithValue(prefs),
          authProvider.overrideWith(() => auth),
          downloadPathProvider.overrideWith(_FixedDownloadPath.new),
          discoverServerProvider.overrideWithValue(discover),
        ],
        child: MaterialApp(
          theme: AppTheme.dark,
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
    await tester.ensureVisible(find.text(AppConfig.apiBaseUrl));
    await tester.tap(find.text(AppConfig.apiBaseUrl));
    await tester.pumpAndSettle();
    return auth;
  }

  testWidgets('settings changes the server after verifying it', (tester) async {
    final verified = <String>[];
    final auth = await openDialog(tester, (origin) async {
      verified.add(origin);
      return _server(origin);
    });

    expect(find.textContaining('会退出当前账号'), findsOneWidget);
    await tester.enterText(find.byType(TextField), 'music.example.com');
    await tester.tap(find.text('验证并连接'));
    await tester.pumpAndSettle();

    expect(verified, ['https://music.example.com']);
    expect(auth.changes, [('https://music.example.com', true)]);
    expect(find.byType(AlertDialog), findsNothing);
    expect(find.text('服务器地址已更新'), findsOneWidget);
  });

  testWidgets('an unverified server never touches the session', (tester) async {
    final auth = await openDialog(
      tester,
      (_) async => throw const ServerDiscoveryException(
        ServerDiscoveryFailure.unavailable,
        'offline',
      ),
    );

    await tester.enterText(find.byType(TextField), 'https://bad.example.com');
    await tester.tap(find.text('验证并连接'));
    await tester.pumpAndSettle();

    expect(auth.changes, isEmpty);
    expect(find.textContaining('无法验证服务器'), findsOneWidget);
  });

  testWidgets('an insecure address is rejected before verification', (
    tester,
  ) async {
    var calls = 0;
    await openDialog(tester, (origin) async {
      calls++;
      return _server(origin);
    });

    await tester.enterText(find.byType(TextField), 'http://music.example.com');
    await tester.tap(find.text('验证并连接'));
    await tester.pumpAndSettle();

    expect(calls, 0);
    expect(find.textContaining('请输入 HTTPS 服务器地址'), findsOneWidget);
  });
}
