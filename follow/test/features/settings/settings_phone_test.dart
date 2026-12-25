import 'dart:async';

import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:follow/core/cache/cache_settings_provider.dart';
import 'package:follow/core/config/app_config.dart';
import 'package:follow/core/l10n/l10n.dart';
import 'package:follow/core/network/audio_quality.dart';
import 'package:follow/core/theme/app_theme.dart';
import 'package:follow/core/theme/theme_provider.dart';
import 'package:follow/data/models/server_instance.dart';
import 'package:follow/data/models/user.dart';
import 'package:follow/data/providers/api_provider.dart';
import 'package:follow/data/providers/audio_provider.dart';
import 'package:follow/data/providers/audio_quality_provider.dart';
import 'package:follow/data/providers/auth_provider.dart';
import 'package:follow/data/providers/connectivity_provider.dart';
import 'package:follow/data/providers/download_provider.dart';
import 'package:follow/data/services/api/api_service.dart';
import 'package:follow/data/services/auth/auth_repository.dart';
import 'package:follow/data/services/server/server_discovery_service.dart';
import 'package:follow/features/server/server_address_dialog.dart';
import 'package:follow/features/settings/settings_page.dart';
import 'package:follow/shared/widgets/orbit/folder.dart';
import 'package:follow/shared/widgets/orbit/form_page.dart';
import 'package:follow/shared/widgets/orbit/pill_buttons.dart';
import 'package:follow/shared/widgets/orbit/spinning.dart';
import 'package:follow/shared/widgets/orbit/tab_field.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _Auth extends Auth {
  final calls = <String>[];
  Completer<bool>? leaving;
  AccountDeletionFailure? deletionFails;

  @override
  AuthState build() => const AuthStateAuthenticated(
    User(id: 'u', username: 'jo', email: 'jo@example.com', role: 'user'),
  );
  @override
  Future<bool> logout() {
    calls.add('logout');
    return leaving!.future;
  }

  @override
  Future<void> sessionExpired() async => calls.add('expired');
  @override
  Future<AccountDeletionResult> deleteAccount(String password) async {
    calls.add('delete $password');
    if (deletionFails case final failure?) {
      throw AccountDeletionException(failure);
    }
    return AccountDeletionResult.complete;
  }

  @override
  Future<bool> changeServer(String input, {bool signOut = false}) async {
    calls.add('server $input $signOut');
    return true;
  }
}

SessionInfo _session(String id, {bool current = false, String? name}) =>
    SessionInfo(
      id: id,
      deviceName: name,
      clientType: 'Flutter',
      ipAddress: '192.168.1.20',
      createdAt: DateTime(2026, 12, 20),
      lastUsedAt: DateTime(2026, 12, 24, 9, 12),
      expiresAt: DateTime(2027),
      isCurrent: current,
    );

class _Api extends Fake implements ApiService {
  final calls = <String>[];
  List<SessionInfo> sessions = [
    _session('a', current: true, name: "Jo's iPhone"),
    _session('b', name: 'Kitchen iPad'),
  ];
  bool revokeFails = false;
  Object? passwordFails;
  Completer<void>? hold;

  @override
  Future<List<SessionInfo>> getSessions() async => List.of(sessions);
  @override
  Future<void> revokeSession(String id) async {
    calls.add('revoke $id');
    await hold?.future;
    if (revokeFails) throw StateError('offline');
    sessions = [
      for (final session in sessions)
        if (session.id != id) session,
    ];
  }

  @override
  Future<void> logoutAll() async => calls.add('all');
  @override
  Future<void> changePassword(String current, String next) async {
    calls.add('$current > $next');
    await hold?.future;
    if (passwordFails case final error?) throw error;
  }
}

class _Path extends DownloadPath {
  @override
  Future<String> build() async => '/downloads';
}

