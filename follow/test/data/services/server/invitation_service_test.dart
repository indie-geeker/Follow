import 'dart:convert';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:follow/data/models/server_instance.dart';
import 'package:follow/data/services/server/invitation_service.dart';

void main() {
  test(
    'inspection sends the secret only in the anonymous request body',
    () async {
      final adapter = _InvitationAdapter(
        responseData: {
          'id': 'invitation-id',
          'intendedEmail': 'family@example.com',
          'role': 'Member',
          'expiresAt': '2026-10-01T00:00:00.000Z',
        },
      );
      final dio = Dio(BaseOptions(baseUrl: 'https://music.example.com'))
        ..httpClientAdapter = adapter;
      final service = InvitationService(server: _server(), dio: dio);

      final inspection = await service.inspect('secret-token');

      expect(adapter.path, '/api/v1/auth/invitations/inspect');
      expect(adapter.uri.query, isEmpty);
      expect(adapter.data, {'token': 'secret-token'});
      expect(adapter.headers, isNot(containsPair('Authorization', anything)));
      expect(inspection.intendedEmail, 'family@example.com');
    },
  );

  test('accept sends account details and parses the scoped session', () async {
    final adapter = _InvitationAdapter(
      responseData: {
        'accessToken': 'access-token',
        'refreshToken': 'refresh-token',
        'sessionId': 'session-id',
        'expiresAt': '2026-10-01T00:00:00.000Z',
        'user': {
          'id': 'user-id',
          'username': 'family',
          'email': 'family@example.com',
          'role': 'Member',
        },
      },
    );
    final dio = Dio(BaseOptions(baseUrl: 'https://music.example.com'))
      ..httpClientAdapter = adapter;
    final service = InvitationService(server: _server(), dio: dio);

    final response = await service.accept(
      token: 'secret-token',
      username: 'family',
      email: 'family@example.com',
      password: 'correct horse battery staple',
      deviceName: 'Family iPhone',
    );

    expect(adapter.path, '/api/v1/auth/invitations/accept');
    expect(adapter.uri.query, isEmpty);
    expect(adapter.data, {
      'token': 'secret-token',
      'username': 'family',
      'email': 'family@example.com',
      'password': 'correct horse battery staple',
      'deviceName': 'Family iPhone',
    });
    expect(response.sessionId, 'session-id');
    expect(response.user.id, 'user-id');
  });
}

ServerInstance _server() => ServerInstance(
  origin: Uri.parse('https://music.example.com'),
  instanceId: '0d42c6af-0e45-4cd4-aef8-7ed602f191aa',
  name: 'Family Music',
  protocolVersion: 1,
  minimumClientVersion: '0.1.0',
  apiBasePath: '/api/v1',
  capabilities: const {
    'invitations': true,
    'accountDeletion': true,
    'rangeStreaming': true,
    'lyrics': true,
    'offlineDownloads': true,
  },
  privacyPolicyUrl: Uri.parse('https://music.example.com/privacy'),
  termsUrl: Uri.parse('https://music.example.com/terms'),
  supportUrl: Uri.parse('https://music.example.com/support'),
  verifiedAt: DateTime.utc(2026, 9, 4),
);

class _InvitationAdapter implements HttpClientAdapter {
  _InvitationAdapter({required this.responseData});

  final Map<String, dynamic> responseData;
  late Uri uri;
  Object? data;
  String? path;
  Map<String, dynamic>? headers;

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) async {
    uri = options.uri;
    data = options.data;
    path = options.path;
    headers = options.headers;
    return ResponseBody.fromString(
      jsonEncode({'code': 0, 'data': responseData}),
      200,
      headers: {
        Headers.contentTypeHeader: [Headers.jsonContentType],
      },
    );
  }

  @override
  void close({bool force = false}) {}
}
