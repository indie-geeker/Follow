import 'package:flutter/foundation.dart';

Uri resolveApiBaseUri(
  String configuredUrl, {
  required bool isDebug,
  bool isAndroid = false,
}) {
  final input = configuredUrl.trim();
  final uri = Uri.tryParse(input);
  if (uri == null || !uri.hasScheme || uri.host.isEmpty) {
    throw StateError('The Follow API gateway must be an absolute origin.');
  }

  final scheme = uri.scheme.toLowerCase();
  final isAllowedLocalDebugOrigin =
      isDebug &&
      scheme == 'http' &&
      uri.port == 5050 &&
      (isAndroid
          ? uri.host == '10.0.2.2'
          : uri.host == 'localhost' ||
                uri.host == '127.0.0.1' ||
                uri.host == '::1');
  if (scheme != 'https' && !isAllowedLocalDebugOrigin) {
    throw StateError(
      'The Follow API origin must use HTTPS outside approved local debug '
      'addresses.',
    );
  }

  final hasOnlyOriginPath = uri.path.isEmpty || uri.path == '/';
  final hasOnlyOriginSyntax = RegExp(
    r'^[a-zA-Z][a-zA-Z0-9+.-]*://[^/?#@\\\s]+/?$',
  ).hasMatch(input);
  if (!hasOnlyOriginSyntax ||
      uri.userInfo.isNotEmpty ||
      !hasOnlyOriginPath ||
      uri.hasQuery ||
      uri.hasFragment) {
    throw StateError(
      'The Follow API gateway must not contain credentials, a path, query, '
      'or fragment.',
    );
  }

  return uri.replace(path: '', query: null, fragment: null);
}

/// App configuration
class AppConfig {
  static const String appName = 'Follow Music';
  static const String appVersion = '0.1.0';

  static const serverOriginKey = 'follow.server.origin';
  static Uri? _serverOrigin;

  static Uri validateServerOrigin(String value) => resolveApiBaseUri(
    value,
    isDebug: kDebugMode,
    isAndroid: !kIsWeb && defaultTargetPlatform == TargetPlatform.android,
  );

  static void setServerOrigin(String value) {
    _serverOrigin = validateServerOrigin(value);
  }

  static void restoreServerOrigin(String? value) {
    if (value == null) {
      _serverOrigin = null;
      return;
    }
    try {
      setServerOrigin(value);
    } on StateError {
      _serverOrigin = null;
    }
  }

  static Uri get apiBaseUri => _serverOrigin ?? defaultApiBaseUri;

  static Uri get defaultApiBaseUri {
    const envUrl = String.fromEnvironment('API_URL');
    final isAndroid =
        !kIsWeb && defaultTargetPlatform == TargetPlatform.android;
    final configuredUrl = envUrl.isNotEmpty
        ? envUrl
        : kDebugMode
        ? isAndroid
              ? 'http://10.0.2.2:5050'
              : 'http://localhost:5050'
        : 'https://localhost';
    return resolveApiBaseUri(
      configuredUrl,
      isDebug: kDebugMode,
      isAndroid: isAndroid,
    );
  }

  static String get apiBaseUrl => apiBaseUri.toString();

  /// Default timeout for API requests
  static const Duration apiTimeout = Duration(seconds: 30);

  /// Supported locales
  static const List<String> supportedLocales = ['en', 'zh'];
  static const String defaultLocale = 'zh';
}
