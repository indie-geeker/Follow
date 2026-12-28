import 'dart:async';

import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';
import 'package:follow/core/cache/disk_cache.dart';
import 'package:follow/core/config/app_config.dart';
import 'package:follow/data/services/api/offline_response_cache.dart';
import 'package:follow/data/services/api/server_reachability.dart';
import 'package:follow/data/services/auth/secure_token_store.dart';

AuthTokenPair parseAuthTokenPair(Object? responseData) {
  if (responseData is! Map<String, dynamic>) {
    throw const FormatException('Auth response must be a JSON object.');
  }
  final data = responseData['data'];
  if (data is! Map<String, dynamic>) {
    throw const FormatException('Auth response is missing the data envelope.');
  }
  final accessToken = data['accessToken'];
  final refreshToken = data['refreshToken'];
  if (accessToken is! String ||
      accessToken.isEmpty ||
      refreshToken is! String ||
      refreshToken.isEmpty) {
    throw const FormatException('Auth response is missing body tokens.');
  }
  return AuthTokenPair(
    accessToken: accessToken,
    refreshToken: refreshToken,
    sessionId: data['sessionId'] as String?,
  );
}

String safeApiRequestLogLine(RequestOptions options) {
  return '--> ${options.method} ${Uri.parse(options.path).path}';
}

class SafeApiLogInterceptor extends Interceptor {
  SafeApiLogInterceptor({void Function(String)? logPrint})
    : _logPrint = logPrint ?? debugPrint;

  final void Function(String) _logPrint;

  @override
  void onRequest(RequestOptions options, RequestInterceptorHandler handler) {
    _logPrint(safeApiRequestLogLine(options));
    handler.next(options);
  }

  @override
  void onResponse(Response response, ResponseInterceptorHandler handler) {
    final request = response.requestOptions;
    _logPrint(
      '<-- ${response.statusCode ?? '-'} ${request.method} '
      '${Uri.parse(request.path).path}',
    );
    handler.next(response);
  }

  @override
  void onError(DioException err, ErrorInterceptorHandler handler) {
    final request = err.requestOptions;
    final causeType = err.error?.runtimeType.toString() ?? 'none';
    _logPrint(
      '<-- ERROR ${err.response?.statusCode ?? '-'} ${request.method} '
      '${Uri.parse(request.path).path} [${err.type.name}/$causeType]',
    );
    handler.next(err);
  }
}

class ApiClient {
  static Dio? _instance;
  static AuthInterceptor? _authInterceptor;
  static bool _switchingServers = false;
  static int _sessionEpoch = 0;
  static final TokenStore _tokenStore = SecureTokenStore();
  static void Function()? onUnauthorized;

  static final OfflineResponseStore offlineResponses = OfflineResponseStore(
    DiskCache.instance,
  );
  static final ServerReachability reachability = ServerReachability(
    probe: _probeServer,
  );

  /// Any answer counts, except a proxy saying that the server is down.
  static Future<bool> _probeServer() async {
    final dio = Dio(
      BaseOptions(
        connectTimeout: const Duration(seconds: 5),
        receiveTimeout: const Duration(seconds: 5),
        followRedirects: false,
        validateStatus: (_) => true,
      ),
    );
    try {
      final response = await dio.getUri<Object?>(
        AppConfig.apiBaseUri.replace(path: '/.well-known/follow'),
      );
      return !const {502, 503, 504}.contains(response.statusCode);
    } finally {
      dio.close();
    }
  }

  static TokenStore get tokenStore => _tokenStore;
  static int get sessionEpoch => _sessionEpoch;

  static void invalidateSessionEpoch() {
    _sessionEpoch++;
  }

  static Dio get instance {
    if (_switchingServers) throw StateError('The server address is changing.');
    _instance ??= _createDio();
    return _instance!;
  }

  /// Refreshes the access token through the shared single-flight refresh flow.
  ///
  /// Returns the rotated [AuthTokenPair] on success, or `null` if refresh
  /// fails or no refresh token is available.
  static Future<AuthTokenPair?> refreshAccessToken() {
    if (_switchingServers) return Future.value(null);
    instance;
    return _authInterceptor!.refreshAccessToken();
  }

