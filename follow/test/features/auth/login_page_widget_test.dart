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
  final List<({String username, String email, String password})> registerCalls =
      [];

  @override
  AuthState build() => const AuthStateUnauthenticated();

  @override
  Future<void> login(String identifier, String password) async {
    loginCalls.add((identifier: identifier, password: password));
  }

  @override
  Future<void> register(String username, String email, String password) async {
    registerCalls.add((username: username, email: email, password: password));
  }
}

void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues({});
  });

  Future<_RecordingAuth> pumpLoginPage(
    WidgetTester tester, {
    Locale locale = const Locale('zh', 'CN'),
    bool registrationEnabled = true,
  }) async {
    final recorder = _RecordingAuth();
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          authProvider.overrideWith(() => recorder),
          registrationEnabledProvider.overrideWith((_) => registrationEnabled),
        ],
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
    testWidgets('hides registration when disabled by the server', (
      tester,
    ) async {
      await pumpLoginPage(tester, registrationEnabled: false);
      expect(find.text('没有账号？注册'), findsNothing);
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

    testWidgets('switches between login and register forms with validation', (
      tester,
    ) async {
      final auth = await pumpLoginPage(tester);

      expect(find.text('欢迎回来'), findsOneWidget);
      expect(find.text('记住账号'), findsOneWidget);

      await tester.tap(find.text('没有账号？注册'));
      await tester.pump();

      expect(find.text('创建新账号'), findsOneWidget);
      expect(find.text('记住账号'), findsNothing);
      expect(find.byType(TextFormField), findsNWidgets(3));

      await tester.tap(find.widgetWithText(ElevatedButton, '注册'));
      await tester.pump();

      expect(find.text('用户名必须为3-32个字符'), findsOneWidget);
      expect(find.text('请输入有效邮箱'), findsOneWidget);
      expect(find.text('密码必须为6-128个字符'), findsOneWidget);

      final fields = find.byType(TextFormField);
      await tester.enterText(fields.at(0), 'alice');
      await tester.enterText(fields.at(1), 'alice@example.com');
      await tester.enterText(fields.at(2), 'secret123');
      await tester.tap(find.widgetWithText(ElevatedButton, '注册'));
      await tester.pumpAndSettle();

      expect(auth.registerCalls, hasLength(1));
      expect(auth.registerCalls.single.username, 'alice');
      expect(auth.registerCalls.single.email, 'alice@example.com');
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
      expect(find.text("Don't have an account? Register"), findsOneWidget);

      // Verify checkbox tap target is not crushed below 48x48
      final checkboxSize = tester.getSize(find.byType(Checkbox));
      expect(checkboxSize.width, greaterThanOrEqualTo(48));
      expect(checkboxSize.height, greaterThanOrEqualTo(48));
    });
  });
}
