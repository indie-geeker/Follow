import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:follow/core/config/app_config.dart';
import 'package:follow/core/l10n/l10n.dart';
import 'package:follow/core/theme/theme_provider.dart';
import 'package:follow/data/models/user.dart';
import 'package:follow/data/providers/api_provider.dart';
import 'package:follow/data/providers/audio_provider.dart';
import 'package:follow/data/providers/auth_provider.dart';
import 'package:follow/data/providers/download_provider.dart';
import 'package:follow/data/providers/lyrics_provider.dart';
import 'package:follow/data/services/api/api_service.dart';
import 'package:follow/data/services/auth/secure_token_store.dart';
import 'package:follow/data/services/lyrics_service.dart';
import 'package:follow/features/search/providers/search_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _InMemoryTokenStore implements TokenStore {
  AuthTokenPair? _tokens;

  _InMemoryTokenStore([this._tokens]);

  @override
  Future<AuthTokenPair?> readTokens() async => _tokens;

  @override
  Future<void> writeTokens(AuthTokenPair tokens) async {
    _tokens = tokens;
  }

  @override
  Future<void> clearTokens() async {
    _tokens = null;
  }

  @override
  Future<String> getOrCreateDeviceId() async => 'test-device-id';
}

class _FakeAuthApiService extends ApiService {
  _FakeAuthApiService() : super(dio: Dio());

  User? currentUserResponse;
  Object? currentUserError;
  AuthResponse? loginResponse;
  Object? loginError;
  bool logoutShouldFail = false;
  int logoutCalls = 0;

  @override
  Future<User> getCurrentUser() async {
    if (currentUserError != null) throw currentUserError!;
    return currentUserResponse!;
  }

  @override
  Future<AuthResponse> login(LoginRequest request) async {
    if (loginError != null) throw loginError!;
    return loginResponse!;
  }

  @override
  Future<void> logout() async {
    logoutCalls++;
    if (logoutShouldFail) {
      throw DioException(
        requestOptions: RequestOptions(path: '/api/auth/logout'),
      );
    }
  }
}

class _NoopDownloadManager extends DownloadManager {
  @override
  Map<String, DownloadTaskInfo> build() => {};

  @override
  Future<void> clearForLogout() async {
    state = {};
  }
}