  static Dio _createDio() {
    final dio = Dio(
      BaseOptions(
        baseUrl: AppConfig.apiBaseUrl,
        connectTimeout: AppConfig.apiTimeout,
        receiveTimeout: AppConfig.apiTimeout,
        followRedirects: false,
        headers: {
          'Content-Type': 'application/json',
          'Accept': 'application/json',
        },
      ),
    );

    final refreshClient = Dio(
      BaseOptions(
        baseUrl: AppConfig.apiBaseUrl,
        connectTimeout: AppConfig.apiTimeout,
        receiveTimeout: AppConfig.apiTimeout,
        followRedirects: false,
        headers: const {
          'Content-Type': 'application/json',
          'Accept': 'application/json',
        },
      ),
    );
    final sameOriginGuard = SameOriginRequestInterceptor(AppConfig.apiBaseUri);
    dio.interceptors.add(sameOriginGuard);
    refreshClient.interceptors.add(sameOriginGuard);
    _authInterceptor = AuthInterceptor(
      tokenStore: _tokenStore,
      refreshClient: refreshClient,
      requestClient: dio,
      onUnauthorized: () => onUnauthorized?.call(),
      sessionEpoch: () => _sessionEpoch,
    );
    dio.interceptors.add(_authInterceptor!);
    dio.interceptors.add(
      OfflineResponseInterceptor(
        store: offlineResponses,
        reachability: reachability,
        sessionEpoch: () => _sessionEpoch,
      ),
    );
    if (kDebugMode) {
      dio.interceptors.add(SafeApiLogInterceptor());
    }

    return dio;
  }

  static Future<void> switchServer(Future<void> Function() updateOrigin) async {
    if (_switchingServers) {
      throw StateError('The server address is already changing.');
    }
    _switchingServers = true;
    try {
      await disconnect();
      await updateOrigin();
      reachability.markOnline();
    } finally {
      _switchingServers = false;
    }
  }

  static Future<void> disconnect() async {
    _sessionEpoch++;
    final interceptor = _authInterceptor;
    _instance?.close(force: true);
    await interceptor?.close();
    resetInstance();
  }

  static void resetInstance() {
    _instance = null;
    _authInterceptor = null;
  }
}

class AuthInterceptor extends Interceptor {
  AuthInterceptor({
    required TokenStore tokenStore,
    required Dio refreshClient,
    required Dio requestClient,
    void Function()? onUnauthorized,
    int Function()? sessionEpoch,
  }) : _tokenStore = tokenStore,
       _refreshClient = refreshClient,
       _requestClient = requestClient,
       _onUnauthorized = onUnauthorized,
       _sessionEpoch = sessionEpoch;

  final TokenStore _tokenStore;
  final Dio _refreshClient;
  final Dio _requestClient;
  final void Function()? _onUnauthorized;
  final int Function()? _sessionEpoch;

  /// In-flight refresh future — prevents concurrent refresh calls.
  Completer<bool>? _refreshCompleter;
  int _localSessionEpoch = 0;
  bool _closed = false;

  int _currentEpoch() => _localSessionEpoch + (_sessionEpoch?.call() ?? 0);

  void invalidateSession() {
    _localSessionEpoch++;
  }

  Future<void> close() async {
    _closed = true;
    _localSessionEpoch++;
    _refreshClient.close(force: true);
    await _refreshCompleter?.future;
  }

  @override
  void onRequest(
    RequestOptions options,
    RequestInterceptorHandler handler,
  ) async {
    if (_isCredentialEndpoint(options)) {
      handler.next(options);
      return;
    }

    final tokens = await _tokenStore.readTokens();

    if (tokens != null) {
      options.headers['Authorization'] = 'Bearer ${tokens.accessToken}';
    }

    handler.next(options);
  }

