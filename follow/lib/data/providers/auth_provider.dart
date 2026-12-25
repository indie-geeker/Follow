import 'dart:async';

import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';
import 'package:follow/core/l10n/l10n.dart';
import 'package:follow/core/config/app_config.dart';
import 'package:follow/core/theme/player_palette_provider.dart';
import 'package:follow/data/services/auth/remembered_identifier_store.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:follow/data/models/user.dart';
import 'package:follow/data/providers/album_provider.dart';
import 'package:follow/data/providers/api_provider.dart';
import 'package:follow/data/providers/artist_provider.dart';
import 'package:follow/data/providers/audio_provider.dart';
import 'package:follow/data/providers/download_provider.dart';
import 'package:follow/data/providers/history_provider.dart';
import 'package:follow/data/providers/lyrics_provider.dart';
import 'package:follow/data/providers/playlist_provider.dart';
import 'package:follow/data/providers/track_filter_provider.dart';
import 'package:follow/data/providers/track_provider.dart';
import 'package:follow/data/services/api/api_client.dart';
import 'package:follow/data/services/auth/auth_repository.dart';
import 'package:follow/data/services/auth/client_device.dart';
import 'package:follow/data/services/auth/secure_token_store.dart';
import 'package:follow/features/search/providers/search_provider.dart';
import 'package:riverpod_annotation/riverpod_annotation.dart';

part 'auth_provider.g.dart';

/// Token store provider (overridable in tests).
@Riverpod(keepAlive: true)
TokenStore tokenStore(Ref ref) => ApiClient.tokenStore;

/// Authentication state
sealed class AuthState {
  const AuthState();
}

class AuthStateInitial extends AuthState {
  const AuthStateInitial();
}

class AuthStateLoading extends AuthState {
  const AuthStateLoading();
}

class AuthStateAuthenticated extends AuthState {
  final User user;
  const AuthStateAuthenticated(this.user);
}

class AuthStateUnauthenticated extends AuthState {
  const AuthStateUnauthenticated();
}

class AuthStateError extends AuthState {
  final String message;

  /// Whether the server turned down the name or the password.
  final bool badCredentials;
  const AuthStateError(this.message, {this.badCredentials = false});
}

/// Auth provider with Riverpod generator
@Riverpod(keepAlive: true)
class Auth extends _$Auth {
  late AuthRepository _repository;

  @override
  AuthState build() {
    _repository = AuthRepository(
      api: ref.read(apiServiceProvider),
      tokenStore: ref.read(tokenStoreProvider),
      deviceName: clientDeviceName(),
      clearAccountState: _clearAccountState,
      purgeAccountOfflineData: _purgeOfflineDataForAccountDeletion,
    );
    unawaited(Future.microtask(_checkAuth));
    return const AuthStateLoading();
  }

  Future<void> _checkAuth() async {
    if (!ref.mounted) return;
    try {
      final user = await _repository.restoreCurrentUser();
      if (!ref.mounted) return;
      state = user == null
          ? const AuthStateUnauthenticated()
          : AuthStateAuthenticated(user);
    } catch (error) {
      if (!ref.mounted) return;
      state = AuthStateError(_parseError(error));
    }
  }

  Future<void> retryRestore() async {
    if (state is! AuthStateError) return;
    state = const AuthStateLoading();
    await _checkAuth();
  }

  Future<void> login(String identifier, String password) async {
    state = const AuthStateLoading();

    try {
      final user = await _repository.login(identifier, password);
      if (!ref.mounted) return;
      state = AuthStateAuthenticated(user);
    } catch (e) {
      if (!ref.mounted) return;
      state = AuthStateError(
        _parseError(e),
        badCredentials: e is DioException && e.response?.statusCode == 401,
      );
    }
  }

  Future<void> completeInvitationSignIn({
    required String serverOrigin,
    required AuthResponse authResponse,
  }) async {
    final origin = AppConfig.validateServerOrigin(serverOrigin);
    state = const AuthStateLoading();
    try {
      final prefs = await SharedPreferences.getInstance();
      await bindLegacyDownloads(prefs);
      final switchingOrigins = origin != AppConfig.apiBaseUri;

      // Always clear the previous local session and in-memory account state
      // (both cross-origin and same-origin user switches) BEFORE switching
      // servers so Riverpod provider invalidations never read ApiClient while
      // _switchingServers is true.
      await _repository.clearLocalSession();
      await RememberedIdentifierStore(prefs).clear();

      if (switchingOrigins) {
        await ApiClient.switchServer(() async {
          if (!await prefs.setString(
            AppConfig.serverOriginKey,
            origin.toString(),
          )) {
            throw StateError('Failed to save server origin.');
          }
          AppConfig.setServerOrigin(origin.toString());
        });
      }
      final user = await _repository.storeAuthResponse(authResponse);
      if (switchingOrigins) {
        ref.invalidate(downloadPathProvider);
        ref.invalidate(downloadedTracksProvider);
        ref.invalidate(isTrackDownloadedProvider);
        ref.invalidate(downloadedTracksServerMapProvider);
      }
      if (!ref.mounted) return;
      state = AuthStateAuthenticated(user);
    } catch (e) {
      if (!ref.mounted) return;
      state = AuthStateError(_parseError(e));
      rethrow;
    }
  }

