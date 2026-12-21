import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:follow/data/services/auth/secure_token_store.dart';

class _CountingSecureStorage extends Fake implements FlutterSecureStorage {
  final Map<String, String> values = {};
  int readCount = 0;

  @override
  Future<String?> read({
    required String key,
    AppleOptions? iOptions,
    AndroidOptions? aOptions,
    LinuxOptions? lOptions,
    WebOptions? webOptions,
    AppleOptions? mOptions,
    WindowsOptions? wOptions,
  }) async {
    readCount++;
    return values[key];
  }

  @override
  Future<void> write({
    required String key,
    required String? value,
    AppleOptions? iOptions,
    AndroidOptions? aOptions,
    LinuxOptions? lOptions,
    WebOptions? webOptions,
    AppleOptions? mOptions,
    WindowsOptions? wOptions,
  }) async {
    if (value == null) {
      values.remove(key);
    } else {
      values[key] = value;
    }
  }

  @override
  Future<void> delete({
    required String key,
    AppleOptions? iOptions,
    AndroidOptions? aOptions,
    LinuxOptions? lOptions,
    WebOptions? webOptions,
    AppleOptions? mOptions,
    WindowsOptions? wOptions,
  }) async {
    values.remove(key);
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    FlutterSecureStorage.setMockInitialValues({});
  });

  test('writes and reads an auth token pair as one secure value', () async {
    final store = SecureTokenStore();
    const tokens = AuthTokenPair(
      accessToken: 'access-token',
      refreshToken: 'refresh-token',
      sessionId: 'session-id',
    );

    await store.writeTokens(tokens);

    expect(await store.readTokens(), tokens);
  });

  test('clears tokens without deleting the installation device id', () async {
    final store = SecureTokenStore();
    const tokens = AuthTokenPair(
      accessToken: 'access-token',
      refreshToken: 'refresh-token',
    );
    await store.writeTokens(tokens);
    final deviceId = await store.getOrCreateDeviceId();

    await store.clearTokens();

    expect(await store.readTokens(), isNull);
    expect(await store.getOrCreateDeviceId(), deviceId);
  });

  test('fails closed and removes a malformed secure token value', () async {
    FlutterSecureStorage.setMockInitialValues({
      'follow.auth.tokens.v1': '{not-json',
    });
    final store = SecureTokenStore();

    expect(await store.readTokens(), isNull);
    expect(await store.readTokens(), isNull);
  });

  test('rejects empty credentials inside an otherwise valid value', () async {
    FlutterSecureStorage.setMockInitialValues({
      'follow.auth.tokens.v1':
          '{"accessToken":"","refreshToken":"refresh-token"}',
    });
    final store = SecureTokenStore();

    expect(await store.readTokens(), isNull);
  });

  test('caches tokens and device id in memory across reads', () async {
    final storage = _CountingSecureStorage();
    final store = SecureTokenStore(storage: storage);
    const first = AuthTokenPair(
      accessToken: 'access-1',
      refreshToken: 'refresh-1',
    );
    const second = AuthTokenPair(
      accessToken: 'access-2',
      refreshToken: 'refresh-2',
    );

    expect(await store.readTokens(), isNull);
    expect(storage.readCount, 1);

    // Cached null avoids hitting storage again.
    expect(await store.readTokens(), isNull);
    expect(storage.readCount, 1);

    await store.writeTokens(first);
    expect(await store.readTokens(), first);
    expect(storage.readCount, 1);

    await store.writeTokens(second);
    expect(await store.readTokens(), second);
    expect(storage.readCount, 1);

    await store.clearTokens();
    expect(await store.readTokens(), isNull);
    expect(storage.readCount, 2);

    final deviceId = await store.getOrCreateDeviceId();
    final readsAfterDeviceId = storage.readCount;
    expect(await store.getOrCreateDeviceId(), deviceId);
    expect(storage.readCount, readsAfterDeviceId);
  });
}
