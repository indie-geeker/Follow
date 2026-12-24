import 'package:dio/dio.dart';
import 'package:follow/data/models/user.dart';
import 'package:follow/data/services/api/api_client.dart';
import 'package:follow/data/services/api/api_service.dart';
import 'package:follow/data/services/auth/secure_token_store.dart';

enum AccountDeletionFailure {
  invalidPassword,
  lastAdministrator,
  sessionExpired,
  serverUnavailable,
  unknown,
}

enum AccountDeletionResult { complete, localCleanupPending }

class AccountDeletionException implements Exception {
  const AccountDeletionException(this.failure);

  final AccountDeletionFailure failure;
}

class AuthRepository {
  AuthRepository({
    required AuthApi api,
    required TokenStore tokenStore,
    required String deviceName,
    Future<void> Function()? clearAccountState,
    Future<bool> Function()? purgeAccountOfflineData,
    Future<void> Function()? disconnectClient,
  }) : _api = api,
       _tokenStore = tokenStore,
       _deviceName = deviceName,
       _clearAccountState = clearAccountState ?? _noAccountStateCleanup,
       _purgeAccountOfflineData = purgeAccountOfflineData,
       _disconnectClient = disconnectClient ?? ApiClient.disconnect;

  final AuthApi _api;
  final TokenStore _tokenStore;
  final String _deviceName;
  final Future<void> Function() _clearAccountState;
  final Future<bool> Function()? _purgeAccountOfflineData;
  final Future<void> Function() _disconnectClient;

  Future<User> login(String identifier, String password) async {
    final response = await _api.login(
      LoginRequest(
        identifier: identifier,
        password: password,
        tokenTransport: 'body',
        deviceName: _deviceName,
      ),
    );
    return storeAuthResponse(response);
  }

  Future<AccountDeletionResult> deleteAccount(String password) async {
    try {
      await _api.deleteAccount(password);
    } on DioException catch (error) {
      final failure = _mapAccountDeletionFailure(error);
      if (failure == AccountDeletionFailure.sessionExpired) {
        await clearLocalSession();
      }
      throw AccountDeletionException(failure);
    } on Object {
      throw const AccountDeletionException(AccountDeletionFailure.unknown);
    }
    var cleanupComplete = true;
    try {
      await clearLocalSession();
    } on Object {
      cleanupComplete = false;
    }
    if (_purgeAccountOfflineData != null) {
      try {
        final purged = await _purgeAccountOfflineData();
        if (!purged) cleanupComplete = false;
      } on Object {
        cleanupComplete = false;
      }
    }
    return cleanupComplete
        ? AccountDeletionResult.complete
        : AccountDeletionResult.localCleanupPending;
  }

  Future<bool> logout() async {
    try {
      await _api.logout();
    } catch (_) {
      // The interceptor clears rejected credentials before surfacing a final
      // 401. In that case the server has already told us this session is no
      // longer valid, so finish the local logout instead of restoring a stale
      // authenticated UI state.
      if (await _tokenStore.readTokens() == null) {
        await _disconnectClient();
        await _clearAccountState();
        return true;
      }
      return false;
    }
    await clearLocalSession();
    return true;
  }

  /// Best-effort server-side sign-out before leaving a server. Local state is
  /// left alone and an unreachable server never blocks the caller for long.
  Future<void> revokeSession({
    Duration timeout = const Duration(seconds: 5),
  }) async {
    try {
      await _api.logout().timeout(timeout);
    } catch (_) {
      // The caller discards the local session either way.
    }
  }

  Future<void> clearLocalSession() async {
    try {
      await _disconnectClient();
      await _tokenStore.clearTokens();
    } finally {
      await _clearAccountState();
    }
  }

  Future<User?> restoreCurrentUser() async {
    if (await _tokenStore.readTokens() == null) return null;
    try {
      return await _api.getCurrentUser();
    } on DioException catch (error) {
      if (_isAuthenticationRejection(error)) {
        await clearLocalSession();
        return null;
      }
      rethrow;
    }
  }

  Future<User> storeAuthResponse(AuthResponse response) async {
    ApiClient.invalidateSessionEpoch();
    await _tokenStore.writeTokens(
      AuthTokenPair(
        accessToken: response.accessToken,
        refreshToken: response.refreshToken,
        sessionId: response.sessionId,
      ),
    );
    return response.user;
  }
}

bool _isAuthenticationRejection(DioException error) {
  return switch (error.response?.statusCode) {
    400 || 401 || 409 => true,
    _ => false,
  };
}

AccountDeletionFailure _mapAccountDeletionFailure(DioException error) {
  final data = error.response?.data;
  final errorCode = data is Map ? data['errorCode'] : null;
  return switch (errorCode) {
    'current_password_invalid' => AccountDeletionFailure.invalidPassword,
    'last_admin' || 'environment_admin' =>
      AccountDeletionFailure.lastAdministrator,
    _ when error.response?.statusCode == 401 =>
      AccountDeletionFailure.sessionExpired,
    _
        when error.response == null ||
            error.type == DioExceptionType.connectionError ||
            error.type == DioExceptionType.connectionTimeout ||
            error.type == DioExceptionType.receiveTimeout ||
            error.type == DioExceptionType.sendTimeout =>
      AccountDeletionFailure.serverUnavailable,
    _ => AccountDeletionFailure.unknown,
  };
}

Future<void> _noAccountStateCleanup() async {}
