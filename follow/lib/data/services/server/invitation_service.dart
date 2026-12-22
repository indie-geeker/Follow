import 'package:dio/dio.dart';
import 'package:follow/core/config/app_config.dart';
import 'package:follow/data/models/server_instance.dart';
import 'package:follow/data/models/server_invitation.dart';
import 'package:follow/data/models/user.dart';
import 'package:follow/data/services/api/api_client.dart';

class InvitationService {
  InvitationService({required ServerInstance server, Dio? dio})
    : _server = server,
      _dio = dio ?? _createClient(server);

  final ServerInstance _server;
  final Dio _dio;

  Future<ServerInvitationInspection> inspect(String token) async {
    final response = await _dio.post<Object?>(
      '${_server.apiBasePath}/auth/invitations/inspect',
      data: {'token': token},
    );
    return ServerInvitationInspection.fromJson(_data(response.data));
  }

  Future<AuthResponse> accept({
    required String token,
    required String username,
    required String email,
    required String password,
    required String deviceName,
  }) async {
    final response = await _dio.post<Object?>(
      '${_server.apiBasePath}/auth/invitations/accept',
      data: {
        'token': token,
        'username': username,
        'email': email,
        'password': password,
        'deviceName': deviceName,
      },
    );
    return AuthResponse.fromJson(_data(response.data));
  }

  static Dio _createClient(ServerInstance server) {
    final dio = Dio(
      BaseOptions(
        baseUrl: server.origin.toString(),
        connectTimeout: AppConfig.apiTimeout,
        sendTimeout: AppConfig.apiTimeout,
        receiveTimeout: AppConfig.apiTimeout,
        followRedirects: false,
        validateStatus: (status) =>
            status != null && status >= 200 && status < 300,
        headers: const {
          'Content-Type': 'application/json',
          'Accept': 'application/json',
        },
      ),
    );
    dio.interceptors.add(SameOriginRequestInterceptor(server.origin));
    return dio;
  }
}

Map<String, dynamic> _data(Object? body) {
  if (body is! Map<String, dynamic> ||
      body['code'] != 0 ||
      body['data'] is! Map<String, dynamic>) {
    throw const FormatException('Invalid invitation response.');
  }
  return body['data'] as Map<String, dynamic>;
}
