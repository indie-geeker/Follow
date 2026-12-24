// ignore_for_file: prefer_initializing_formals

import 'dart:io';

import 'package:dio/dio.dart';
import 'package:follow/data/models/server_instance.dart';
import 'package:follow/data/services/server/server_origin_policy.dart';

enum ServerDiscoveryFailure {
  timeout,
  invalidDocument,
  unsupportedProtocol,
  clientUpdateRequired,
  missingCapability,
  invalidPolicyUrl,
  certificateRejected,
  crossOriginRedirect,
  instanceChanged,
  unavailable,
}

class ServerDiscoveryException implements Exception {
  const ServerDiscoveryException(this.failure, this.message);

  final ServerDiscoveryFailure failure;
  final String message;

  @override
  String toString() => 'ServerDiscoveryException($failure): $message';
}

class ServerDiscoveryService {
  ServerDiscoveryService({
    required Dio dio,
    required ServerOriginPolicy originPolicy,
    required this.clientVersion,
    required this.supportedProtocolVersion,
    this.timeout = const Duration(seconds: 10),
    DateTime Function()? now,
  }) : _dio = dio,
       _originPolicy = originPolicy,
       _now = now ?? DateTime.now;

  static const requiredCapabilities = {
    'invitations',
    'accountDeletion',
    'rangeStreaming',
    'lyrics',
    'offlineDownloads',
  };

  final Dio _dio;
  final ServerOriginPolicy _originPolicy;
  final String clientVersion;
  final int supportedProtocolVersion;
  final Duration timeout;
  final DateTime Function() _now;

  Future<ServerInstance> discover(
    String candidateOrigin, {
    String? expectedInstanceId,
  }) async {
    final origin = _originPolicy.normalize(candidateOrigin);
    final discoveryUri = origin.replace(path: '/.well-known/follow');
    try {
      final response = await _dio.getUri<Object?>(
        discoveryUri,
        options: Options(
          sendTimeout: timeout,
          receiveTimeout: timeout,
          followRedirects: false,
          validateStatus: (status) =>
              status != null && status >= 200 && status < 400,
          headers: const {'Accept': 'application/json'},
        ),
      );

      if ((response.statusCode ?? 0) >= 300) {
        final location = response.headers.value(HttpHeaders.locationHeader);
        final redirect = location == null
            ? null
            : discoveryUri.resolve(location);
        if (redirect != null && !_hasSameOrigin(origin, redirect)) {
          throw const ServerDiscoveryException(
            ServerDiscoveryFailure.crossOriginRedirect,
            'Discovery redirected to another origin.',
          );
        }
        throw const ServerDiscoveryException(
          ServerDiscoveryFailure.invalidDocument,
          'Discovery redirects are not accepted.',
        );
      }

      final document = response.data;
      if (document is! Map<String, dynamic>) {
        throw const ServerDiscoveryException(
          ServerDiscoveryFailure.invalidDocument,
          'Discovery response must be a JSON object.',
        );
      }
      return _parse(origin, document, expectedInstanceId);
    } on ServerDiscoveryException {
      rethrow;
    } on DioException catch (error) {
      if (error.type == DioExceptionType.sendTimeout ||
          error.type == DioExceptionType.receiveTimeout ||
          error.type == DioExceptionType.connectionTimeout) {
        throw const ServerDiscoveryException(
          ServerDiscoveryFailure.timeout,
          'Server discovery timed out.',
        );
      }
      if (error.error is HandshakeException) {
        throw const ServerDiscoveryException(
          ServerDiscoveryFailure.certificateRejected,
          'The server certificate was rejected.',
        );
      }
      if (error.error is FormatException) {
        throw const ServerDiscoveryException(
          ServerDiscoveryFailure.invalidDocument,
          'Discovery response contains invalid JSON.',
        );
      }
      throw const ServerDiscoveryException(
        ServerDiscoveryFailure.unavailable,
        'The server could not be reached.',
      );
    } on FormatException catch (error) {
      throw ServerDiscoveryException(
        ServerDiscoveryFailure.invalidDocument,
        error.message,
      );
    }
  }