  @override
  void onError(DioException err, ErrorInterceptorHandler handler) async {
    if (!_closed &&
        err.response?.statusCode == 401 &&
        !_isCredentialEndpoint(err.requestOptions) &&
        !_isCurrentPasswordInvalidError(err) &&
        err.requestOptions.extra['_refreshedRetried'] != true) {
      final startEpoch = _currentEpoch();
      final currentTokens = await _tokenStore.readTokens();
      if (_closed || _currentEpoch() != startEpoch) {
        handler.next(err);
        return;
      }
      final failedAuthorization =
          err.requestOptions.headers['Authorization'] as String?;

      // Another request may already have rotated the token while this stale
      // response was in flight. Replay with the current token once before
      // issuing another refresh request. If the replay still gets 401, do NOT
      // clear tokens — fall through to _deduplicatedRefresh() once.
      if (err.requestOptions.extra['_staleReplayed'] != true &&
          currentTokens != null &&
          failedAuthorization != 'Bearer ${currentTokens.accessToken}') {
        final opts = err.requestOptions;
        opts.extra['_staleReplayed'] = true;
        opts.headers['Authorization'] = 'Bearer ${currentTokens.accessToken}';
        try {
          final response = await _requestClient.fetch(opts);
          handler.resolve(response);
          return;
        } on DioException catch (replayError) {
          if (_closed ||
              _currentEpoch() != startEpoch ||
              replayError.response?.statusCode != 401 ||
              replayError.requestOptions.extra['_refreshAttempted'] == true) {
            handler.reject(replayError);
            return;
          }
          // Fallback when requestClient does not have this interceptor attached.
          err = replayError;
        }
      }

      if (err.requestOptions.extra['_refreshAttempted'] == true) {
        handler.next(err);
        return;
      }
      err.requestOptions.extra['_refreshAttempted'] = true;

      final refreshed = await _deduplicatedRefresh();
      if (refreshed && !_closed && _currentEpoch() == startEpoch) {
        final opts = err.requestOptions;
        final tokens = await _tokenStore.readTokens();
        if (tokens == null || _closed || _currentEpoch() != startEpoch) {
          handler.next(err);
          return;
        }
        await _retryAfterRefresh(opts, tokens, startEpoch, handler);
        return;
      }
    }
    handler.next(err);
  }

  bool _isCredentialEndpoint(RequestOptions options) {
    final parsedPath = Uri.tryParse(options.path)?.path ?? options.path;
    final path = parsedPath.length > 1 && parsedPath.endsWith('/')
        ? parsedPath.substring(0, parsedPath.length - 1)
        : parsedPath;
    return path == '/api/auth/config' ||
        path == '/api/auth/login' ||
        path == '/api/auth/invitations/inspect' ||
        path == '/api/auth/invitations/accept' ||
        path == '/api/auth/refresh';
  }

  bool _isCurrentPasswordInvalidError(DioException err) {
    final data = err.response?.data;
    return data is Map && data['errorCode'] == 'current_password_invalid';
  }

  Future<void> _retryAfterRefresh(
    RequestOptions options,
    AuthTokenPair tokens,
    int startEpoch,
    ErrorInterceptorHandler handler,
  ) async {
    options.extra['_refreshedRetried'] = true;
    options.headers['Authorization'] = 'Bearer ${tokens.accessToken}';
    try {
      final response = await _requestClient.fetch(options);
      handler.resolve(response);
    } on DioException catch (retryError) {
      if (!_closed &&
          _currentEpoch() == startEpoch &&
          retryError.response?.statusCode == 401) {
        await _tokenStore.clearTokens();
        _onUnauthorized?.call();
      }
      handler.reject(retryError);
    }
  }

  /// Deduplicated single-flight refresh helper for out-of-band callers
  /// (such as audio streaming and background downloads).
  Future<AuthTokenPair?> refreshAccessToken() async {
    final startEpoch = _currentEpoch();
    final refreshed = await _deduplicatedRefresh();
    if (!refreshed || _closed || _currentEpoch() != startEpoch) return null;
    return _tokenStore.readTokens();
  }

