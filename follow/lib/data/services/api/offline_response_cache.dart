import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';
import 'package:follow/core/cache/disk_cache.dart';
import 'package:follow/data/services/api/server_reachability.dart';

/// Whether [error] means the server could not be reached, as opposed to it
/// having answered with an error.
bool isServerUnreachable(DioException error) {
  if (error.response != null) return false;
  return switch (error.type) {
    DioExceptionType.connectionError ||
    DioExceptionType.connectionTimeout ||
    DioExceptionType.sendTimeout ||
    DioExceptionType.receiveTimeout => true,
    DioExceptionType.unknown => error.error is IOException,
    _ => false,
  };
}

/// Whether [error] means the server is gone, even if a proxy answered for it.
bool isServerAway(DioException error) =>
    isServerUnreachable(error) ||
    const {502, 503, 504}.contains(error.response?.statusCode);

typedef SavedResponse = ({
  int status,
  Map<String, String> headers,
  Object? data,
});

/// Last successful answers of the read-only library endpoints, on disk.
class OfflineResponseStore {
  OfflineResponseStore(this._disk);

  final DiskCache _disk;
  Future<void> _tail = Future<void>.value();

  /// Searches are left out: every keystroke would be saved.
  static final _cacheable = RegExp(
    r'^/api/(auth/me|tags|system/capabilities|user/(favorites|history)'
    r'|tracks(/[^/]+(/lyrics)?)?|(artists|albums|playlists)(/[^/]+)?)$',
  );

  static bool isCacheable(RequestOptions options) =>
      !kIsWeb &&
      options.method.toUpperCase() == 'GET' &&
      _cacheable.hasMatch(options.uri.path) &&
      !options.uri.queryParameters.containsKey('search');

  /// `/api/user/favorites/1` and `/api/user/favorites` share a resource, so a
  /// change to one can drop what was saved for the other.
  static String resourceOf(Uri uri) {
    final segments = uri.pathSegments.skip(1);
    return segments.take(segments.firstOrNull == 'user' ? 2 : 1).join('_');
  }

  static String _keyOf(Uri uri) {
    final query = uri.queryParametersAll.entries.toList()
      ..sort((a, b) => a.key.compareTo(b.key));
    return jsonEncode([
      uri.path,
      for (final entry in query) [entry.key, entry.value],
    ]);
  }

  Future<File> _fileFor(Uri uri) async {
    final directory = await _disk.serverFolder(DiskCacheFolder.responses);
    final key = _keyOf(uri);
    final name = '${_hash(key, 0x811c9dc5)}${_hash(key, 0x01234567)}';
    return File('${directory.path}/${resourceOf(uri)}-$name.json');
  }

  /// FNV-1a. The full key is stored too, so a collision is only a miss.
  static String _hash(String value, int seed) {
    var hash = seed;
    for (final byte in utf8.encode(value)) {
      hash = ((hash ^ byte) * 0x01000193) & 0xffffffff;
    }
    return hash.toRadixString(16).padLeft(8, '0');
  }

  Future<bool> contains(Uri uri) async {
    try {
      return await (await _fileFor(uri)).exists();
    } catch (_) {
      return false;
    }
  }

  Future<SavedResponse?> read(Uri uri) async {
    try {
      final file = await _fileFor(uri);
      if (!await file.exists()) return null;
      final saved = jsonDecode(await file.readAsString());
      if (saved is! Map<String, dynamic> || saved['key'] != _keyOf(uri)) {
        return null;
      }
      unawaited(_disk.touch(file));
      return (
        status: saved['status'] as int,
        headers: Map<String, String>.from(saved['headers'] as Map),
        data: saved['data'],
      );
    } catch (error) {
      debugPrint('Saved response is unreadable: $error');
      return null;
    }
  }

  /// Everything saved for [resources], as named by [resourceOf].
  Future<List<({String path, Object? data})>> readAll(
    Set<String> resources,
  ) async {
    final answers = <({String path, Object? data})>[];
    if (kIsWeb) return answers;
    try {
      final directory = await _disk.serverFolder(DiskCacheFolder.responses);
      if (!await directory.exists()) return answers;
      await for (final entity in directory.list()) {
        final name = entity.path.split(RegExp(r'[/\\]')).last;
        if (entity is! File ||
            !name.endsWith('.json') ||
            !resources.contains(name.split('-').first)) {
          continue;
        }
        try {
          final saved = jsonDecode(await entity.readAsString()) as Map;
          final key = jsonDecode(saved['key'] as String) as List;
          answers.add((path: key.first as String, data: saved['data']));
        } catch (error) {
          debugPrint('Saved response is unreadable: $error');
        }
      }
    } catch (error) {
      debugPrint('Saved responses are out of reach: $error');
    }
    return answers;
  }

  /// Saves unless [isCurrent] says the session ended while this was waiting.
  Future<void> write(
    Uri uri,
    SavedResponse response, {
    required bool Function() isCurrent,
  }) => _serialized(() async {
    if (!isCurrent()) return;
    final file = await _fileFor(uri);
    final content = jsonEncode({
      'key': _keyOf(uri),
      'status': response.status,
      'headers': response.headers,
      'data': response.data,
    });
    await file.parent.create(recursive: true);
    final partial = File('${file.path}${DiskCache.partialSuffix}');
    await partial.writeAsString(content);
    await partial.rename(file.path);
    _disk.scheduleTrim();
  });

