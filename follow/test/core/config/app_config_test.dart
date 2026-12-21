import 'package:flutter_test/flutter_test.dart';
import 'package:flutter/foundation.dart';
import 'package:follow/core/config/app_config.dart';
import 'package:follow/core/network/media_url.dart';
import 'package:follow/data/services/api/api_client.dart';

void main() {
  tearDown(() {
    debugDefaultTargetPlatformOverride = null;
    AppConfig.restoreServerOrigin(null);
    ApiClient.resetInstance();
  });

  test('uses the local API when desktop debug has no dart define', () {
    debugDefaultTargetPlatformOverride = TargetPlatform.macOS;

    expect(AppConfig.apiBaseUrl, 'http://localhost:5050');
  });

  test('uses the host API directly by default on an Android emulator', () {
    debugDefaultTargetPlatformOverride = TargetPlatform.android;

    expect(AppConfig.apiBaseUrl, 'http://10.0.2.2:5050');
  });

  test('restores a validated origin for both API and media requests', () async {
    AppConfig.restoreServerOrigin('https://music.example.test:8443/');
    expect(
      ApiClient.instance.options.baseUrl,
      'https://music.example.test:8443',
    );
    expect(
      resolveTrackStreamUri('track').origin,
      'https://music.example.test:8443',
    );
    expect(
      resolveTrackLyricsUri('track').origin,
      'https://music.example.test:8443',
    );

    await ApiClient.switchServer(() async {
      expect(() => ApiClient.instance, throwsStateError);
      expect(await ApiClient.refreshAccessToken(), isNull);
      AppConfig.restoreServerOrigin('https://next.example.test');
    });
    expect(ApiClient.instance.options.baseUrl, 'https://next.example.test');
    expect(
      resolveTrackStreamUri(
        'track',
        expectedAudioVersion: 'v2',
      ).queryParameters,
      {'expectedAudioVersion': 'v2'},
    );
    expect(
      () => AppConfig.setServerOrigin('https://next.example.test/path'),
      throwsStateError,
    );
    expect(AppConfig.apiBaseUrl, 'https://next.example.test');
  });

  test('rejects an insecure gateway outside debug builds', () {
    expect(
      () => resolveApiBaseUri('http://music.home', isDebug: false),
      throwsA(isA<StateError>()),
    );
  });

  test('allows only the exact local cleartext origins in debug builds', () {
    expect(
      resolveApiBaseUri(
        'http://10.0.2.2:5050',
        isDebug: true,
        isAndroid: true,
      ).toString(),
      'http://10.0.2.2:5050',
    );
    expect(
      resolveApiBaseUri('http://localhost:5050', isDebug: true).toString(),
      'http://localhost:5050',
    );
  });

  test('rejects non-local or incorrectly scoped cleartext origins', () {
    expect(
      () => resolveApiBaseUri(
        'http://10.0.0.2:5050',
        isDebug: true,
        isAndroid: true,
      ),
      throwsA(isA<StateError>()),
    );
    expect(
      () => resolveApiBaseUri(
        'http://10.0.2.2:5000',
        isDebug: true,
        isAndroid: true,
      ),
      throwsA(isA<StateError>()),
    );
    expect(
      () => resolveApiBaseUri('http://10.0.2.2:5050', isDebug: true),
      throwsA(isA<StateError>()),
    );
    expect(
      () => resolveApiBaseUri('http://music.home', isDebug: true),
      throwsA(isA<StateError>()),
    );
  });

  test('normalizes a trailing slash before API paths are resolved', () {
    expect(
      resolveApiBaseUri('https://music.home/', isDebug: false).toString(),
      'https://music.home',
    );
  });

  test('requires an origin without credentials, path, query or fragment', () {
    for (final value in [
      'https://user:password@music.home',
      'https://@music.home',
      'https://music.home/./',
      'https://music.home/part/../',
      'https://music.home/base',
      'https://music.home?token=secret',
      'https://music.home#fragment',
    ]) {
      expect(
        () => resolveApiBaseUri(value, isDebug: false),
        throwsA(isA<StateError>()),
        reason: value,
      );
    }
  });
}