class _Offline extends ServerOffline {
  _Offline(this.offline);
  final bool offline;
  @override
  bool build() => offline;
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

typedef _Harness = ({_Auth auth, _Api api});

Future<_Harness> _pump(
  WidgetTester tester, {
  Size size = const Size(390, 844),
  double textScale = 1,
  ThemeData? theme,
  bool offline = false,
  Future<ServerInstance> Function(String)? discover,
}) async {
  tester.view.devicePixelRatio = 1;
  tester.view.physicalSize = size;
  addTearDown(tester.view.reset);
  SharedPreferences.setMockInitialValues({'locale': 'en'});
  final prefs = await SharedPreferences.getInstance();
  final harness = (auth: _Auth(), api: _Api());
  await tester.pumpWidget(
    ProviderScope(
      retry: (_, _) => null,
      overrides: [
        sharedPreferencesProvider.overrideWithValue(prefs),
        authProvider.overrideWith(() => harness.auth),
        apiServiceProvider.overrideWithValue(harness.api),
        serverOfflineProvider.overrideWith(() => _Offline(offline)),
        downloadPathProvider.overrideWith(_Path.new),
        diskCacheSizeProvider.overrideWithValue(() async => 2048),
        availableAudioQualitiesProvider.overrideWith(
          (ref) async => AudioQuality.values,
        ),
        selectedServerProfileProvider.overrideWith(
          (ref) async => _server('https://music.example.com'),
        ),
        currentTrackProvider.overrideWithValue(null),
        if (discover != null)
          discoverServerProvider.overrideWithValue(discover),
      ],
      child: MaterialApp(
        theme: theme ?? AppTheme.dark,
        locale: const Locale('en', 'US'),
        supportedLocales: AppLocalizations.supportedLocales,
        localizationsDelegates: const [
          AppLocalizations.delegate,
          GlobalMaterialLocalizations.delegate,
          GlobalWidgetsLocalizations.delegate,
          GlobalCupertinoLocalizations.delegate,
        ],
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(context).copyWith(
            textScaler: TextScaler.linear(textScale),
            padding: const EdgeInsets.only(top: 47, bottom: 34),
            // The waiting record turns for ever otherwise.
            disableAnimations: true,
          ),
          child: child!,
        ),
        home: const SettingsPage(),
      ),
    ),
  );
  await tester.pumpAndSettle();
  return harness;
}

Future<void> _open(WidgetTester tester, String title) async {
  await tester.ensureVisible(find.text(title));
  await tester.pumpAndSettle();
  await tester.tap(find.text(title));
  await tester.pumpAndSettle();
}

Finder _field(String label) => find.descendant(
  of: find.widgetWithText(TabField, label),
  matching: find.byType(TextField),
);

bool _enabled(WidgetTester tester, String label) =>
    tester.widget<MainPill>(find.widgetWithText(MainPill, label)).onPressed !=
    null;

