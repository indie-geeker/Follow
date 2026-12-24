import 'package:dio/dio.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:follow/data/services/api/api_client.dart';
import 'package:follow/data/services/api/offline_response_cache.dart';

/// True while the server does not answer.
class ServerOffline extends Notifier<bool> {
  @override
  bool build() {
    final reachability = ApiClient.reachability;
    void update() => state = reachability.isOffline;
    reachability.addListener(update);
    ref.onDispose(() => reachability.removeListener(update));
    return reachability.isOffline;
  }

  Future<void> retry() => ApiClient.reachability.probeNow();
}

final serverOfflineProvider = NotifierProvider<ServerOffline, bool>(
  ServerOffline.new,
);

/// Decides whether a failed provider loads again on its own.
///
/// A provider counts as loading until its last retry, which would hide the
/// error, and the button to try again, for as long as the server is away. The
/// app reloads by itself once the server is back.
Duration? retryProvider(int retryCount, Object error) {
  if (error is DioException) {
    final status = error.response?.statusCode;
    if (isServerUnreachable(error) || (status != null && status < 500)) {
      return null;
    }
  }
  return ProviderContainer.defaultRetry(retryCount, error, maxRetries: 2);
}
