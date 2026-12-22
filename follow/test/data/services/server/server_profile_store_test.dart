import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:follow/data/models/server_instance.dart';
import 'package:follow/data/services/server/server_profile_store.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('round-trips only the non-secret verified server profile', () async {
    SharedPreferences.setMockInitialValues({});
    final preferences = await SharedPreferences.getInstance();
    final store = ServerProfileStore(preferences);
    final server = _server();

    await store.save(server);
    final restored = await store.load();

    expect(restored?.toJson(), server.toJson());
    final persisted = preferences.getString(ServerProfileStore.profileKey)!;
    expect(persisted, isNot(contains('password')));
    expect(persisted, isNot(contains('accessToken')));
    expect(persisted, isNot(contains('refreshToken')));
  });

  test('clears an invalid stored profile instead of trusting it', () async {
    SharedPreferences.setMockInitialValues({
      ServerProfileStore.profileKey: '{not-json',
    });
    final preferences = await SharedPreferences.getInstance();
    final store = ServerProfileStore(preferences);

    expect(await store.load(), isNull);
    expect(preferences.containsKey(ServerProfileStore.profileKey), isFalse);
  });

  test('does not restore a tampered insecure origin', () async {
    final json = _server().toJson()..['origin'] = 'http://music.example.com';
    SharedPreferences.setMockInitialValues({
      ServerProfileStore.profileKey: jsonEncode(json),
    });
    final preferences = await SharedPreferences.getInstance();
    final store = ServerProfileStore(preferences);

    expect(await store.load(), isNull);
    expect(preferences.containsKey(ServerProfileStore.profileKey), isFalse);
  });

  test(
    'can remove the selected profile without touching unrelated settings',
    () async {
      SharedPreferences.setMockInitialValues({'theme': 'dark'});
      final preferences = await SharedPreferences.getInstance();
      final store = ServerProfileStore(preferences);
      await store.save(_server());

      await store.clear();

      expect(await store.load(), isNull);
      expect(preferences.getString('theme'), 'dark');
    },
  );
}

ServerInstance _server() => ServerInstance(
  origin: Uri.parse('https://music.example.com'),
  instanceId: '0d42c6af-0e45-4cd4-aef8-7ed602f191aa',
  name: 'Family Music',
  protocolVersion: 1,
  minimumClientVersion: '0.1.0',
  apiBasePath: '/api',
  capabilities: const {
    'invitations': true,
    'accountDeletion': true,
    'rangeStreaming': true,
    'lyrics': true,
    'offlineDownloads': true,
  },
  privacyPolicyUrl: Uri.parse('https://music.example.com/privacy'),
  termsUrl: Uri.parse('https://music.example.com/terms'),
  supportUrl: Uri.parse('https://music.example.com/support'),
  verifiedAt: DateTime.utc(2026, 9, 4, 12),
);
