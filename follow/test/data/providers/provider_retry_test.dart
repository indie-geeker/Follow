import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:follow/data/providers/connectivity_provider.dart';

void main() {
  final options = RequestOptions(path: '/api/tracks');
  DioException status(int code) => DioException.badResponse(
    statusCode: code,
    requestOptions: options,
    response: Response(requestOptions: options, statusCode: code),
  );

  test('an unreachable server is reported at once', () {
    final refused = DioException.connectionError(
      requestOptions: options,
      reason: 'refused',
    );
    expect(retryProvider(0, refused), isNull);
    expect(retryProvider(0, status(404)), isNull);
  });

  test('a failing server is retried a little, not for a minute', () {
    expect(retryProvider(0, status(500)), isNotNull);
    expect(retryProvider(1, status(500)), isNotNull);
    expect(retryProvider(2, status(500)), isNull);
  });
}
