import 'package:auto_route/auto_route.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:follow/app.dart';
import 'package:follow/core/theme/theme_provider.dart';
import 'package:follow/data/providers/auth_provider.dart';
import 'package:follow/data/services/api/api_client.dart';
import 'package:follow/data/services/auth/secure_token_store.dart';
import 'package:follow/features/auth/login_page.dart';
import 'package:follow/features/search/search_page.dart';
import 'package:follow/router/app_router.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Starts signed out, then goes wherever the test wants.
class _Auth extends Auth {
  @override
  AuthState build() {
    Future.microtask(() => state = const AuthStateUnauthenticated());
    return const AuthStateLoading();
  }

  void signOut() => state = const AuthStateUnauthenticated();
  void loading() => state = const AuthStateLoading();
}

Future<void> _start(WidgetTester tester, {_Auth? auth}) async {
  tester.view.devicePixelRatio = 1;
  tester.view.physicalSize = const Size(390, 844);
  addTearDown(tester.view.reset);
  FlutterSecureStorage.setMockInitialValues({});
  SharedPreferences.setMockInitialValues({});
  final prefs = await SharedPreferences.getInstance();
  await tester.pumpWidget(
    ProviderScope(
      overrides: [
        sharedPreferencesProvider.overrideWithValue(prefs),
        if (auth != null) authProvider.overrideWith(() => auth),
      ],
      child: const FollowApp(),
    ),
  );
  await _settle(tester);
}

/// The record on the page never stops turning.
Future<void> _settle(WidgetTester tester) async {
  for (var i = 0; i < 20; i++) {
    await tester.pump(const Duration(milliseconds: 100));
  }
}

void _expectOneLogin(WidgetTester tester) {
  expect(find.byType(LoginPage, skipOffstage: false), findsOneWidget);
  final navigator = tester.state<NavigatorState>(find.byType(Navigator).first);
  expect(navigator.canPop(), isFalse);
}

void main() {
  testWidgets('starting signed out opens one login page', (tester) async {
    await _start(tester);
    _expectOneLogin(tester);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('one login page when the app is signed out first', (
    tester,
  ) async {
    // Here the app hears of it before the guard has read the stored session.
    final auth = _Auth();
    await _start(tester, auth: auth);
    _expectOneLogin(tester);

    auth.loading();
    await tester.pump();
    auth.signOut();
    await _settle(tester);
    _expectOneLogin(tester);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('a guarded page leads back to the one login page', (
    tester,
  ) async {
    await _start(tester);
    final router = AutoRouter.of(tester.element(find.byType(LoginPage)));
    router.root.push(const SearchRoute()).ignore();
    await _settle(tester);
    _expectOneLogin(tester);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('every sign-out leads to the login page', (tester) async {
    final auth = _Auth();
    await _start(tester, auth: auth);
    final router =
        AutoRouter.of(tester.element(find.byType(LoginPage))).root as AppRouter;
    addTearDown(ApiClient.tokenStore.clearTokens);
    for (var round = 0; round < 2; round++) {
      await ApiClient.tokenStore.writeTokens(
        const AuthTokenPair(accessToken: 'a', refreshToken: 'r'),
      );
      auth.loading();
      router.replaceAll([const SearchRoute()]).ignore();
      await _settle(tester);
      expect(find.byType(SearchPage), findsOneWidget);
      expect(find.byType(LoginPage, skipOffstage: false), findsNothing);

      await ApiClient.tokenStore.clearTokens();
      auth.signOut();
      await _settle(tester);
      _expectOneLogin(tester);
      expect(find.byType(SearchPage, skipOffstage: false), findsNothing);
    }
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(minutes: 1));
  });
}
