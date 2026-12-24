import 'package:dio/dio.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:follow/data/providers/audio_provider.dart';

void main() {
  test('playback failures expose a safe recovery message', () {
    const secretBearingError =
        'HTTP 401 at http://10.0.2.2/audio?token=super-secret';

    final message = playbackFailureMessage(Exception(secretBearingError));

    expect(message, '无法播放此歌曲，请检查网络后重试');
    expect(message, isNot(contains('super-secret')));
    expect(message, isNot(contains('10.0.2.2')));
  });

  test('playbackFailureMessage maps missing, 429, and 503 errors safely', () {
    expect(
      playbackFailureMessage(const MissingTrackSourceException()),
      '此歌曲源文件已缺失，无法播放',
    );
    expect(
      playbackFailureMessage(
        DioException(
          requestOptions: RequestOptions(path: '/api/tracks/t1/stream'),
          response: Response(
            requestOptions: RequestOptions(path: '/api/tracks/t1/stream'),
            statusCode: 429,
          ),
        ),
      ),
      '请求过于频繁，请稍后再试',
    );
    expect(
      playbackFailureMessage(
        DioException(
          requestOptions: RequestOptions(path: '/api/tracks/t1/stream'),
          response: Response(
            requestOptions: RequestOptions(path: '/api/tracks/t1/stream'),
            statusCode: 503,
          ),
        ),
      ),
      '服务器正在转码或繁忙，请稍后重试',
    );
  });

  test('an offline library is told apart from a busy server', () {
    final request = RequestOptions(path: '/api/tracks/t1/stream');
    final offline = DioException(
      requestOptions: request,
      response: Response(
        requestOptions: request,
        statusCode: 503,
        headers: Headers.fromMap({
          'x-follow-error': ['LIBRARY_OFFLINE'],
        }),
      ),
    );

    for (final error in [offline, const LibraryOfflineException()]) {
      expect(playbackFailureMessage(error), contains('音乐硬盘未连接'));
      expect(isTransientTranscodeError(error), isFalse);
    }
  });

  test('playback failure provider can report and clear one-shot feedback', () {
    final container = ProviderContainer();
    addTearDown(container.dispose);

    expect(container.read(playbackFailureProvider), isNull);

    container
        .read(playbackFailureProvider.notifier)
        .report(Exception('decoder failed'));
    expect(container.read(playbackFailureProvider), '无法播放此歌曲，请检查网络后重试');

    container.read(playbackFailureProvider.notifier).clear();
    expect(container.read(playbackFailureProvider), isNull);
  });
}
