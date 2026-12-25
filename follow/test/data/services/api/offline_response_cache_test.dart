import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:follow/core/cache/disk_cache.dart';
import 'package:follow/data/services/api/offline_response_cache.dart';
import 'package:follow/data/services/api/server_reachability.dart';

class _Server implements HttpClientAdapter {
  final requests = <RequestOptions>[];
  bool unreachable = false;
  int status = 200;
  Object body = {'data': 'fresh'};
  Future<void> Function()? beforeAnswer;

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) async {
    requests.add(options);
    await beforeAnswer?.call();
    if (unreachable) {
      throw DioException.connectionError(
        requestOptions: options,
        reason: 'no route to host',
      );
    }
    return ResponseBody.fromString(
      jsonEncode(body),
      status,
      headers: {
        'content-type': ['application/json'],
      },
    );
  }

  @override
  void close({bool force = false}) {}
}

void main() {
  late Directory root;
  late OfflineResponseStore store;
  late ServerReachability reachability;
  late _Server server;
  late Dio dio;
  var epoch = 0;
  var probes = 0;
  var reachable = false;

  setUp(() async {
    root = await Directory.systemTemp.createTemp('follow_responses_');
    store = OfflineResponseStore(DiskCache(root: () async => root));
    epoch = 0;
    probes = 0;
    reachable = false;
    reachability = ServerReachability(
      probe: () async {
        probes++;
        return reachable;
      },
    );
    server = _Server();
    dio = Dio(BaseOptions(baseUrl: 'https://music.home'))
      ..httpClientAdapter = server
      ..interceptors.add(
        OfflineResponseInterceptor(
          store: store,
          reachability: reachability,
          sessionEpoch: () => epoch,
        ),
      );
  });
  tearDown(() async {
    reachability.dispose();
    await store.clear();
    await root.delete(recursive: true);
  });

  /// Waits for the write that follows an answer.
  Future<void> saved(String path) async {
    final uri = Uri.parse('https://music.home$path');
    for (var i = 0; i < 200 && !await store.contains(uri); i++) {
      await Future<void>.delayed(const Duration(milliseconds: 5));
    }
    expect(await store.contains(uri), isTrue);
  }

  test('answers from the last good response while unreachable', () async {
    await dio.get<Object?>('/api/tracks?page=1');
    await saved('/api/tracks?page=1');

    server.unreachable = true;
    final fallback = await dio.get<Object?>('/api/tracks?page=1');
    expect(fallback.data, {'data': 'fresh'});
    expect(reachability.isOffline, isTrue);

    // Known to be offline: no more waiting for the network.
    final before = server.requests.length;
    await dio.get<Object?>('/api/tracks?page=1');
    expect(server.requests, hasLength(before));
    expect(probes, greaterThan(0));

    // Nothing was saved for another page, so its error stays visible.
    await expectLater(
      dio.get<Object?>('/api/tracks?page=2'),
      throwsA(isA<DioException>()),
    );
  });

  test('a real answer ends the offline state and refreshes the copy', () async {
    await dio.get<Object?>('/api/albums');
    await saved('/api/albums');
    reachability.markOffline();
    reachability.markOnline();
    server.body = {'data': 'newer'};
    await dio.get<Object?>('/api/albums');
    final uri = Uri.parse('https://music.home/api/albums');
    for (var i = 0; i < 200; i++) {
      if ((await store.read(uri))?.data case {'data': 'newer'}) break;
      await Future<void>.delayed(const Duration(milliseconds: 5));
    }
    expect((await store.read(uri))?.data, {'data': 'newer'});
    expect(reachability.isOffline, isFalse);
  });

  test('a proxy without its server behind it counts as offline', () async {
    server.status = 502;
    await expectLater(
      dio.get<Object?>('/api/tracks'),
      throwsA(isA<DioException>()),
    );
    expect(reachability.isOffline, isTrue);

    // The server itself says 503 while busy.
    reachability.markOnline();
    server.status = 503;
    await expectLater(
      dio.get<Object?>('/api/tracks'),
      throwsA(isA<DioException>()),
    );
    expect(reachability.isOffline, isFalse);
  });

  test('waits less for the server when a copy exists', () async {
    await dio.get<Object?>('/api/artists');
    await saved('/api/artists');
    await dio.get<Object?>('/api/artists');
    expect(
      server.requests.last.connectTimeout,
      OfflineResponseInterceptor.fallbackConnectTimeout,
    );
    expect(server.requests.first.connectTimeout, isNull);
  });

  test('errors the server gave on purpose are never hidden', () async {
    await dio.get<Object?>('/api/playlists/1');
    await saved('/api/playlists/1');
    server.status = 404;
    await expectLater(
      dio.get<Object?>('/api/playlists/1'),
      throwsA(isA<DioException>()),
    );
    // A proxy in front of a stopped server is as good as no answer.
    server.status = 502;
    final fallback = await dio.get<Object?>('/api/playlists/1');
    expect(fallback.data, {'data': 'fresh'});
  });

  test('changing a playlist drops its saved copies', () async {
    await dio.get<Object?>('/api/playlists/1');
    await saved('/api/playlists/1');
    await dio.get<Object?>('/api/albums');
    await saved('/api/albums');
    await dio.put<Object?>('/api/playlists/1', data: {'name': 'x'});
    final uri = Uri.parse('https://music.home/api/playlists/1');
    for (var i = 0; i < 200 && await store.contains(uri); i++) {
      await Future<void>.delayed(const Duration(milliseconds: 5));
    }
    expect(await store.contains(uri), isFalse);
    expect(
      await store.contains(Uri.parse('https://music.home/api/albums')),
      isTrue,
    );
  });

  test('an answer that arrives after signing out is not saved', () async {
    server.beforeAnswer = () async => epoch++;
    await dio.get<Object?>('/api/auth/me');
    await Future<void>.delayed(const Duration(milliseconds: 50));
    expect(
      await store.contains(Uri.parse('https://music.home/api/auth/me')),
      isFalse,
    );
  });

  test('only plain library reads are saved', () {
    bool cacheable(String path, [String method = 'GET']) =>
        OfflineResponseStore.isCacheable(
          RequestOptions(
            baseUrl: 'https://music.home',
            path: path,
            method: method,
          ),
        );
    expect(cacheable('/api/tracks?page=1'), isTrue);
    expect(cacheable('/api/tracks/1/lyrics'), isTrue);
    expect(cacheable('/api/user/favorites'), isTrue);
    expect(cacheable('/api/tracks?search=a'), isFalse);
    expect(cacheable('/api/tracks/1/stream'), isFalse);
    expect(cacheable('/api/auth/sessions'), isFalse);
    expect(cacheable('/api/auth/login', 'POST'), isFalse);
  });

  test('keeps probing until the server is back', () async {
    reachability.markOffline();
    await reachability.probeNow();
    expect(reachability.isOffline, isTrue);
    reachable = true;
    await reachability.probeNow();
    expect(reachability.isOffline, isFalse);
    await reachability.probeNow();
    expect(probes, 2, reason: 'nothing to check while online');
  });

  testWidgets('keeps looking after a check that outlived its outage', (
    tester,
  ) async {
    final checks = <Completer<bool>>[];
    final watched = ServerReachability(
      probe: () {
        checks.add(Completer<bool>());
        return checks.last.future;
      },
    );
    watched.markOffline();
    await tester.pump(const Duration(seconds: 5));
    expect(checks, hasLength(1));

    // The connection flickers while that check still hangs.
    watched.markOnline();
    watched.markOffline();
    await tester.pump(const Duration(seconds: 6));
    checks.first.complete(false);
    await tester.pump(const Duration(minutes: 2));
    expect(checks.length, greaterThan(1));

    watched.dispose();
    checks.last.complete(false);
    await tester.pump(const Duration(minutes: 2));
  });

  test('reads back everything that was saved for some resources', () async {
    server.body = {'tracks': <Object>[]};
    for (final path in [
      '/api/tracks?page=1&pageSize=20',
      '/api/tracks?page=2&pageSize=20',
      '/api/user/favorites',
      '/api/albums',
    ]) {
      await dio.get<Object?>(path);
      await saved(path);
    }
    final folder = await DiskCache(
      root: () async => root,
    ).serverFolder(DiskCacheFolder.responses);
    await File('${folder.path}/tracks-broken.json').writeAsString('{');

    final answers = await store.readAll(const {'tracks', 'user_favorites'});
    expect(
      answers.map((answer) => answer.path),
      unorderedEquals(['/api/tracks', '/api/tracks', '/api/user/favorites']),
    );
    expect(answers.first.data, server.body);
    await store.clear();
    expect(await store.readAll(const {'tracks'}), isEmpty);
  });
}
