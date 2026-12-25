import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:follow/core/config/app_config.dart';
import 'package:follow/core/l10n/l10n.dart';
import 'package:follow/core/theme/app_theme.dart';
import 'package:follow/core/theme/follow_theme_tokens.dart';
import 'package:follow/data/providers/audio_provider.dart';
import 'package:follow/data/providers/auth_provider.dart';
import 'package:follow/features/auth/login_page.dart';
import 'package:follow/features/auth/login_dial.dart';
import 'package:follow/shared/widgets/orbit/folder.dart';
import 'package:follow/shared/widgets/orbit/form_page.dart';
import 'package:follow/shared/widgets/orbit/spinning.dart';
import 'package:follow/shared/widgets/orbit/tab_field.dart';
import 'package:follow/shared/widgets/surfaces/glass_panel.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _Auth extends Auth {
  final calls = <String>[];
  @override
  AuthState build() => const AuthStateUnauthenticated();
  @override
  Future<void> login(String identifier, String password) async {
    calls.add('$identifier / $password');
    state = const AuthStateLoading();
  }

  void fail(String message, {bool badCredentials = false}) =>
      state = AuthStateError(message, badCredentials: badCredentials);
}

Future<_Auth> _pump(
  WidgetTester tester, {
  Size size = const Size(390, 844),
  EdgeInsets padding = const EdgeInsets.only(top: 47, bottom: 34),
  double textScale = 1,
  ThemeData? theme,
  Map<String, Object> saved = const {},
  Locale locale = const Locale('en', 'US'),
}) async {
  tester.view.devicePixelRatio = 1;
  tester.view.physicalSize = size;
  addTearDown(tester.view.reset);
  SharedPreferences.setMockInitialValues(saved);
  final auth = _Auth();
  await tester.pumpWidget(
    ProviderScope(
      overrides: [
        authProvider.overrideWith(() => auth),
        currentTrackProvider.overrideWithValue(null),
      ],
      child: MaterialApp(
        theme: theme ?? AppTheme.dark,
        locale: locale,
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
            padding: padding,
            disableAnimations: true,
          ),
          child: child!,
        ),
        home: const LoginPage(),
      ),
    ),
  );
  await tester.pumpAndSettle();
  return auth;
}

Finder _field(String label) => find.descendant(
  of: find.widgetWithText(TabField, label),
  matching: find.byType(TextField),
);

ScrollPosition _scroll(WidgetTester tester) => tester
    .state<ScrollableState>(
      find
          .descendant(
            of: find.byType(CustomScrollView),
            matching: find.byType(Scrollable),
          )
          .first,
    )
    .position;

final _error = AppTheme.dark.extension<FollowThemeTokens>()!.error;

Color? _outline(WidgetTester tester, String label) => tester
    .widget<Folder>(
      find.descendant(
        of: find.widgetWithText(TabField, label),
        matching: find.byType(Folder),
      ),
    )
    .lineColor;