  ServerInstance _parse(
    Uri origin,
    Map<String, dynamic> document,
    String? expectedInstanceId,
  ) {
    final instanceId = _requiredString(document, 'instanceId');
    if (!_guidPattern.hasMatch(instanceId) || _isEmptyGuid(instanceId)) {
      throw const ServerDiscoveryException(
        ServerDiscoveryFailure.invalidDocument,
        'The instance id is invalid.',
      );
    }
    if (expectedInstanceId != null && instanceId != expectedInstanceId) {
      throw const ServerDiscoveryException(
        ServerDiscoveryFailure.instanceChanged,
        'The server identity changed.',
      );
    }

    final protocolVersion = document['protocolVersion'];
    if (protocolVersion is! int ||
        protocolVersion != supportedProtocolVersion) {
      throw const ServerDiscoveryException(
        ServerDiscoveryFailure.unsupportedProtocol,
        'The server protocol is not supported.',
      );
    }
    final minimumClientVersion = _requiredString(
      document,
      'minimumClientVersion',
    );
    if (_compareVersions(clientVersion, minimumClientVersion) < 0) {
      throw const ServerDiscoveryException(
        ServerDiscoveryFailure.clientUpdateRequired,
        'This server requires a newer Follow client.',
      );
    }

    final rawCapabilities = document['capabilities'];
    if (rawCapabilities is! Map<String, dynamic> ||
        requiredCapabilities.any((key) => rawCapabilities[key] is! bool)) {
      throw const ServerDiscoveryException(
        ServerDiscoveryFailure.missingCapability,
        'The server does not declare all required capabilities.',
      );
    }
    final capabilities = {
      for (final key in requiredCapabilities) key: rawCapabilities[key] as bool,
    };
    if (capabilities['accountDeletion'] != true) {
      throw const ServerDiscoveryException(
        ServerDiscoveryFailure.missingCapability,
        'The server must support in-app account deletion.',
      );
    }

    final apiBasePath = _requiredString(document, 'apiBasePath');
    if (!_isValidApiBasePath(apiBasePath)) {
      throw const ServerDiscoveryException(
        ServerDiscoveryFailure.invalidDocument,
        'The API base path is invalid.',
      );
    }

    late final Uri privacyPolicyUrl;
    late final Uri termsUrl;
    late final Uri supportUrl;
    try {
      privacyPolicyUrl = _originPolicy.normalizePublicUrl(
        _requiredString(document, 'privacyPolicyUrl'),
      );
      termsUrl = _originPolicy.normalizePublicUrl(
        _requiredString(document, 'termsUrl'),
      );
      supportUrl = _originPolicy.normalizePublicUrl(
        _requiredString(document, 'supportUrl'),
      );
    } on FormatException {
      throw const ServerDiscoveryException(
        ServerDiscoveryFailure.invalidPolicyUrl,
        'A server policy URL is invalid.',
      );
    }

    final name = _requiredString(document, 'instanceName').trim();
    if (name.isEmpty ||
        name.length > 80 ||
        name.contains(RegExp(r'[\x00-\x1f\x7f]'))) {
      throw const ServerDiscoveryException(
        ServerDiscoveryFailure.invalidDocument,
        'The instance name is invalid.',
      );
    }

    return ServerInstance(
      origin: origin,
      instanceId: instanceId,
      name: name,
      protocolVersion: protocolVersion,
      minimumClientVersion: minimumClientVersion,
      apiBasePath: apiBasePath,
      capabilities: capabilities,
      privacyPolicyUrl: privacyPolicyUrl,
      termsUrl: termsUrl,
      supportUrl: supportUrl,
      verifiedAt: _now().toUtc(),
    );
  }
}

final _guidPattern = RegExp(
  r'^[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[1-8][0-9a-fA-F]{3}-[89abAB][0-9a-fA-F]{3}-[0-9a-fA-F]{12}$',
);

bool _isEmptyGuid(String value) =>
    value == '00000000-0000-0000-0000-000000000000';

String _requiredString(Map<String, dynamic> document, String key) {
  final value = document[key];
  if (value is! String || value.isEmpty) {
    throw ServerDiscoveryException(
      ServerDiscoveryFailure.invalidDocument,
      '$key is missing.',
    );
  }
  return value;
}

bool _isValidApiBasePath(String value) {
  return value.startsWith('/') &&
      !value.startsWith('//') &&
      !value.endsWith('/') &&
      !value.contains(RegExp(r'[\\?#\s\x00-\x1f\x7f]')) &&
      !Uri.decodeFull(value)
          .split('/')
          .where((segment) => segment.isNotEmpty)
          .any((segment) => segment == '.' || segment == '..');
}

int _compareVersions(String left, String right) {
  List<int> parse(String value) {
    final core = value.split('-').first;
    final parts = core.split('.');
    if (parts.length != 3) throw const FormatException('Invalid version.');
    return parts.map(int.parse).toList(growable: false);
  }

  final leftParts = parse(left);
  final rightParts = parse(right);
  for (var index = 0; index < 3; index++) {
    final result = leftParts[index].compareTo(rightParts[index]);
    if (result != 0) return result;
  }
  return 0;
}

bool _hasSameOrigin(Uri left, Uri right) {
  int effectivePort(Uri uri) => uri.hasPort
      ? uri.port
      : uri.scheme == 'https'
      ? 443
      : 80;
  return left.scheme.toLowerCase() == right.scheme.toLowerCase() &&
      left.host.toLowerCase() == right.host.toLowerCase() &&
      effectivePort(left) == effectivePort(right);
}
