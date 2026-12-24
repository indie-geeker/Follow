import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:follow/data/services/server/server_discovery_service.dart';
import 'package:follow/data/services/server/server_origin_policy.dart';

void main() {
  const origin = 'https://music.example.com';
  late _DiscoveryAdapter adapter;
  late ServerDiscoveryService service;

  setUp(() {
    adapter = _DiscoveryAdapter(_validDocument());
    final dio = Dio()..httpClientAdapter = adapter;
    service = ServerDiscoveryService(
      dio: dio,
      originPolicy: const ServerOriginPolicy(isDebug: false),
      clientVersion: '0.1.0',
      supportedProtocolVersion: 1,
      timeout: const Duration(milliseconds: 50),
    );
  });

  test('discovers and verifies an immutable server profile', () async {
    final server = await service.discover(origin);

    expect(adapter.requestedUri.toString(), '$origin/.well-known/follow');
    expect(server.origin.toString(), origin);
    expect(server.instanceId, '0d42c6af-0e45-4cd4-aef8-7ed602f191aa');
    expect(server.name, 'Family Music');
    expect(server.apiBasePath, '/api');
    expect(server.capabilities['rangeStreaming'], isTrue);
    expect(server.verifiedAt.isUtc, isTrue);
  });

  test('classifies timeout', () async {
    adapter.error = DioException(
      requestOptions: RequestOptions(path: '/.well-known/follow'),
      type: DioExceptionType.receiveTimeout,
    );

    await _expectFailure(
      service.discover(origin),
      ServerDiscoveryFailure.timeout,
    );
  });

  test('rejects malformed or non-object discovery JSON', () async {
    adapter.rawBody = '{not-json';

    await _expectFailure(
      service.discover(origin),
      ServerDiscoveryFailure.invalidDocument,
    );
  });

  test('rejects unsupported protocol versions', () async {
    adapter.document = _validDocument()..['protocolVersion'] = 2;

    await _expectFailure(
      service.discover(origin),
      ServerDiscoveryFailure.unsupportedProtocol,
    );
  });

  test('rejects a server that requires a newer client', () async {
    adapter.document = _validDocument()..['minimumClientVersion'] = '0.2.0';

    await _expectFailure(
      service.discover(origin),
      ServerDiscoveryFailure.clientUpdateRequired,
    );
  });

  test('rejects a document with an undeclared capability', () async {
    final document = _validDocument();
    (document['capabilities'] as Map<String, dynamic>).remove('lyrics');
    adapter.document = document;

    await _expectFailure(
      service.discover(origin),
      ServerDiscoveryFailure.missingCapability,
    );
  });

  test(
    'rejects a server that cannot delete an account it can create',
    () async {
      final document = _validDocument();
      (document['capabilities'] as Map<String, dynamic>)['accountDeletion'] =
          false;
      adapter.document = document;

      await _expectFailure(
        service.discover(origin),
        ServerDiscoveryFailure.missingCapability,
      );
    },
  );

  test('rejects insecure or malformed policy URLs', () async {
    adapter.document = _validDocument()
      ..['privacyPolicyUrl'] = 'http://music.example.com/privacy';

    await _expectFailure(
      service.discover(origin),
      ServerDiscoveryFailure.invalidPolicyUrl,
    );
  });

  test('does not bypass an invalid server certificate', () async {
    adapter.error = DioException(
      requestOptions: RequestOptions(path: '/.well-known/follow'),
      type: DioExceptionType.connectionError,
      error: const HandshakeException('certificate verify failed'),
    );

    await _expectFailure(
      service.discover(origin),
      ServerDiscoveryFailure.certificateRejected,
    );
  });

  test('refuses a discovery redirect to another origin', () async {
    adapter.statusCode = 302;
    adapter.headers = {
      HttpHeaders.locationHeader: ['https://evil.example/.well-known/follow'],
    };

    await _expectFailure(
      service.discover(origin),
      ServerDiscoveryFailure.crossOriginRedirect,
    );
  });

  test('accepts UUID v7 instance identifiers', () async {
    adapter.document = _validDocument()
      ..['instanceId'] = '01958b3a-2b4c-7d8e-9f01-23456789abcd';

    final server = await service.discover(origin);
    expect(server.instanceId, '01958b3a-2b4c-7d8e-9f01-23456789abcd');
  });

  test('requires reconfirmation when the stored instance id changes', () async {
    adapter.document = _validDocument()
      ..['instanceId'] = 'ba6b887c-1673-41a7-af4c-97cfd49e2ad8';

    await _expectFailure(
      service.discover(
        origin,
        expectedInstanceId: '0d42c6af-0e45-4cd4-aef8-7ed602f191aa',
      ),
      ServerDiscoveryFailure.instanceChanged,
    );
  });
}

Future<void> _expectFailure(
  Future<Object?> future,
  ServerDiscoveryFailure failure,
) async {
  await expectLater(
    future,
    throwsA(
      isA<ServerDiscoveryException>().having(
        (error) => error.failure,
        'failure',
        failure,
      ),
    ),
  );
}

Map<String, dynamic> _validDocument() => {
  'instanceId': '0d42c6af-0e45-4cd4-aef8-7ed602f191aa',
  'instanceName': 'Family Music',
  'protocolVersion': 1,
  'minimumClientVersion': '0.1.0',
  'apiBasePath': '/api',
  'capabilities': <String, dynamic>{
    'invitations': true,
    'accountDeletion': true,
    'rangeStreaming': true,
    'lyrics': true,
    'offlineDownloads': true,
  },
  'privacyPolicyUrl': 'https://music.example.com/privacy',
  'termsUrl': 'https://music.example.com/terms',
  'supportUrl': 'https://music.example.com/support',
};

class _DiscoveryAdapter implements HttpClientAdapter {
  _DiscoveryAdapter(this.document);

  Map<String, dynamic> document;
  String? rawBody;
  DioException? error;
  int statusCode = 200;
  Map<String, List<String>> headers = {
    Headers.contentTypeHeader: [Headers.jsonContentType],
  };
  Uri? requestedUri;

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) async {
    requestedUri = options.uri;
    if (error case final failure?) throw failure;
    return ResponseBody.fromString(
      rawBody ?? jsonEncode(document),
      statusCode,
      headers: headers,
    );
  }

  @override
  void close({bool force = false}) {}
}
