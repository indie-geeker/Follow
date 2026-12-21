import 'dart:convert';
import 'dart:math';

import 'package:flutter_secure_storage/flutter_secure_storage.dart';

class AuthTokenPair {
  const AuthTokenPair({
    required this.accessToken,
    required this.refreshToken,
    this.sessionId,
  });

  final String accessToken;
  final String refreshToken;
  final String? sessionId;

  @override
  bool operator ==(Object other) =>
      other is AuthTokenPair &&
      other.accessToken == accessToken &&
      other.refreshToken == refreshToken &&
      other.sessionId == sessionId;

  @override
  int get hashCode => Object.hash(accessToken, refreshToken, sessionId);
}

abstract interface class TokenStore {
  Future<AuthTokenPair?> readTokens();

  Future<void> writeTokens(AuthTokenPair tokens);

  Future<void> clearTokens();

  Future<String> getOrCreateDeviceId();
}

class SecureTokenStore implements TokenStore {
  SecureTokenStore({FlutterSecureStorage? storage})
    : _storage = storage ?? const FlutterSecureStorage();

  final FlutterSecureStorage _storage;
  static const _tokensKey = 'follow.auth.tokens.v1';
  static const _deviceIdKey = 'follow.auth.device-id.v1';

  bool _hasCachedTokens = false;
  AuthTokenPair? _cachedTokens;
  String? _cachedDeviceId;
  int _revision = 0;

  @override
  Future<AuthTokenPair?> readTokens() async {
    if (_hasCachedTokens) return _cachedTokens;

    final readRevision = _revision;
    final encoded = await _storage.read(key: _tokensKey);
    if (readRevision != _revision) {
      return _hasCachedTokens ? _cachedTokens : readTokens();
    }
    if (encoded == null) {
      _cachedTokens = null;
      _hasCachedTokens = true;
      return null;
    }

    try {
      final json = jsonDecode(encoded) as Map<String, dynamic>;
      final accessToken = json['accessToken'];
      final refreshToken = json['refreshToken'];
      if (accessToken is! String ||
          accessToken.isEmpty ||
          refreshToken is! String ||
          refreshToken.isEmpty) {
        throw const FormatException('Secure auth tokens are incomplete.');
      }
      final tokens = AuthTokenPair(
        accessToken: accessToken,
        refreshToken: refreshToken,
        sessionId: json['sessionId'] as String?,
      );
      if (readRevision == _revision) {
        _cachedTokens = tokens;
        _hasCachedTokens = true;
      }
      return readRevision == _revision
          ? tokens
          : (_hasCachedTokens ? _cachedTokens : await readTokens());
    } on Object {
      if (readRevision == _revision) {
        await _storage.delete(key: _tokensKey);
        if (readRevision == _revision) {
          _cachedTokens = null;
          _hasCachedTokens = true;
        }
      }
      return null;
    }
  }

  @override
  Future<void> writeTokens(AuthTokenPair tokens) async {
    final writeRevision = ++_revision;
    _hasCachedTokens = false;
    _cachedTokens = null;
    await _storage.write(
      key: _tokensKey,
      value: jsonEncode({
        'accessToken': tokens.accessToken,
        'refreshToken': tokens.refreshToken,
        if (tokens.sessionId != null) 'sessionId': tokens.sessionId,
      }),
    );
    if (writeRevision == _revision) {
      _cachedTokens = tokens;
      _hasCachedTokens = true;
    }
  }

  @override
  Future<void> clearTokens() async {
    ++_revision;
    _hasCachedTokens = false;
    _cachedTokens = null;
    await _storage.delete(key: _tokensKey);
  }

  @override
  Future<String> getOrCreateDeviceId() async {
    if (_cachedDeviceId != null) return _cachedDeviceId!;

    final existing = await _storage.read(key: _deviceIdKey);
    if (existing != null && existing.isNotEmpty) {
      _cachedDeviceId = existing;
      return existing;
    }

    final random = Random.secure();
    final bytes = List<int>.generate(32, (_) => random.nextInt(256));
    final deviceId = base64UrlEncode(bytes).replaceAll('=', '');
    await _storage.write(key: _deviceIdKey, value: deviceId);
    _cachedDeviceId = deviceId;
    return deviceId;
  }
}
