import 'package:flutter_test/flutter_test.dart';
import 'package:follow/data/services/server/server_origin_policy.dart';

void main() {
  group('ServerOriginPolicy', () {
    test('canonicalizes a trusted HTTPS origin with an optional port', () {
      const policy = ServerOriginPolicy(isDebug: false);

      expect(
        policy.normalize(' HTTPS://Music.Example.com:8443/ ').toString(),
        'https://music.example.com:8443',
      );
    });

    test('rejects every non-origin or credential-bearing value', () {
      const policy = ServerOriginPolicy(isDebug: false);

      for (final value in [
        'http://music.example.com',
        'https://user:password@music.example.com',
        'https://music.example.com/api',
        'https://music.example.com?token=secret',
        'https://music.example.com#fragment',
        'https://m usic.example.com',
        'https://müsic.example.com',
        'https://bad_host.example.com',
      ]) {
        expect(
          () => policy.normalize(value),
          throwsFormatException,
          reason: value,
        );
      }
    });

    test('rejects requests to override certificate validation', () {
      const policy = ServerOriginPolicy(isDebug: true);

      expect(
        () => policy.normalize(
          'https://music.example.com',
          allowCertificateOverride: true,
        ),
        throwsFormatException,
      );
    });

    test('limits cleartext debug origins to the exact local port', () {
      const desktop = ServerOriginPolicy(isDebug: true);
      const android = ServerOriginPolicy(isDebug: true, isAndroid: true);

      expect(
        desktop.normalize('http://localhost:5050').toString(),
        'http://localhost:5050',
      );
      expect(
        desktop.normalize('http://127.0.0.1:5050').toString(),
        'http://127.0.0.1:5050',
      );
      expect(
        desktop.normalize('http://[::1]:5050').toString(),
        'http://[::1]:5050',
      );
      expect(
        android.normalize('http://10.0.2.2:5050').toString(),
        'http://10.0.2.2:5050',
      );

      for (final value in [
        'http://localhost:5000',
        'http://music.example.com:5050',
        'http://10.0.2.2:5050',
      ]) {
        expect(
          () => desktop.normalize(value),
          throwsFormatException,
          reason: value,
        );
      }
      expect(
        () => android.normalize('http://localhost:5050'),
        throwsFormatException,
      );
    });
  });
}
