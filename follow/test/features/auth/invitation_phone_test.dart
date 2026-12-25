import 'dart:async';

import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:follow/core/l10n/l10n.dart';
import 'package:follow/core/theme/app_theme.dart';
import 'package:follow/data/models/server_instance.dart';
import 'package:follow/data/models/server_invitation.dart';
import 'package:follow/data/models/user.dart';
import 'package:follow/data/providers/audio_provider.dart';
import 'package:follow/data/providers/auth_provider.dart';
import 'package:follow/data/services/server/invitation_service.dart';
import 'package:follow/features/auth/invitation_join_page.dart';
import 'package:follow/features/auth/invitation_rack.dart';
import 'package:follow/features/onboarding/invitation_scanner_page.dart';
import 'package:follow/shared/widgets/orbit/form_page.dart';
import 'package:follow/shared/widgets/orbit/pill_buttons.dart';
import 'package:follow/shared/widgets/orbit/tab_field.dart';
import 'package:follow/shared/widgets/surfaces/glass_panel.dart';
import 'package:mobile_scanner/mobile_scanner.dart';
import 'package:shared_preferences/shared_preferences.dart';

const _token = 'abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQ';
const _link =
    'https://music.example.com/invite#server=https%3A%2F%2Fmusic.example.com&token=$_token';

class _Auth extends Auth {
  final signedIn = <String>[];

  @override
  AuthState build() => const AuthStateUnauthenticated();

  @override
  Future<void> completeInvitationSignIn({
    required String serverOrigin,
    required AuthResponse authResponse,
  }) async => signedIn.add('$serverOrigin ${authResponse.user.username}');
}

class _Service implements InvitationService {
  _Service(this.world);
  final _World world;

  @override
  Future<ServerInvitationInspection> inspect(String token) async {
    world.inspected.add(token);
    await world.gate?.future;
    if (world.refusal case final code?) throw _refused(code);
    return ServerInvitationInspection(
      id: '1',
      role: 'Member',
      expiresAt: DateTime.utc(2030),
      intendedEmail: world.email,
    );
  }

  @override
  Future<AuthResponse> accept({
    required String token,
    required String username,
    required String email,
    required String password,
    required String deviceName,
  }) async {
    world.accepted.add('$username / $email / $password');
    if (username == 'taken') throw _refused('identity_conflict');
    return AuthResponse(
      accessToken: 'a',
      refreshToken: 'r',
      sessionId: 's',
      expiresAt: DateTime.utc(2030),
      user: User(id: 'u', username: username, email: email, role: 'Member'),
    );
  }

  DioException _refused(String code) {
    final options = RequestOptions();
    return DioException(
      requestOptions: options,
      response: Response(requestOptions: options, data: {'errorCode': code}),
    );
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _World {
  final auth = _Auth();
  final inspected = <String>[];
  final accepted = <String>[];
  String? email;
  String? refusal;
  Completer<void>? gate;
}

class _Camera extends MobileScannerPlatform {
  _Camera([this.failure]);
  final MobileScannerErrorCode? failure;
  final codes = StreamController<BarcodeCapture?>.broadcast();

  void find(String text, {BarcodeFormat format = BarcodeFormat.qrCode}) =>
      codes.add(
        BarcodeCapture(
          barcodes: [Barcode(rawValue: text, format: format)],
        ),
      );

  @override
  Stream<BarcodeCapture?> get barcodesStream => codes.stream;
  @override
  Stream<TorchState> get torchStateStream => const Stream.empty();
  @override
  Stream<double> get zoomScaleStateStream => const Stream.empty();
  @override
  Widget buildCameraView() => const SizedBox.expand();
  @override
  Future<MobileScannerViewAttributes> start(StartOptions startOptions) async {
    if (failure case final code?) throw MobileScannerException(errorCode: code);
    return const MobileScannerViewAttributes(
      cameraDirection: CameraFacing.back,
      currentTorchMode: TorchState.off,
      size: Size(720, 1280),
    );
  }

  @override
  Future<void> stop({bool force = false}) async {}
  @override
  Future<void> dispose() async {}
}

Future<_World> _pump(
  WidgetTester tester, {
  Size size = const Size(390, 844),
  double textScale = 1,
  ThemeData? theme,
  String? initialLink,
  _World? world,
}) async {
  tester.view.devicePixelRatio = 1;
  tester.view.physicalSize = size;
  addTearDown(tester.view.reset);
  SharedPreferences.setMockInitialValues({});
  final it = world ?? _World();
  await tester.pumpWidget(
    ProviderScope(
      overrides: [
        authProvider.overrideWith(() => it.auth),
        currentTrackProvider.overrideWithValue(null),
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
            disableAnimations: true,
          ),
          child: child!,
        ),
        home: Builder(
          builder: (context) => TextButton(
            onPressed: () => Navigator.of(context).push(
              MaterialPageRoute<bool>(
                builder: (_) => InvitationJoinPage(
                  initialLink: initialLink,
                  discoverServer: (origin, {required allowDebugHttp}) async =>
                      ServerInstance(
                        origin: origin,
                        instanceId: 'i',
                        name: 'Home',
                        protocolVersion: 1,
                        minimumClientVersion: '1.0.0',
                        apiBasePath: '/api',
                        capabilities: const {'invitations': true},
                        privacyPolicyUrl: origin,
                        termsUrl: origin,
                        supportUrl: origin,
                        verifiedAt: DateTime.utc(2026),
                      ),
                  createInvitationService: (_) => _Service(it),
                ),
              ),
            ),
            child: const Text('start'),
          ),
        ),
      ),
    ),
  );
  await tester.tap(find.text('start'));
  await tester.pumpAndSettle();
  return it;
}