  /// Ensures only one refresh runs at a time.
  /// Concurrent callers await the same Completer.
  Future<bool> _deduplicatedRefresh() async {
    if (_closed) return false;
    if (_refreshCompleter != null) {
      return _refreshCompleter!.future;
    }

    final completer = Completer<bool>();
    _refreshCompleter = completer;
    var notifyUnauthorized = false;
    try {
      final outcome = await _refreshToken();
      notifyUnauthorized = outcome.notifyUnauthorized;
      if (!completer.isCompleted) {
        completer.complete(outcome.refreshed);
      }
      return outcome.refreshed;
    } catch (e) {
      if (!completer.isCompleted) {
        completer.complete(false);
      }
      return false;
    } finally {
      if (identical(_refreshCompleter, completer)) {
        _refreshCompleter = null;
      }
      if (notifyUnauthorized && !_closed) {
        _onUnauthorized?.call();
      }
    }
  }

  Future<({bool refreshed, bool notifyUnauthorized})> _refreshToken() async {
    final startEpoch = _currentEpoch();
    final currentTokens = await _tokenStore.readTokens();

    if (_closed || _currentEpoch() != startEpoch) {
      return (refreshed: false, notifyUnauthorized: false);
    }
    if (currentTokens == null) {
      return (refreshed: false, notifyUnauthorized: true);
    }

    try {
      final response = await _refreshClient.post(
        '/api/auth/refresh',
        data: {
          'refreshToken': currentTokens.refreshToken,
          'tokenTransport': 'body',
        },
      );

      if (_closed || _currentEpoch() != startEpoch) {
        return (refreshed: false, notifyUnauthorized: false);
      }
      if (response.statusCode == 200) {
        final rotatedTokens = parseAuthTokenPair(response.data);
        final storedNow = await _tokenStore.readTokens();
        if (_closed ||
            _currentEpoch() != startEpoch ||
            storedNow == null ||
            storedNow.refreshToken != currentTokens.refreshToken) {
          return (refreshed: false, notifyUnauthorized: false);
        }
        await _tokenStore.writeTokens(rotatedTokens);
        return (refreshed: true, notifyUnauthorized: false);
      }
    } on DioException catch (error) {
      if (!_closed &&
          _currentEpoch() == startEpoch &&
          _isAuthenticationRejection(error.response?.statusCode)) {
        final storedNow = await _tokenStore.readTokens();
        if (!_closed &&
            _currentEpoch() == startEpoch &&
            (storedNow == null ||
                storedNow.refreshToken == currentTokens.refreshToken)) {
          await _tokenStore.clearTokens();
          return (refreshed: false, notifyUnauthorized: true);
        }
      }
    } on FormatException {
      // A malformed or transient server response must not destroy a valid
      // refresh credential. The original request remains failed and can be
      // retried after the server recovers.
    }
    return (refreshed: false, notifyUnauthorized: false);
  }
}

/// Only 401 says that the session is over. A 409 means that another request
/// refreshed it at the same moment, and a 400 can come from a proxy.
bool _isAuthenticationRejection(int? statusCode) => statusCode == 401;

class SameOriginRequestInterceptor extends Interceptor {
  SameOriginRequestInterceptor(this.allowedOrigin);

  final Uri allowedOrigin;

  @override
  void onRequest(RequestOptions options, RequestInterceptorHandler handler) {
    options.followRedirects = false;
    options.validateStatus = (status) =>
        status != null && status >= 200 && status < 300;
    if (!_hasSameOrigin(options.uri, allowedOrigin)) {
      handler.reject(
        DioException(
          requestOptions: options,
          type: DioExceptionType.cancel,
          error: const FormatException('Cross-origin API request rejected.'),
        ),
      );
      return;
    }
    handler.next(options);
  }
}

bool _hasSameOrigin(Uri left, Uri right) {
  int effectivePort(Uri uri) => uri.hasPort
      ? uri.port
      : uri.scheme.toLowerCase() == 'https'
      ? 443
      : 80;
  return left.scheme.toLowerCase() == right.scheme.toLowerCase() &&
      left.host.toLowerCase() == right.host.toLowerCase() &&
      effectivePort(left) == effectivePort(right);
}