final _sampleUser = const User(
  id: 'user-1',
  username: 'alice',
  email: 'alice@example.com',
  role: 'user',
);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  Future<ProviderContainer> createContainer({
    required _FakeAuthApiService api,
    required _InMemoryTokenStore tokenStore,
    String locale = 'zh',
  }) async {
    SharedPreferences.setMockInitialValues({'locale': locale});
    final prefs = await SharedPreferences.getInstance();
    final container = ProviderContainer(
      overrides: [
        sharedPreferencesProvider.overrideWithValue(prefs),
        apiServiceProvider.overrideWithValue(api),
        tokenStoreProvider.overrideWithValue(tokenStore),
        downloadManagerProvider.overrideWith(_NoopDownloadManager.new),
        audioPlayerServiceProvider.overrideWith((ref) {
          final service = AudioPlayerService(
            ref,
            sourceLoader: (_, _) async {},
            playbackStarter: () async {},
            seeker: (_) async {},
            stopper: () async {},
            playerDisposer: () async {},
            historyWriter: (_) async {},
          );
          ref.onDispose(service.dispose);
          return service;
        }),
      ],
    );
    addTearDown(container.dispose);
    return container;
  }

  Future<void> flushMicrotasks() async {
    await Future<void>.delayed(Duration.zero);
    await Future<void>.delayed(Duration.zero);
  }

  group('Auth provider', () {
    test('changeServer ends a signed-in session only when asked to', () async {
      const origin = 'https://next.example.test';
      addTearDown(() => AppConfig.restoreServerOrigin(null));
      final api = _FakeAuthApiService()
        ..currentUserResponse = _sampleUser
        ..logoutShouldFail = true;
      final tokenStore = _InMemoryTokenStore(
        const AuthTokenPair(
          accessToken: 'a',
          refreshToken: 'r',
          sessionId: 's',
        ),
      );
      final container = await createContainer(api: api, tokenStore: tokenStore);
      container.read(authProvider);
      await flushMicrotasks();
      expect(container.read(authProvider), isA<AuthStateAuthenticated>());
      final auth = container.read(authProvider.notifier);

      await expectLater(auth.changeServer(origin), throwsStateError);
      expect(await tokenStore.readTokens(), isNotNull);

      // An unreachable old server must not trap the user on it.
      expect(await auth.changeServer(origin, signOut: true), isTrue);
      expect(api.logoutCalls, 1);
      expect(await tokenStore.readTokens(), isNull);
      expect(AppConfig.apiBaseUrl, origin);
      expect(container.read(authProvider), isA<AuthStateUnauthenticated>());
    });

    test(
      'starts in AuthStateLoading and transitions to AuthStateUnauthenticated when no tokens exist',
      () async {
        final api = _FakeAuthApiService();
        final tokenStore = _InMemoryTokenStore();
        final container = await createContainer(
          api: api,
          tokenStore: tokenStore,
        );

        expect(container.read(authProvider), isA<AuthStateLoading>());
        await flushMicrotasks();
        expect(container.read(authProvider), isA<AuthStateUnauthenticated>());
        expect(container.read(isAuthenticatedProvider), isFalse);
        expect(container.read(currentUserProvider), isNull);
      },
    );

    test(
      'starts in AuthStateLoading and transitions to AuthStateAuthenticated when tokens restore user',
      () async {
        final api = _FakeAuthApiService()..currentUserResponse = _sampleUser;
        final tokenStore = _InMemoryTokenStore(
          const AuthTokenPair(
            accessToken: 'access-1',
            refreshToken: 'refresh-1',
            sessionId: 'sess-1',
          ),
        );
        final container = await createContainer(
          api: api,
          tokenStore: tokenStore,
        );

        expect(container.read(authProvider), isA<AuthStateLoading>());
        await flushMicrotasks();

        final state = container.read(authProvider);
        expect(state, isA<AuthStateAuthenticated>());
        expect((state as AuthStateAuthenticated).user.username, 'alice');
        expect(container.read(isAuthenticatedProvider), isTrue);
        expect(container.read(currentUserProvider)?.id, 'user-1');
      },
    );

    test('login transitions to authenticated and stores tokens', () async {
      final api = _FakeAuthApiService()
        ..loginResponse = AuthResponse(
          accessToken: 'new-access',
          refreshToken: 'new-refresh',
          sessionId: 'sess-2',
          expiresAt: DateTime(2027, 1, 1),
          user: _sampleUser,
        );
      final tokenStore = _InMemoryTokenStore();
      final container = await createContainer(
        api: api,
        tokenStore: tokenStore,
      );
      await flushMicrotasks();

      await container
          .read(authProvider.notifier)
          .login('alice', 'secret123');

      final state = container.read(authProvider);
      expect(state, isA<AuthStateAuthenticated>());
      expect((state as AuthStateAuthenticated).user.email, 'alice@example.com');
      final stored = await tokenStore.readTokens();
      expect(stored?.accessToken, 'new-access');
    });

    test(
      'login parses DioException statusCode and API message with active locale',
      () async {
        final api = _FakeAuthApiService();
        final tokenStore = _InMemoryTokenStore();
        final container = await createContainer(
          api: api,
          tokenStore: tokenStore,
          locale: 'en',
        );
        await flushMicrotasks();

        api.loginError = DioException(
          requestOptions: RequestOptions(path: '/api/auth/login'),
          response: Response(
            requestOptions: RequestOptions(path: '/api/auth/login'),
            statusCode: 401,
          ),
        );
        await container.read(authProvider.notifier).login('alice', 'wrong');
        final state401 = container.read(authProvider);
        expect(state401, isA<AuthStateError>());
        expect(
          (state401 as AuthStateError).message,
          AppLocalizations(const Locale('en', 'US'))
              .get('invalidCredentialsError'),
        );

        api.loginError = DioException(
          requestOptions: RequestOptions(path: '/api/auth/login'),
          response: Response(
            requestOptions: RequestOptions(path: '/api/auth/login'),
            statusCode: 429,
            data: {'message': 'Too many login attempts'},
          ),
        );
        await container.read(authProvider.notifier).login('alice', 'wrong');
        final state429 = container.read(authProvider);
        expect(state429, isA<AuthStateError>());
        expect((state429 as AuthStateError).message, 'Too many login attempts');

        // 429 without server message uses friendly localized fallback.
        api.loginError = DioException(
          requestOptions: RequestOptions(path: '/api/auth/login'),
          response: Response(
            requestOptions: RequestOptions(path: '/api/auth/login'),
            statusCode: 429,
          ),
        );
        await container.read(authProvider.notifier).login('alice', 'wrong');
        final state429Fallback = container.read(authProvider);
        expect(state429Fallback, isA<AuthStateError>());
        expect(
          (state429Fallback as AuthStateError).message,
          AppLocalizations(const Locale('en', 'US'))
              .get('tooManyRequestsError'),
        );

        // 409 prefers server message instead of unconditionally claiming email exists.
        api.loginError = DioException(
          requestOptions: RequestOptions(path: '/api/auth/register'),
          response: Response(
            requestOptions: RequestOptions(path: '/api/auth/register'),
            statusCode: 409,
            data: {'message': 'Username already taken'},
          ),
        );
        await container.read(authProvider.notifier).login('alice', 'wrong');
        final state409 = container.read(authProvider);
        expect(state409, isA<AuthStateError>());
        expect((state409 as AuthStateError).message, 'Username already taken');
      },
    );

    test(
      'logout revokes session, clears tokens, lyrics cache, persisted queue, and invalidates user state',
      () async {
        final api = _FakeAuthApiService()..currentUserResponse = _sampleUser;
        final tokenStore = _InMemoryTokenStore(
          const AuthTokenPair(
            accessToken: 'access-1',
            refreshToken: 'refresh-1',
            sessionId: 'sess-1',
          ),
        );
        final lyricsCacheCleared = <bool>[];
        final fakeLyricsService = _TrackingLyricsService(
          onClear: () => lyricsCacheCleared.add(true),
        );
        SharedPreferences.setMockInitialValues({
          'locale': 'zh',
          'follow.playback.queue.v1': '[{"id":"t1","title":"Song"}]',
          'follow.playback.current_index.v1': 0,
        });
        final prefs = await SharedPreferences.getInstance();
        final container = ProviderContainer(
          overrides: [
            sharedPreferencesProvider.overrideWithValue(prefs),
            apiServiceProvider.overrideWithValue(api),
            tokenStoreProvider.overrideWithValue(tokenStore),
            downloadManagerProvider.overrideWith(_NoopDownloadManager.new),
            lyricsServiceProvider.overrideWithValue(fakeLyricsService),
            audioPlayerServiceProvider.overrideWith((ref) {
              final service = AudioPlayerService(
                ref,
                sourceLoader: (_, _) async {},
                playbackStarter: () async {},
                seeker: (_) async {},
                stopper: () async {},
                playerDisposer: () async {},
                historyWriter: (_) async {},
              );
              ref.onDispose(service.dispose);
              return service;
            }),
          ],
        );
        addTearDown(container.dispose);

        expect(container.read(authProvider), isA<AuthStateLoading>());
        await flushMicrotasks();
        expect(container.read(authProvider), isA<AuthStateAuthenticated>());

        container.read(searchQueryProvider.notifier).setQuery('night drive');
        expect(container.read(searchQueryProvider), 'night drive');

        final revoked = await container.read(authProvider.notifier).logout();

        expect(revoked, isTrue);
        expect(api.logoutCalls, 1);
        expect(await tokenStore.readTokens(), isNull);
        expect(container.read(authProvider), isA<AuthStateUnauthenticated>());
        expect(container.read(searchQueryProvider), isEmpty);
        expect(lyricsCacheCleared, [true]);
        expect(prefs.getString('follow.playback.queue.v1'), isNull);
        expect(prefs.getInt('follow.playback.current_index.v1'), isNull);
      },
    );
  });
}

class _TrackingLyricsService extends LyricsService {
  _TrackingLyricsService({required this.onClear});

  final void Function() onClear;

  @override
  void clearCache() {
    onClear();
    super.clearCache();
  }
}