Finder _field(String label) => find.descendant(
  of: find.widgetWithText(TabField, label),
  matching: find.byType(TextField),
);

MainPill _pill(WidgetTester tester, String label) =>
    tester.widget(find.widgetWithText(MainPill, label));

_Camera _useCamera([MobileScannerErrorCode? failure]) {
  final before = MobileScannerPlatform.instance;
  final camera = _Camera(failure);
  // Otherwise it waits for the camera of the previous test.
  MobileScannerController.resetPlatformSessionOwner();
  MobileScannerPlatform.instance = camera;
  addTearDown(() => MobileScannerPlatform.instance = before);
  return camera;
}

void main() {
  setUpAll(() async {
    final loader = FontLoader(AppTheme.fontFamily)
      ..addFont(rootBundle.load('assets/fonts/Jost.ttf'));
    await loader.load();
  });

  void clipboard(WidgetTester tester, String? text, {bool refused = false}) {
    final messenger = tester.binding.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(
      SystemChannels.platform,
      (call) async => switch (call.method) {
        'Clipboard.getData' when text != null => {'text': text},
        'Clipboard.hasStrings' => {'value': text != null || refused},
        _ => null,
      },
    );
    addTearDown(
      () => messenger.setMockMethodCallHandler(SystemChannels.platform, null),
    );
  }

  testWidgets('a pasted link leads to the account and into the app', (
    tester,
  ) async {
    clipboard(tester, ' $_link\n');
    final world = await _pump(tester);
    expect(find.byType(EmptySlot), findsOneWidget);
    expect(find.byType(GlassPanel), findsNothing);
    expect(_pill(tester, 'Verify invitation').onPressed, isNull);

    await tester.tap(find.text('Paste'));
    await tester.pump();
    expect(find.text(_link), findsOneWidget);
    await tester.tap(find.widgetWithText(MainPill, 'Verify invitation'));
    await tester.pumpAndSettle();
    expect(world.inspected, [_token]);
    expect(find.byType(EmptySlot), findsNothing);
    expect(find.byType(ServerSleeve), findsOneWidget);
    expect(find.text('Home'), findsOneWidget);
    expect(find.text('https://music.example.com · Member'), findsOneWidget);
    expect(
      tester.getBottomLeft(find.widgetWithText(MainPill, 'Join server')).dy,
      lessThanOrEqualTo(844 - 34),
    );

    await tester.enterText(_field('Username'), ' jo2 ');
    await tester.enterText(_field('Email'), 'jo@example.com');
    await tester.enterText(_field('Password'), 'secret1');
    await tester.tap(find.widgetWithText(MainPill, 'Join server'));
    await tester.pumpAndSettle();
    expect(world.accepted, ['jo2 / jo@example.com / secret1']);
    expect(world.auth.signedIn, ['https://music.example.com jo2']);
    expect(find.byType(InvitationJoinPage), findsNothing);
  });

  testWidgets('says so when there is nothing to paste', (tester) async {
    clipboard(tester, null);
    await _pump(tester);
    await tester.tap(find.text('Paste'));
    await tester.pump();
    expect(find.text('There is no text to paste'), findsOneWidget);
    await tester.pumpAndSettle(const Duration(seconds: 5));
  });

  testWidgets('says how to paste after iOS was told not to allow it', (
    tester,
  ) async {
    clipboard(tester, null, refused: true);
    await _pump(tester);
    await tester.tap(find.text('Paste'));
    await tester.pump();
    expect(find.textContaining('Hold the field to paste'), findsOneWidget);
    await tester.pumpAndSettle(const Duration(seconds: 5));
  });

  testWidgets('a bad link is explained until it is changed', (tester) async {
    final world = await _pump(
      tester,
      world: _World()..refusal = 'invitation_used',
    );
    await tester.enterText(_field('Invitation link'), 'hello');
    await tester.pump();
    await tester.tap(find.widgetWithText(MainPill, 'Verify invitation'));
    await tester.pumpAndSettle();
    expect(find.textContaining('Invalid invitation link'), findsOneWidget);
    expect(world.inspected, isEmpty);

    await tester.enterText(_field('Invitation link'), _link);
    await tester.pump();
    expect(find.byType(FieldErrorLine), findsNothing);
    await tester.tap(find.widgetWithText(MainPill, 'Verify invitation'));
    await tester.pumpAndSettle();
    expect(find.textContaining('already been used'), findsOneWidget);

    await tester.tap(find.byTooltip('Clear the link'));
    await tester.pumpAndSettle();
    expect(find.byType(FieldErrorLine), findsNothing);
    expect(find.text('Paste'), findsOneWidget);
    expect(_pill(tester, 'Verify invitation').onPressed, isNull);
  });

  testWidgets('back from the account returns to the link', (tester) async {
    await _pump(tester, initialLink: _link);
    expect(find.text('Create account'), findsOneWidget);
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(find.text('Join with invitation'), findsOneWidget);
    expect(find.text(_link), findsOneWidget);
    await tester.tap(find.byType(BackButton));
    await tester.pumpAndSettle();
    expect(find.byType(InvitationJoinPage), findsNothing);
  });

  testWidgets('mistakes and refusals show on the account page', (tester) async {
    final world = await _pump(
      tester,
      initialLink: _link,
      world: _World()..email = 'jo@example.com',
    );
    final email = tester.widget<TextField>(_field('Email'));
    expect(email.readOnly, isTrue);
    expect(email.controller!.text, 'jo@example.com');
    expect(find.bySemanticsLabel('Set by your administrator'), findsOneWidget);
    await tester.tap(_field('Username'));
    await tester.testTextInput.receiveAction(TextInputAction.next);
    await tester.pumpAndSettle();
    final password = tester.widget<TextField>(_field('Password'));
    expect(password.focusNode!.hasFocus, isTrue);

    await tester.tap(find.widgetWithText(MainPill, 'Join server'));
    await tester.pumpAndSettle();
    expect(find.byType(FieldErrorLine), findsNWidgets(2));
    expect(world.accepted, isEmpty);

    await tester.enterText(_field('Username'), 'taken');
    await tester.enterText(_field('Password'), 'sec ret1');
    await tester.pump();
    expect(find.text('Password cannot contain whitespace'), findsOneWidget);
    await tester.enterText(_field('Password'), 'secret1');
    await tester.testTextInput.receiveAction(TextInputAction.done);
    await tester.pumpAndSettle();
    expect(find.textContaining('already taken'), findsOneWidget);
    expect(world.auth.signedIn, isEmpty);
    await tester.enterText(_field('Username'), 'jo2');
    await tester.pump();
    expect(find.byType(FieldErrorLine), findsNothing);
  });

  testWidgets('a scanned code is checked while the camera shows', (
    tester,
  ) async {
    final camera = _useCamera();
    final world = await _pump(tester, world: _World()..gate = Completer());
    await tester.tap(find.text('Scan QR code'));
    await tester.pumpAndSettle();
    expect(find.textContaining('Point the camera'), findsOneWidget);

    camera.find('4006381333931', format: BarcodeFormat.ean13);
    await tester.pump();
    await tester.pump();
    expect(find.text('Verifying invitation…'), findsNothing);

    camera
      ..find(_link)
      ..find(_link);
    await tester.pump();
    await tester.pump();
    expect(find.text('Verifying invitation…'), findsOneWidget);
    world.gate!.complete();
    await tester.pumpAndSettle();
    expect(find.byType(InvitationScannerPage), findsNothing);
    expect(find.byType(ServerSleeve), findsOneWidget);
    expect(world.inspected, hasLength(1));
  });

  testWidgets('a wrong code leads back to the link with the reason', (
    tester,
  ) async {
    final camera = _useCamera();
    await _pump(tester);
    await tester.tap(find.text('Scan QR code'));
    await tester.pumpAndSettle();
    camera.find('hello');
    await tester.pumpAndSettle();
    expect(find.byType(InvitationScannerPage), findsNothing);
    expect(find.text('hello'), findsOneWidget);
    expect(find.textContaining('Invalid invitation link'), findsOneWidget);

    await tester.tap(find.text('Scan QR code'));
    await tester.pumpAndSettle();
    camera.find(_link);
    await tester.pumpAndSettle();
    expect(find.byType(ServerSleeve), findsOneWidget);
  });

  testWidgets('leaving the camera early closes only the camera', (
    tester,
  ) async {
    final camera = _useCamera();
    final world = await _pump(tester, world: _World()..gate = Completer());
    await tester.tap(find.text('Scan QR code'));
    await tester.pumpAndSettle();
    camera.find(_link);
    await tester.pump();
    await tester.pump();
    await tester.tap(find.text('Paste the link instead'));
    await tester.pump();
    world.gate!.complete();
    await tester.pumpAndSettle();
    expect(find.byType(InvitationScannerPage), findsNothing);
    expect(find.byType(ServerSleeve), findsOneWidget);
  });

  for (final (code, title) in [
    (MobileScannerErrorCode.permissionDenied, 'The camera is off'),
    (MobileScannerErrorCode.unsupported, 'The camera can’t be used'),
  ]) {
    testWidgets('without a camera the way back stays: ${code.name}', (
      tester,
    ) async {
      _useCamera(code);
      await _pump(tester);
      await tester.tap(find.text('Scan QR code'));
      await tester.pumpAndSettle();
      expect(find.text(title), findsOneWidget);
      expect(find.textContaining('Point the camera'), findsNothing);
      await tester.tap(find.text('Paste the link instead'));
      await tester.pumpAndSettle();
      expect(find.text('Verify invitation'), findsOneWidget);
    });
  }

  for (final (name, size, scale, theme) in [
    ('small phone, large text', const Size(320, 568), 2.0, AppTheme.dark),
    ('sideways', const Size(740, 360), 1.0, AppTheme.dark),
    ('light mode', const Size(390, 844), 1.3, AppTheme.light),
  ]) {
    testWidgets('fits: $name', (tester) async {
      final camera = _useCamera();
      await _pump(tester, size: size, textScale: scale, theme: theme);
      await tester.ensureVisible(find.text('Scan QR code'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Scan QR code'));
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      final hint = tester.getRect(find.textContaining('Point the camera'));
      final pill = tester.getRect(find.byType(OutlinedPill));
      expect(hint.bottom, lessThanOrEqualTo(pill.top));
      final title = tester.getRect(find.byType(FormPageHeader));
      expect(hint.top - title.bottom, greaterThan(100));
      camera.find(_link);
      await tester.pumpAndSettle();
      expect(find.byType(ServerSleeve), findsOneWidget);
      await tester.ensureVisible(find.text('Join server'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Join server'));
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
    });
  }

  testWidgets('wide screens keep the card', (tester) async {
    final world = await _pump(
      tester,
      size: const Size(1200, 800),
      initialLink: _link,
    );
    expect(find.byType(GlassPanel), findsOneWidget);
    expect(find.byType(InvitationRack), findsNothing);
    expect(find.text('Confirm and join server'), findsOneWidget);
    expect(world.inspected, [_token]);
  });
}