void main() {
  setUpAll(() async {
    final loader = FontLoader(AppTheme.fontFamily)
      ..addFont(rootBundle.load('assets/fonts/Jost.ttf'));
    await loader.load();
  });

  testWidgets('phones show the dial and fit without scrolling', (tester) async {
    for (final size in const [Size(390, 844), Size(375, 667)]) {
      await _pump(tester, size: size);
      expect(find.byType(LoginDial), findsOneWidget);
      expect(find.byType(GlassPanel), findsNothing);
      expect(
        tester.getBottomLeft(find.text('Server')).dy,
        lessThanOrEqualTo(size.height - 34),
      );
      expect(_scroll(tester).maxScrollExtent, 0);
      expect(
        tester.getTopLeft(find.byType(LoginButton)).dy,
        greaterThan(tester.getBottomLeft(find.byType(CheckLine)).dy),
      );
    }
  });

  testWidgets('the login button stays above the keyboard', (tester) async {
    for (final (size, top, keyboard) in const [
      (Size(390, 844), 47.0, 336.0),
      (Size(375, 667), 20.0, 260.0),
    ]) {
      final auth = await _pump(
        tester,
        size: size,
        padding: EdgeInsets.only(top: top),
      );
      final joinAt = tester.getCenter(find.text('Invitation'));
      tester.view.viewInsets = FakeViewPadding(bottom: keyboard);
      await tester.pumpAndSettle();
      expect(_scroll(tester).maxScrollExtent, 0);
      expect(
        tester.getBottomLeft(find.byType(LoginButton)).dy,
        lessThanOrEqualTo(size.height - keyboard),
      );
      expect(
        tester.getTopLeft(find.byType(LoginButton)).dy,
        greaterThanOrEqualTo(tester.getBottomLeft(find.byType(CheckLine)).dy),
      );
      // Joining and the server have left, and cannot be hit by accident.
      expect(find.text('Invitation').hitTestable(), findsNothing);
      await tester.enterText(_field('Username or email'), 'jo');
      await tester.enterText(_field('Password'), 'secret1');
      await tester.tap(find.byType(LoginButton));
      await tester.pump();
      expect(auth.calls, ['jo / secret1']);
      expect(tester.testTextInput.isVisible, isFalse);
      tester.view.viewInsets = FakeViewPadding.zero;
      await tester.pumpAndSettle();
      expect(tester.getCenter(find.text('Invitation')), joinAt);
      await tester.pumpWidget(const SizedBox());
    }
  });

  testWidgets('a tap beside the fields closes the keyboard', (tester) async {
    await _pump(tester);
    await tester.tap(_field('Password'));
    await tester.pump();
    expect(tester.testTextInput.isVisible, isTrue);
    await tester.tapAt(const Offset(360, 120));
    await tester.pump();
    expect(tester.testTextInput.isVisible, isFalse);
  });

  testWidgets('screen readers hear full names and the server', (tester) async {
    final handle = tester.ensureSemantics();
    await _pump(tester);
    expect(find.bySemanticsLabel('Join with invitation'), findsOneWidget);
    expect(
      tester.getSemantics(find.bySemanticsLabel('Server address')).value,
      AppConfig.apiBaseUrl,
    );
    handle.dispose();
  });

  testWidgets('a wrong password marks both fields until one is changed', (
    tester,
  ) async {
    final auth = await _pump(tester);
    const wrong = 'Invalid username/email or password';
    auth.fail(wrong, badCredentials: true);
    await tester.pumpAndSettle();
    expect(find.text(wrong), findsOneWidget);
    expect(find.byType(SnackBar), findsNothing);
    expect(_outline(tester, 'Username or email'), _error);
    expect(_outline(tester, 'Password'), _error);
    await tester.enterText(_field('Password'), 'x');
    await tester.pumpAndSettle();
    expect(find.text(wrong), findsNothing);
    expect(_outline(tester, 'Username or email'), isNot(_error));
  });

  testWidgets('other trouble is told without blaming the fields', (
    tester,
  ) async {
    final auth = await _pump(tester);
    auth.fail('No connection');
    await tester.pumpAndSettle();
    expect(find.text('No connection'), findsOneWidget);
    expect(_outline(tester, 'Username or email'), isNot(_error));
    expect(_outline(tester, 'Password'), isNot(_error));
  });

  testWidgets('trouble on a page above does not land on the login page', (
    tester,
  ) async {
    final auth = await _pump(tester);
    await tester.tap(find.text('Server'));
    await tester.pumpAndSettle();
    auth.fail('No connection');
    await tester.pumpAndSettle();
    expect(find.byType(SnackBar), findsNothing);
    expect(find.byType(FieldErrorLine, skipOffstage: false), findsNothing);
  });

  testWidgets('mistakes are explained and go away once corrected', (
    tester,
  ) async {
    final auth = await _pump(tester);
    await tester.tap(find.byType(LoginButton));
    await tester.pump();
    const noName = 'Please enter your username or email';
    const tooShort = 'Password must be at least 6 characters';
    expect(find.text(noName), findsOneWidget);
    expect(find.text(tooShort), findsOneWidget);
    expect(auth.calls, isEmpty);
    await tester.enterText(_field('Username or email'), ' jo ');
    await tester.enterText(_field('Password'), 'secret1');
    await tester.pump();
    expect(find.text(noName), findsNothing);
    expect(find.text(tooShort), findsNothing);

    await tester.testTextInput.receiveAction(TextInputAction.done);
    await tester.pumpAndSettle();
    expect(auth.calls, ['jo / secret1']);
    expect(find.byType(RecordSpinner), findsOneWidget);
    // Nothing is sent twice.
    await tester.tap(find.byType(LoginButton));
    await tester.pump();
    expect(auth.calls, hasLength(1));

    auth.fail('Invalid username/email or password');
    await tester.pumpAndSettle();
    expect(find.text('Invalid username/email or password'), findsOneWidget);
    expect(find.byType(RecordSpinner), findsNothing);
  });

  testWidgets('next on the keyboard leads to the password', (tester) async {
    await _pump(tester);
    await tester.tap(_field('Username or email'));
    await tester.testTextInput.receiveAction(TextInputAction.next);
    await tester.pumpAndSettle();
    final password = tester.widget<TextField>(_field('Password'));
    expect(password.focusNode!.hasFocus, isTrue);
  });

  testWidgets('the account is remembered only when ticked', (tester) async {
    await _pump(tester);
    await tester.enterText(_field('Username or email'), 'jo');
    await tester.enterText(_field('Password'), 'secret1');
    await tester.tap(find.byType(CheckLine));
    await tester.pump();
    await tester.tap(find.byType(LoginButton));
    await tester.pumpAndSettle();
    final prefs = await SharedPreferences.getInstance();
    final values = [for (final key in prefs.getKeys()) prefs.get(key)];
    expect(values, contains('jo'));
    expect(values, isNot(contains('secret1')));
  });

  testWidgets('the server page opens without the sign-out notice', (
    tester,
  ) async {
    await _pump(tester);
    await tester.tap(find.text('Server'));
    await tester.pumpAndSettle();
    expect(find.byType(FormPage), findsOneWidget);
    expect(find.textContaining('signs you out'), findsNothing);
  });

  for (final (name, size, scale, theme) in [
    ('small phone, large text', const Size(320, 568), 2.0, AppTheme.dark),
    ('sideways', const Size(740, 360), 1.0, AppTheme.dark),
    ('light mode', const Size(390, 844), 1.3, AppTheme.light),
  ]) {
    testWidgets('fits: $name', (tester) async {
      await _pump(tester, size: size, textScale: scale, theme: theme);
      expect(tester.takeException(), isNull);
      await tester.ensureVisible(find.text('Server'));
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
    });
  }

  testWidgets('fits in Chinese', (tester) async {
    await _pump(
      tester,
      size: const Size(320, 568),
      textScale: 1.3,
      locale: const Locale('zh', 'CN'),
    );
    expect(tester.takeException(), isNull);
    expect(find.text('邀请'), findsOneWidget);
    expect(find.text('服务器'), findsOneWidget);
  });

  testWidgets('wide screens keep the card', (tester) async {
    await _pump(tester, size: const Size(1200, 800));
    expect(find.byType(GlassPanel), findsOneWidget);
    expect(find.byType(LoginDial), findsNothing);
  });
}