  Future<AccountDeletionResult> deleteAccount(String password) async {
    try {
      final result = await _repository.deleteAccount(password);
      try {
        final prefs = await SharedPreferences.getInstance();
        await RememberedIdentifierStore(prefs).clear();
      } catch (_) {}
      if (ref.mounted) {
        state = const AuthStateUnauthenticated();
      }
      return result;
    } on AccountDeletionException catch (error) {
      if (error.failure == AccountDeletionFailure.sessionExpired &&
          ref.mounted) {
        state = const AuthStateUnauthenticated();
      }
      rethrow;
    }
  }

  Future<bool> logout() async {
    final previous = state;
    final revoked = await _repository.logout();
    if (!ref.mounted) return revoked;
    if (revoked) {
      state = const AuthStateUnauthenticated();
      return true;
    }
    state = previous;
    return false;
  }

  /// Points the app at another server. A signed-in session is only ended when
  /// [signOut] is set; returns false when [input] is already the current one.
  Future<bool> changeServer(String input, {bool signOut = false}) async {
    final origin = AppConfig.validateServerOrigin(input);
    if (origin == AppConfig.apiBaseUri) return false;
    final signedIn = state is AuthStateAuthenticated;
    if (state is AuthStateLoading || (signedIn && !signOut)) {
      throw StateError('Sign out or wait for authentication to finish.');
    }
    state = const AuthStateLoading();
    try {
      final prefs = await SharedPreferences.getInstance();
      await bindLegacyDownloads(prefs);
      if (signedIn) await _repository.revokeSession();
      // Clear account state BEFORE switching: mounted pages rebuild their
      // providers, and ApiClient cannot be read while it is switching.
      await _repository.clearLocalSession();
      await RememberedIdentifierStore(prefs).clear();
      await ApiClient.switchServer(() async {
        if (!await prefs.setString(
          AppConfig.serverOriginKey,
          origin.toString(),
        )) {
          throw StateError('Failed to save server origin.');
        }
        AppConfig.setServerOrigin(origin.toString());
      });
      ref.invalidate(downloadPathProvider);
      ref.invalidate(downloadedTracksProvider);
      ref.invalidate(isTrackDownloadedProvider);
      ref.invalidate(downloadedTracksServerMapProvider);
      return true;
    } finally {
      if (ref.mounted) state = const AuthStateUnauthenticated();
    }
  }

  Future<void> sessionExpired() async {
    try {
      await _repository.clearLocalSession();
    } finally {
      if (ref.mounted) {
        state = const AuthStateUnauthenticated();
      }
    }
  }

  Future<void> _clearAccountState() async {
    try {
      await ref.read(audioPlayerServiceProvider).clearQueue();
    } catch (error) {
      debugPrint('Failed to clear playback state on logout: $error');
    }
    try {
      await ref.read(downloadManagerProvider.notifier).clearForLogout();
    } catch (error) {
      debugPrint('Failed to clear download request state on logout: $error');
    }
    await ApiClient.offlineResponses.clear();
    ref.read(lyricsOverlayVisibleProvider.notifier).hide();
    ref.read(lyricsServiceProvider).clearCache();
    ref.read(playerPaletteResolverProvider).clearCache();
    ref.invalidate(currentTrackLyricsProvider);
    ref.invalidate(downloadedTracksProvider);
    ref.invalidate(downloadedTracksServerMapProvider);
    ref.invalidate(favoritesProvider);
    ref.invalidate(historyProvider);
    ref.invalidate(playlistsProvider);
    ref.invalidate(playlistDetailProvider);
    ref.invalidate(trackFilterProvider);
    ref.invalidate(tracksProvider);
    ref.invalidate(albumsProvider);
    ref.invalidate(artistsProvider);
    ref.invalidate(searchQueryProvider);
  }

  Future<bool> _purgeOfflineDataForAccountDeletion() async {
    ref.read(playerPaletteResolverProvider).clearCache();
    return ref
        .read(downloadManagerProvider.notifier)
        .purgeOfflineDataForAccountDeletion();
  }

  String _parseError(dynamic error) {
    final l10n = AppLocalizations(ref.read(appLocaleProvider));
    if (error is DioException) {
      final statusCode = error.response?.statusCode;
      final serverMessage = _extractResponseMessage(error.response?.data);
      if (statusCode == 401) {
        return l10n.get('invalidCredentialsError');
      }
      if (statusCode == 409) {
        return serverMessage ?? l10n.get('emailAlreadyRegisteredError');
      }
      if (statusCode == 429) {
        return serverMessage ?? l10n.get('tooManyRequestsError');
      }
      if (serverMessage != null && serverMessage.isNotEmpty) {
        return serverMessage;
      }
    }
    return l10n.get('networkErrorRetry');
  }

  String? _extractResponseMessage(dynamic data) {
    if (data is Map) {
      final message = data['message'] ?? data['error'];
      if (message is String && message.trim().isNotEmpty) {
        return message.trim();
      }
    }
    return null;
  }
}

/// Check if authenticated
@riverpod
bool isAuthenticated(Ref ref) {
  final authState = ref.watch(authProvider);
  return authState is AuthStateAuthenticated;
}

/// Get current user
@riverpod
User? currentUser(Ref ref) {
  final authState = ref.watch(authProvider);
  if (authState is AuthStateAuthenticated) {
    return authState.user;
  }
  return null;
}
