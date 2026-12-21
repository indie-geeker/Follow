import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:follow/data/models/lyric_line.dart';
import 'package:follow/data/services/lyrics_service.dart';

Dio _dioRespondingWith(Object data, {int statusCode = 200, String? format}) {
  final dio = Dio();
  dio.interceptors.add(
    InterceptorsWrapper(
      onRequest: (options, handler) {
        final response = Response<Object>(
          requestOptions: options,
          statusCode: statusCode,
          data: data,
          headers: Headers.fromMap({
            if (format != null) 'x-follow-lyrics-format': [format],
          }),
        );
        if (statusCode >= 400) {
          handler.reject(
            DioException(
              requestOptions: options,
              response: response,
              type: DioExceptionType.badResponse,
            ),
          );
          return;
        }
        handler.resolve(response);
      },
    ),
  );
  return dio;
}

void main() {
  test(
    'renders server-marked plain lyrics without synthetic timestamps',
    () async {
      final lyrics = await LyricsService(
        dio: _dioRespondingWith('第一行\n第二行', format: 'plain'),
      ).fetchLyrics('track-1');
      expect(lyrics.single.plainText, isTrue);
      expect(lyrics.single.text, '第一行\n第二行');
    },
  );

  test('recognizes instrumental tracks and absent direct sidecars', () async {
    final instrumental = await LyricsService(
      dio: _dioRespondingWith('', statusCode: 204, format: 'instrumental'),
    ).fetchLyrics('track-1');
    expect(instrumental.single.instrumental, isTrue);
    expect(
      await LyricsService(
        dio: _dioRespondingWith('', statusCode: 204),
      ).fetchLyrics('track-2'),
      isEmpty,
    );
  });

  test('returns timed lines for a valid LRC response', () async {
    final service = LyricsService(
      dio: _dioRespondingWith('[00:01.20]第一行\n[00:02.250]第二行'),
    );

    final lyrics = await service.fetchLyrics('track-1');

    expect(lyrics.map((line) => line.text), ['第一行', '第二行']);
    expect(lyrics[0].timestamp, const Duration(milliseconds: 1200));
    expect(lyrics[1].timestamp, const Duration(milliseconds: 2250));
    expect(lyrics.every((line) => line.segments.isEmpty), isTrue);
  });

  test('parses enhanced LRC segments without inventing timing', () {
    final lyric = LyricsService()
        .parseLrc('[00:12.00]<00:12.00>我<00:12.30>爱<00:12.550>你')
        .single;

    expect(lyric.text, '我爱你');
    expect(lyric.segments, [
      const LyricSegment(timestamp: Duration(seconds: 12), text: '我'),
      const LyricSegment(timestamp: Duration(milliseconds: 12300), text: '爱'),
      const LyricSegment(timestamp: Duration(milliseconds: 12550), text: '你'),
    ]);
  });

  test('preserves spaces supplied by enhanced English lyrics', () {
    final lyric = LyricsService()
        .parseLrc('[00:01.00]<00:01.00>Hello <00:01.50>world<00:02.00>!')
        .single;

    expect(lyric.text, 'Hello world!');
    expect(lyric.segments.map((segment) => segment.text), [
      'Hello ',
      'world',
      '!',
    ]);
  });

  test('allows ordinary and enhanced lyric lines to coexist', () {
    final lyrics = LyricsService().parseLrc(
      '[00:01.00]ordinary\n'
      '[00:02.00]<00:02.00>逐<00:02.20>字',
    );

    expect(lyrics[0].text, 'ordinary');
    expect(lyrics[0].segments, isEmpty);
    expect(lyrics[1].text, '逐字');
    expect(lyrics[1].segments, hasLength(2));
  });

  test('falls back when text appears before the first inline timestamp', () {
    final lyric = LyricsService().parseLrc('[00:12.00]前缀<00:12.20>正文').single;

    expect(lyric.text, '前缀正文');
    expect(lyric.segments, isEmpty);
  });

  test('falls back when inline timestamps decrease', () {
    final lyric = LyricsService()
        .parseLrc('[00:12.00]<00:12.50>先<00:12.20>后')
        .single;

    expect(lyric.text, '先后');
    expect(lyric.segments, isEmpty);
  });

  test('falls back when an inline timed segment is empty', () {
    final lyric = LyricsService()
        .parseLrc('[00:12.00]<00:12.00><00:12.20>文字')
        .single;

    expect(lyric.text, '文字');
    expect(lyric.segments, isEmpty);
  });

  test(
    'sorts lyrics chronologically while preserving duplicate timestamp order',
    () {
      final service = LyricsService();
      final sourceOrderAtTenSeconds = List.generate(
        40,
        (index) => 'duplicate-$index',
      );
      final input = <String>[
        '[00:20.00]later',
        ...sourceOrderAtTenSeconds.map((text) => '[00:10.00]$text'),
        '[00:05.00]earlier',
      ].join('\n');

      final lyrics = service.parseLrc(input);

      expect(lyrics.first.text, 'earlier');
      expect(
        lyrics
            .where((line) => line.timestamp == const Duration(seconds: 10))
            .map((line) => line.text),
        sourceOrderAtTenSeconds,
      );
      expect(lyrics.last.text, 'later');
    },
  );

  test('treats a 404 lyrics response gracefully as empty lyrics', () async {
    final service = LyricsService(
      dio: _dioRespondingWith('not found', statusCode: 404),
    );

    expect(await service.fetchLyrics('track-1'), isEmpty);
  });

  test(
    'displays legacy untagged plain text without timestamps as plain lyrics',
    () async {
      final service = LyricsService(
        dio: _dioRespondingWith('plain text without timestamps'),
      );

      final lyrics = await service.fetchLyrics('track-1');
      expect(lyrics.single.plainText, isTrue);
      expect(lyrics.single.text, 'plain text without timestamps');
    },
  );

  test(
    'throws LyricsFormatException when synced format contains no timed line',
    () async {
      final service = LyricsService(
        dio: _dioRespondingWith(
          'plain text without timestamps',
          format: 'synced',
        ),
      );

      await expectLater(
        service.fetchLyrics('track-1'),
        throwsA(isA<LyricsFormatException>()),
      );
    },
  );

  test('expands multi-timestamp LRC lines in chronological order', () {
    final lyrics = LyricsService().parseLrc(
      '[00:12.00][01:45.00]Chorus\n'
      '[00:30.00]Verse 2',
    );

    expect(lyrics.map((l) => l.text).toList(), ['Chorus', 'Verse 2', 'Chorus']);
    expect(lyrics.map((l) => l.timestamp).toList(), const [
      Duration(seconds: 12),
      Duration(seconds: 30),
      Duration(minutes: 1, seconds: 45),
    ]);
  });

  test('applies positive and negative [offset:] tags clamped to zero', () {
    final earlier = LyricsService().parseLrc(
      '[offset:500]\n'
      '[00:00.20]Intro\n'
      '[00:10.00]Main',
    );
    expect(earlier[0].timestamp, Duration.zero);
    expect(earlier[1].timestamp, const Duration(milliseconds: 9500));

    final later = LyricsService().parseLrc(
      '[OFFSET:-750]\n'
      '[00:10.00]Delayed',
    );
    expect(later.single.timestamp, const Duration(milliseconds: 10750));
  });

  test('supports 1-3 digit minutes and colon millisecond separators', () {
    final lyrics = LyricsService().parseLrc(
      '[1:05:25]One-digit minute with colon ms\n'
      '[120:03.5]Three-digit minute with single fractional digit\n'
      '[02:15]No fractional part',
    );

    expect(
      lyrics[0].timestamp,
      const Duration(minutes: 1, seconds: 5, milliseconds: 250),
    );
    expect(lyrics[1].timestamp, const Duration(minutes: 2, seconds: 15));
    expect(
      lyrics[2].timestamp,
      const Duration(minutes: 120, seconds: 3, milliseconds: 500),
    );
  });

  test(
    'caches fetched lyrics with a bounded LRU capacity and clears on logout',
    () async {
      var requests = 0;
      final dio = Dio(BaseOptions(baseUrl: 'https://music.home'));
      dio.interceptors.add(
        InterceptorsWrapper(
          onRequest: (options, handler) {
            requests++;
            handler.resolve(
              Response<Object>(
                requestOptions: options,
                statusCode: 200,
                data: '[00:01.00]Line $requests',
                headers: Headers.fromMap({
                  'x-follow-lyrics-format': ['synced'],
                }),
              ),
            );
          },
        ),
      );

      final service = LyricsService(dio: dio);

      final first = await service.fetchLyrics('track-0');
      final repeated = await service.fetchLyrics('track-0');
      expect(requests, 1);
      expect(repeated.single.text, first.single.text);

      // Fill cache past maxCacheEntries (50); track-0 should be evicted.
      for (var i = 1; i <= LyricsService.maxCacheEntries; i++) {
        await service.fetchLyrics('track-$i');
      }
      expect(requests, LyricsService.maxCacheEntries + 1);

      // track-0 was evicted so fetching it again hits the network.
      await service.fetchLyrics('track-0');
      expect(requests, LyricsService.maxCacheEntries + 2);

      // clearCache() invalidates all remaining entries.
      service.clearCache();
      await service.fetchLyrics('track-0');
      expect(requests, LyricsService.maxCacheEntries + 3);
    },
  );
}
