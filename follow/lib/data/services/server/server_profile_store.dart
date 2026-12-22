// ignore_for_file: prefer_initializing_formals

import 'dart:convert';

import 'package:follow/data/models/server_instance.dart';
import 'package:follow/data/services/server/server_origin_policy.dart';
import 'package:shared_preferences/shared_preferences.dart';

class ServerProfileStore {
  ServerProfileStore(
    SharedPreferences preferences, {
    ServerOriginPolicy originPolicy = const ServerOriginPolicy(isDebug: false),
  }) : _preferences = preferences,
       _originPolicy = originPolicy;

  static const profileKey = 'follow.server.selected.v1';
  final SharedPreferences _preferences;
  final ServerOriginPolicy _originPolicy;

  Future<ServerInstance?> load() async {
    final encoded = _preferences.getString(profileKey);
    if (encoded == null) return null;
    try {
      final value = jsonDecode(encoded);
      if (value is! Map<String, dynamic>) {
        throw const FormatException('Stored server profile is not an object.');
      }
      final server = ServerInstance.fromJson(value);
      if (_originPolicy.normalize(server.origin.toString()) != server.origin ||
          _originPolicy.normalizePublicUrl(
                server.privacyPolicyUrl.toString(),
              ) !=
              server.privacyPolicyUrl ||
          _originPolicy.normalizePublicUrl(server.termsUrl.toString()) !=
              server.termsUrl ||
          _originPolicy.normalizePublicUrl(server.supportUrl.toString()) !=
              server.supportUrl) {
        throw const FormatException('Stored server URLs are invalid.');
      }
      return server;
    } on Object {
      await _preferences.remove(profileKey);
      return null;
    }
  }

  Future<void> save(ServerInstance server) {
    return _preferences.setString(profileKey, jsonEncode(server.toJson()));
  }

  Future<void> clear() => _preferences.remove(profileKey);
}
