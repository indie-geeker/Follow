import 'dart:async';
import 'dart:io';

import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:follow/data/services/api/api_service.dart';
import 'package:follow/core/network/audio_quality.dart';

void main() {
  final api = ApiService(dio: Dio(BaseOptions(baseUrl: 'https://music.home')));

  test('stream URLs stay on the configured API origin', () {
    expect(
      api.getStreamUrl('track id'),
      'https://music.home/api/tracks/track%20id/stream',
    );
  });

  test('quality and expected download representation stay in the query', () {
    final uri = Uri.parse(
      api.getStreamUrl(
        'track id',
        quality: AudioQuality.medium,
        expectedContentType: 'audio/mp4',
      ),
    );
    expect(uri.pathSegments, ['api', 'tracks', 'track id', 'stream']);
    expect(uri.queryParameters, {
      'quality': 'medium',
      'expectedContentType': 'audio/mp4',
    });
  });

  test('stream URLs reject traversal and URL-shaped identifiers', () {
    for (final id in ['../private', 'folder/track', 'https://evil/track']) {
      expect(() => api.getStreamUrl(id), throwsFormatException, reason: id);
    }
  });

  test('an empty page contract has zero total pages', () {
    final response = TrackListResponse.fromJson({
      'tracks': <Map<String, dynamic>>[],
      'totalCount': 0,
      'page': 1,
      'pageSize': 20,
      'totalPages': 0,
    });

    expect(response.totalPages, 0);
  });

  test('track pagination rejects values outside the server contract', () async {
    await expectLater(api.getTracks(page: 0), throwsA(isA<ArgumentError>()));
    await expectLater(
      api.getTracks(pageSize: 101),
      throwsA(isA<ArgumentError>()),
    );
  });

  test(
    'audio representation HEAD probe extends receiveTimeout for on-demand transcoding',
    () async {
      RequestOptions? capturedOptions;
      final dio = Dio(BaseOptions(baseUrl: 'https://music.home'));
      dio.interceptors.add(
        InterceptorsWrapper(
          onRequest: (options, handler) {
            capturedOptions = options;
            handler.resolve(
              Response<void>(
                requestOptions: options,
                statusCode: 200,
                headers: Headers.fromMap({
                  'x-follow-audio-profile': ['medium'],
                  'content-type': ['audio/mp4; charset=utf-8'],
                }),
              ),
            );
          },
        ),
      );

      final mediaApi = ApiService(dio: dio);
      final result = await mediaApi.getAudioRepresentation(
        'track-1',
        AudioQuality.medium,
      );

      expect(capturedOptions?.method, 'HEAD');
      expect(capturedOptions?.receiveTimeout, ApiService.transcodeProbeTimeout);
      expect(result.quality, AudioQuality.medium);
      expect(result.contentType, 'audio/mp4');
    },
  );

  test('preparing a quality waits for the server, not for the file', () async {
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    addTearDown(() => server.close(force: true));
    final transcoded = Completer<void>();
    HttpRequest? received;
    server.listen((request) async {
      received = request;
      await transcoded.future;
      // Ignores the range and never finishes the body.
      request.response.bufferOutput = false;
      request.response.add([1, 2, 3]);
    });

    // The app only accepts HTTPS origins, so redirect below that check.
    final dio = Dio(BaseOptions(baseUrl: 'https://music.home'));
    dio.interceptors.add(
      InterceptorsWrapper(
        onRequest: (options, handler) {
          final uri = options.uri;
          options.path = Uri.http(
            '127.0.0.1:${server.port}',
            uri.path,
            uri.queryParameters,
          ).toString();
          handler.next(options);
        },
      ),
    );
    final api = ApiService(dio: dio);
    var done = false;
    final preparing = api
        .prepareAudioRepresentation('track-1', AudioQuality.medium)
        .then((_) => done = true);
    await Future<void>.delayed(const Duration(milliseconds: 100));
    expect(done, isFalse);
    expect(received?.method, 'GET');
    expect(received?.headers.value('range'), 'bytes=0-0');
    expect(received?.uri.queryParameters['quality'], 'medium');

    transcoded.complete();
    await preparing.timeout(const Duration(seconds: 5));
  });

  test('preparing the next tracks posts their ids and the quality', () async {
    RequestOptions? sent;
    final dio = Dio(BaseOptions(baseUrl: 'https://music.home'));
    dio.interceptors.add(
      InterceptorsWrapper(
        onRequest: (options, handler) {
          sent = options;
          handler.resolve(
            Response<void>(requestOptions: options, statusCode: 202),
          );
        },
      ),
    );
    await ApiService(dio: dio).prepareTracks(['b', 'c'], AudioQuality.medium);
    expect(sent?.method, 'POST');
    expect(sent?.path, '/api/tracks/prepare');
    expect(sent?.data, {
      'ids': ['b', 'c'],
      'quality': 'medium',
    });
  });

  for (final (status, header, offline) in [
    (503, 'LIBRARY_OFFLINE', true),
    (503, null, false),
    (404, null, false),
    (200, null, false),
  ]) {
    test(
      'library is ${offline ? '' : 'not '}offline for $status/$header',
      () async {
        final dio = Dio(BaseOptions(baseUrl: 'https://music.home'));
        dio.interceptors.add(
          InterceptorsWrapper(
            onRequest: (options, handler) {
              final response = Response<void>(
                requestOptions: options,
                statusCode: status,
                headers: Headers.fromMap({
                  if (header != null) 'x-follow-error': [header],
                }),
              );
              if (status == 200) return handler.resolve(response);
              handler.reject(
                DioException(requestOptions: options, response: response),
              );
            },
          ),
        );
        expect(await ApiService(dio: dio).isLibraryOffline('track-1'), offline);
      },
    );
  }

  test('albums and artists without playable tracks are not listed', () async {
    final dio = Dio(BaseOptions(baseUrl: 'https://music.home'));
    dio.interceptors.add(
      InterceptorsWrapper(
        onRequest: (options, handler) => handler.resolve(
          Response<dynamic>(
            requestOptions: options,
            statusCode: 200,
            data: [
              {'id': 'empty', 'name': 'E', 'title': 'E', 'trackCount': 0},
              {'id': 'full', 'name': 'F', 'title': 'F', 'trackCount': 2},
              {'id': 'unknown', 'name': 'U', 'title': 'U'},
            ],
          ),
        ),
      ),
    );
    final mediaApi = ApiService(dio: dio);
    expect((await mediaApi.getAlbums()).map((a) => a.id), ['full', 'unknown']);
    expect((await mediaApi.getArtists()).map((a) => a.id), ['full', 'unknown']);
  });

  test('audio representation HEAD probe forwards CancelToken', () async {
    CancelToken? capturedToken;
    final dio = Dio(BaseOptions(baseUrl: 'https://music.home'));
    dio.interceptors.add(
      InterceptorsWrapper(
        onRequest: (options, handler) {
          capturedToken = options.cancelToken;
          handler.reject(
            DioException.requestCancelled(
              requestOptions: options,
              reason: 'superseded',
            ),
          );
        },
      ),
    );

    final token = CancelToken();
    final mediaApi = ApiService(dio: dio);
    await expectLater(
      mediaApi.getAudioRepresentation(
        'track-1',
        AudioQuality.low,
        cancelToken: token,
      ),
      throwsA(
        isA<DioException>().having(
          (e) => e.type,
          'type',
          DioExceptionType.cancel,
        ),
      ),
    );
    expect(capturedToken, same(token));
  });

  test(
    'batchLookupTracks deduplicates and chunks requests by 100 IDs',
    () async {
      final requestedChunks = <List<dynamic>>[];
      final dio = Dio(BaseOptions(baseUrl: 'https://music.home'));
      dio.interceptors.add(
        InterceptorsWrapper(
          onRequest: (options, handler) {
            expect(options.method, 'POST');
            expect(options.path, '/api/tracks/batch-lookup');
            final ids = (options.data as Map<String, dynamic>)['ids'] as List;
            requestedChunks.add(ids);
            handler.resolve(
              Response<List<Map<String, dynamic>>>(
                requestOptions: options,
                statusCode: 200,
                data: [
                  for (final id in ids)
                    {
                      'id': id,
                      'title': 'Track $id',
                      'metadataLocked': true,
                      'artist': {
                        'id': 'a1',
                        'name': 'Artist',
                        'trackCount': 12,
                      },
                      'album': {'id': 'al1', 'title': 'Album', 'trackCount': 8},
                    },
                ],
              ),
            );
          },
        ),
      );

      final batchApi = ApiService(dio: dio);
      final ids = [
        ...List.generate(105, (i) => 'track-$i'),
        'track-0', // duplicate
        '  ', // blank
      ];
      final result = await batchApi.batchLookupTracks(ids);

      expect(requestedChunks, hasLength(2));
      expect(requestedChunks[0], hasLength(100));
      expect(requestedChunks[1], hasLength(5));
      expect(result, hasLength(105));
      expect(result.first.metadataLocked, isTrue);
      expect(result.first.artist?.trackCount, 12);
      expect(result.first.album?.trackCount, 8);
    },
  );
}