  /// Drops what a successful change to [uri] has made out of date.
  Future<void> evictResource(Uri uri) => _serialized(() async {
    final directory = await _disk.serverFolder(DiskCacheFolder.responses);
    if (!await directory.exists()) return;
    final prefix = '${resourceOf(uri)}-';
    await for (final entity in directory.list()) {
      final name = entity.path.split(RegExp(r'[/\\]')).last;
      if (entity is File && name.startsWith(prefix)) await entity.delete();
    }
  });

  /// Saved responses describe one account, so signing out removes them.
  Future<void> clear() => _serialized(
    () => _disk.clear(folders: const [DiskCacheFolder.responses]),
  );

  Future<void> _serialized(Future<void> Function() action) =>
      _tail = _tail.then((_) => action()).catchError((Object error) {
        debugPrint('Saving responses failed: $error');
      });
}

/// Answers library requests from [OfflineResponseStore] when the server cannot
/// be reached, and reports what it learns to [ServerReachability].
class OfflineResponseInterceptor extends Interceptor {
  OfflineResponseInterceptor({
    required OfflineResponseStore store,
    required ServerReachability reachability,
    required int Function() sessionEpoch,
  }) : _store = store,
       _reachability = reachability,
       _sessionEpoch = sessionEpoch;

  /// With a saved answer at hand there is no point in waiting the full
  /// timeout for a server that is not responding.
  static const fallbackConnectTimeout = Duration(seconds: 6);
  static const fallbackReceiveTimeout = Duration(seconds: 15);

  static const _epochKey = '_offlineEpoch';
  static const _savedHeaders = ['x-follow-lyrics-format', 'content-type'];

  /// Playing a song adds to the history, which must not wipe the saved list.
  static const _evictedByChanges = {'playlists', 'user_favorites'};

  final OfflineResponseStore _store;
  final ServerReachability _reachability;
  final int Function() _sessionEpoch;

  @override
  Future<void> onRequest(
    RequestOptions options,
    RequestInterceptorHandler handler,
  ) async {
    options.extra[_epochKey] = _sessionEpoch();
    if (!OfflineResponseStore.isCacheable(options)) {
      handler.next(options);
      return;
    }
    if (_reachability.isOffline) {
      final saved = await _saved(options);
      if (saved != null) {
        unawaited(_reachability.probeNow());
        handler.resolve(saved);
        return;
      }
    } else if (await _store.contains(options.uri)) {
      options.connectTimeout = fallbackConnectTimeout;
      options.receiveTimeout = fallbackReceiveTimeout;
    }
    handler.next(options);
  }

  @override
  void onResponse(
    Response<dynamic> response,
    ResponseInterceptorHandler handler,
  ) {
    final options = response.requestOptions;
    // An answer from before a server switch says nothing about this server.
    if (_isCurrent(options)) {
      _reachability.markOnline();
      if (OfflineResponseStore.isCacheable(options)) {
        unawaited(
          _store.write(options.uri, (
            status: response.statusCode ?? 200,
            headers: {
              for (final name in _savedHeaders)
                if (response.headers.value(name) case final value?) name: value,
            },
            data: response.data,
          ), isCurrent: () => _isCurrent(options)),
        );
      } else if (!const {'GET', 'HEAD'}.contains(options.method) &&
          _evictedByChanges.contains(
            OfflineResponseStore.resourceOf(options.uri),
          )) {
        unawaited(_store.evictResource(options.uri));
      }
    }
    handler.next(response);
  }

  @override
  Future<void> onError(
    DioException err,
    ErrorInterceptorHandler handler,
  ) async {
    final options = err.requestOptions;
    final unreachable = isServerUnreachable(err);
    if (_isCurrent(options)) {
      if (err.response?.statusCode == 502) {
        // Only a proxy answered, on behalf of a server that is gone.
        _reachability.markOffline();
      } else if (err.response != null) {
        _reachability.markOnline();
      } else if (unreachable && err.type != DioExceptionType.receiveTimeout) {
        // A slow answer is not an absent server.
        _reachability.markOffline();
      }
      if (isServerAway(err) && OfflineResponseStore.isCacheable(options)) {
        final saved = await _saved(options);
        if (saved != null && _isCurrent(options)) {
          handler.resolve(saved);
          return;
        }
      }
    }
    handler.next(err);
  }

  bool _isCurrent(RequestOptions options) =>
      options.extra[_epochKey] == _sessionEpoch();

  Future<Response<dynamic>?> _saved(RequestOptions options) async {
    final saved = await _store.read(options.uri);
    if (saved == null) return null;
    return Response<dynamic>(
      requestOptions: options,
      statusCode: saved.status,
      headers: Headers.fromMap({
        for (final entry in saved.headers.entries) entry.key: [entry.value],
      }),
      data: saved.data,
    );
  }
}