void main() {
  setUpAll(() async {
    final loader = FontLoader(AppTheme.fontFamily)
      ..addFont(rootBundle.load('assets/fonts/Jost.ttf'));
    await loader.load();
  });

  testWidgets('each section is a folder, with the tabs in one line', (
    tester,
  ) async {
    await _pump(tester);
    expect(find.byType(Folder), findsNWidgets(5));
    final lefts = [
      for (final title in ['Appearance', 'Audio quality', 'Storage', 'Account'])
        tester.getTopLeft(find.text(title)).dx,
    ];
    expect(lefts.toSet(), hasLength(1));
    expect(find.text('Home · ${AppConfig.apiBaseUrl}'), findsOneWidget);
    expect(find.text('https://music.example.com/terms'), findsOneWidget);
  });

  testWidgets('a quality is chosen from a list that explains each one', (
    tester,
  ) async {
    await _pump(tester);
    await _open(tester, 'Download quality');
    expect(find.text('AAC 192 kbps'), findsOneWidget);
    expect(find.textContaining('1.4 MB'), findsOneWidget);
    await tester.tap(find.text('AAC 192 kbps'));
    await tester.pumpAndSettle();
    expect(find.text('AAC 192 kbps'), findsOneWidget);
  });

  testWidgets('the whole preload row works its switch', (tester) async {
    await _pump(tester);
    final container = ProviderScope.containerOf(
      tester.element(find.byType(SettingsPage)),
    );
    expect(container.read(preloadNextSongProvider), isTrue);
    await _open(tester, 'Preload Next Song');
    expect(container.read(preloadNextSongProvider), isFalse);
    await tester.tap(find.byType(Switch));
    await tester.pumpAndSettle();
    expect(container.read(preloadNextSongProvider), isTrue);
  });

  testWidgets('logging out asks, waits, and says when it did not work', (
    tester,
  ) async {
    final harness = await _pump(tester);
    harness.auth.leaving = Completer<bool>();
    await _open(tester, 'Logout');
    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();
    expect(harness.auth.calls, isEmpty);

    await _open(tester, 'Logout');
    await tester.tap(find.text('Log out'));
    await tester.pump();
    expect(find.byType(RecordSpinner), findsOneWidget);
    // A second tap or a tap outside changes nothing while it is busy.
    await tester.tap(find.text('Log out'));
    await tester.tapAt(const Offset(200, 100));
    await tester.pumpAndSettle();
    expect(find.text('Confirm Logout'), findsOneWidget);
    expect(harness.auth.calls, ['logout']);

    harness.auth.leaving!.complete(false);
    await tester.pumpAndSettle();
    expect(find.text('Confirm Logout'), findsNothing);
    expect(find.textContaining('Server did not confirm'), findsOneWidget);
  });

  testWidgets('both buttons of the sheet have the same text size', (
    tester,
  ) async {
    await _pump(tester);
    await _open(tester, 'Logout');
    double? size(String label) => tester
        .widget<RichText>(
          find.descendant(
            of: find.text(label),
            matching: find.byType(RichText),
          ),
        )
        .text
        .style
        ?.fontSize;
    expect(size('Cancel'), 18);
    expect(size('Log out'), 18);
  });

  testWidgets('without the server, logging out only needs this device', (
    tester,
  ) async {
    final harness = await _pump(tester, offline: true);
    await _open(tester, 'Logout');
    expect(find.text('Log out / Switch Server'), findsOneWidget);
    await tester.tap(find.text('Log out'));
    await tester.pumpAndSettle();
    expect(harness.auth.calls, ['expired']);
  });

  group('devices', () {
    testWidgets('a device leaves the list once it is signed out', (
      tester,
    ) async {
      final harness = await _pump(tester);
      await _open(tester, 'Signed-in Devices');
      expect(find.byType(FormPage), findsOneWidget);
      expect(find.text('Current Device'), findsOneWidget);
      expect(find.text('192.168.1.20'), findsNWidgets(2));
      expect(find.text('Last used 2026-12-24 09:12'), findsNWidgets(2));

      harness.api.hold = Completer<void>();
      await tester.tap(find.byTooltip('Revoke device: Kitchen iPad'));
      await tester.pump();
      expect(find.byType(RecordSpinner), findsOneWidget);
      harness.api.hold!.complete();
      await tester.pumpAndSettle();
      expect(harness.api.calls, ['revoke b']);
      expect(find.text('Kitchen iPad'), findsNothing);
      expect(find.text("Jo's iPhone"), findsOneWidget);
      expect(harness.auth.calls, isEmpty);
    });

    testWidgets('a device stays when the server does not answer', (
      tester,
    ) async {
      final harness = await _pump(tester);
      harness.api.revokeFails = true;
      await _open(tester, 'Signed-in Devices');
      await tester.tap(find.byTooltip('Revoke device: Kitchen iPad'));
      await tester.pumpAndSettle();
      expect(find.text('Kitchen iPad'), findsOneWidget);
      expect(find.textContaining('Unable to revoke'), findsOneWidget);
    });

    testWidgets('signing out this device ends the session', (tester) async {
      final harness = await _pump(tester);
      await _open(tester, 'Signed-in Devices');
      await tester.tap(find.byTooltip('Log out this device'));
      await tester.pumpAndSettle();
      expect(harness.api.calls, ['revoke a']);
      expect(harness.auth.calls, ['expired']);
      expect(find.byType(FormPage), findsNothing);
    });

    testWidgets('signing out everywhere asks first', (tester) async {
      final harness = await _pump(tester);
      await _open(tester, 'Signed-in Devices');
      await _open(tester, 'Log Out All Devices');
      expect(harness.api.calls, isEmpty);
      await tester.tap(find.widgetWithText(MainPill, 'Log out'));
      await tester.pumpAndSettle();
      expect(harness.api.calls, ['all']);
      expect(harness.auth.calls, ['expired']);
    });
  });

  group('password', () {
    testWidgets('saves only a valid password typed twice', (tester) async {
      final harness = await _pump(tester);
      await _open(tester, 'Change password');
      expect(_enabled(tester, 'Save'), isFalse);
      await tester.enterText(_field('Current password'), 'old-one');
      await tester.enterText(_field('New password'), 'new one');
      await tester.pump();
      expect(find.text('Password cannot contain whitespace'), findsOneWidget);
      await tester.enterText(_field('New password'), 'new-one');
      await tester.enterText(_field('Confirm new password'), 'new-two');
      await tester.pump();
      expect(find.text('Passwords do not match'), findsOneWidget);
      expect(_enabled(tester, 'Save'), isFalse);
      await tester.enterText(_field('Confirm new password'), 'new-one');
      await tester.pump();
      expect(_enabled(tester, 'Save'), isTrue);

      await tester.tap(find.text('Save'));
      await tester.pumpAndSettle();
      expect(harness.api.calls, ['old-one > new-one']);
      expect(find.byType(FormPage), findsNothing);
      expect(find.text('Password changed'), findsOneWidget);
    });

    testWidgets('stays open and shows what the server said', (tester) async {
      final harness = await _pump(tester);
      final request = RequestOptions();
      harness.api
        ..hold = Completer<void>()
        ..passwordFails = DioException(
          requestOptions: request,
          response: Response<Object?>(
            requestOptions: request,
            statusCode: 400,
            data: {'message': 'Current password is wrong'},
          ),
        );
      await _open(tester, 'Change password');
      for (final (label, text) in [
        ('Current password', 'old-one'),
        ('New password', 'new-one'),
        ('Confirm new password', 'new-one'),
      ]) {
        await tester.enterText(_field(label), text);
      }
      await tester.testTextInput.receiveAction(TextInputAction.done);
      await tester.pump();
      // The way back is closed while the request is under way.
      await tester.tap(find.byType(BackButton));
      await tester.pumpAndSettle();
      expect(find.byType(FormPage), findsOneWidget);
      harness.api.hold!.complete();
      await tester.pumpAndSettle();
      expect(find.text('Current password is wrong'), findsOneWidget);
      await tester.enterText(_field('Current password'), 'old-two');
      await tester.pump();
      expect(find.text('Current password is wrong'), findsNothing);
    });

    testWidgets('next on the keyboard leads from field to field', (
      tester,
    ) async {
      await _pump(tester);
      await _open(tester, 'Change password');
      await tester.tap(_field('Current password'));
      for (final label in ['New password', 'Confirm new password']) {
        await tester.testTextInput.receiveAction(TextInputAction.next);
        await tester.pumpAndSettle();
        final field = tester.widget<TextField>(_field(label));
        expect(field.focusNode!.hasFocus, isTrue, reason: label);
      }
    });

    testWidgets('a password can be shown', (tester) async {
      await _pump(tester);
      await _open(tester, 'Change password');
      bool hidden(String label) =>
          tester.widget<TextField>(_field(label)).obscureText;
      expect(hidden('New password'), isTrue);
      await tester.tap(find.byTooltip('Show password').last);
      await tester.pump();
      expect(hidden('New password'), isFalse);
      expect(hidden('Confirm new password'), isFalse);
      expect(hidden('Current password'), isTrue);
    });
  });

  group('delete account', () {
    testWidgets('needs the password and a tick', (tester) async {
      final harness = await _pump(tester);
      await _open(tester, 'Delete account');
      const action = 'Delete permanently';
      await tester.enterText(_field('Current password'), 'secret1');
      await tester.pump();
      expect(_enabled(tester, action), isFalse);
      await tester.testTextInput.receiveAction(TextInputAction.done);
      await tester.pump();
      expect(harness.auth.calls, isEmpty);
      await tester.tap(find.byType(CheckLine));
      await tester.pump();
      expect(_enabled(tester, action), isTrue);
      await tester.tap(find.text(action));
      await tester.pumpAndSettle();
      expect(harness.auth.calls, ['delete secret1']);
      expect(find.text('Account deleted'), findsOneWidget);
    });

    testWidgets('keeps the account when the password is wrong', (tester) async {
      final harness = await _pump(tester);
      harness.auth.deletionFails = AccountDeletionFailure.invalidPassword;
      await _open(tester, 'Delete account');
      await tester.enterText(_field('Current password'), 'secret1');
      await tester.tap(find.byType(CheckLine));
      await tester.pump();
      await tester.tap(find.text('Delete permanently'));
      await tester.pumpAndSettle();
      expect(find.textContaining('password is incorrect'), findsOneWidget);
      expect(find.byType(FormPage), findsOneWidget);
    });
  });

  group('server', () {
    testWidgets('is verified before anything changes', (tester) async {
      final verified = <String>[];
      final harness = await _pump(
        tester,
        discover: (origin) async {
          verified.add(origin);
          return _server(origin);
        },
      );
      await _open(tester, 'Server address');
      expect(find.byType(FormPage), findsOneWidget);
      expect(find.widgetWithText(TabField, 'Home'), findsOneWidget);
      expect(find.textContaining('signs you out'), findsOneWidget);
      await tester.enterText(find.byType(TextField), 'new.example.com');
      await tester.tap(find.text('Verify and connect'));
      await tester.pumpAndSettle();
      expect(verified, ['https://new.example.com']);
      expect(harness.auth.calls, ['server https://new.example.com true']);
      expect(find.byType(FormPage), findsNothing);
    });

    testWidgets('an unreachable one is explained below the field', (
      tester,
    ) async {
      final harness = await _pump(
        tester,
        discover: (_) async => throw const ServerDiscoveryException(
          ServerDiscoveryFailure.unavailable,
          'offline',
        ),
      );
      await _open(tester, 'Server address');
      await tester.enterText(find.byType(TextField), 'http://x.example.com');
      await tester.tap(find.text('Verify and connect'));
      await tester.pumpAndSettle();
      expect(find.textContaining('Enter an HTTPS origin'), findsOneWidget);
      await tester.enterText(find.byType(TextField), 'x.example.com');
      await tester.pump();
      expect(find.textContaining('Enter an HTTPS origin'), findsNothing);
      await tester.tap(find.text('Verify and connect'));
      await tester.pumpAndSettle();
      expect(find.textContaining('Could not verify'), findsOneWidget);
      expect(harness.auth.calls, isEmpty);
    });
  });

  testWidgets('a field is announced by its label', (tester) async {
    final handle = tester.ensureSemantics();
    await _pump(tester);
    await _open(tester, 'Change password');
    expect(
      tester.getSemantics(_field('Current password')),
      isSemantics(
        label: 'Current password',
        isTextField: true,
        isObscured: true,
      ),
    );
    handle.dispose();
  });

  for (final (name, size, scale, theme) in [
    ('small phone, large text', const Size(320, 568), 2.0, AppTheme.dark),
    ('sideways', const Size(740, 360), 1.0, AppTheme.dark),
    ('light mode', const Size(390, 844), 1.3, AppTheme.light),
  ]) {
    testWidgets('every page fits: $name', (tester) async {
      await _pump(tester, size: size, textScale: scale, theme: theme);
      for (final title in [
        'Server address',
        'Change password',
        'Signed-in Devices',
        'Delete account',
      ]) {
        await _open(tester, title);
        expect(find.byType(FormPage), findsOneWidget, reason: title);
        expect(tester.takeException(), isNull, reason: title);
        await tester.tap(find.byType(BackButton));
        await tester.pumpAndSettle();
      }
      await tester.ensureVisible(find.text('Support'));
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
    });
  }
}
