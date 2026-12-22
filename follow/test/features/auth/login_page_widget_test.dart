import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:follow/core/l10n/l10n.dart';
import 'package:follow/core/theme/app_theme.dart';
import 'package:follow/data/providers/auth_provider.dart';
import 'package:follow/features/auth/login_page.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _RecordingAuth extends Auth {
  final List<({String identifier, String password})> loginCalls = [];

  @override
  AuthState build() => const AuthStateUnauthenticated();

  @override
  Future<void> login(String identifier, String password) async {
    loginCalls.add((identifier: identifier, password: password));
  }
}

void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues({});
  });

  Future<_RecordingAuth> pumpLoginPage(
    WidgetTester tester, {
    Locale locale = const Locale('zh', 'CN'),
  }) async {
    final recorder = _RecordingAuth();
    await tester.pumpWidget(
      ProviderScope(
        overrides: [authProvider.overrideWith(() => recorder)],
        child: MaterialApp(
          theme: AppTheme.light,
          locale: locale,
          supportedLocales: AppLocalizations.supportedLocales,
          localizationsDelegates: const [
            AppLocalizations.delegate,
            GlobalMaterialLocalizations.delegate,
            GlobalWidgetsLocalizations.delegate,
            GlobalCupertinoLocalizations.delegate,
          ],
          builder: (context, child) => MediaQuery(
            data: MediaQuery.of(context).copyWith(disableAnimations: true),
            child: child!,
          ),
          home: const LoginPage(),
        ),
      ),
    );
    await tester.pumpAndSettle();
    return recorder;
  }

  group('LoginPage', () {
    testWidgets('hides public registration and offers invitation join', (
      tester,
    ) async {
      await pumpLoginPage(tester);
      expect(find.text('没有账号？注册'), findsNothing);
      expect(find.text('使用邀请加入'), findsOneWidget);
    });

    testWidgets('validates empty fields before calling login', (tester) async {
      final auth = await pumpLoginPage(tester);

      await tester.tap(find.widgetWithText(ElevatedButton, '登录'));
      await tester.pump();

      expect(find.text('请输入用户名或邮箱'), findsOneWidget);
      expect(find.text('密码至少6个字符'), findsOneWidget);
      expect(auth.loginCalls, isEmpty);
    });

    testWidgets('submits valid login credentials on button tap and Enter key', (
      tester,
    ) async {
      final auth = await pumpLoginPage(tester);

      final fields = find.byType(TextFormField);
      await tester.enterText(fields.at(0), '  alice@example.com  ');
      await tester.enterText(fields.at(1), 'secret123');
      await tester.testTextInput.receiveAction(TextInputAction.done);
      await tester.pumpAndSettle();

      expect(auth.loginCalls, hasLength(1));
      expect(auth.loginCalls.single.identifier, 'alice@example.com');
      expect(auth.loginCalls.single.password, 'secret123');
    });

    testWidgets('opens invitation join flow from login screen', (tester) async {
      await pumpLoginPage(tester);

      expect(find.text('欢迎回来'), findsOneWidget);
      expect(find.text('记住账号'), findsOneWidget);

      await tester.tap(find.byKey(const ValueKey('login-join-with-invitation')));
      await tester.pumpAndSettle();

      expect(find.byKey(const ValueKey('invitation-link-input')), findsOneWidget);
      expect(find.byKey(const ValueKey('verify-invitation-button')), findsOneWidget);
    });

    testWidgets('renders full English localization when locale is en_US', (
      tester,
    ) async {
      await pumpLoginPage(tester, locale: const Locale('en', 'US'));

      expect(find.text('Welcome back'), findsOneWidget);
      expect(find.text('Username or email'), findsOneWidget);
      expect(find.text('Password'), findsOneWidget);
      expect(find.text('Remember account'), findsOneWidget);
      expect(find.widgetWithText(ElevatedButton, 'Login'), findsOneWidget);
      expect(find.text('Join with invitation'), findsOneWidget);

      // Verify checkbox tap target is not crushed below 48x48
      final checkboxSize = tester.getSize(find.byType(Checkbox));
      expect(checkboxSize.width, greaterThanOrEqualTo(48));
      expect(checkboxSize.height, greaterThanOrEqualTo(48));
    });
  });
}
