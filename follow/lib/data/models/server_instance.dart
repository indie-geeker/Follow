import 'dart:collection';

class ServerInstance {
  ServerInstance({
    required this.origin,
    required this.instanceId,
    required this.name,
    required this.protocolVersion,
    required this.minimumClientVersion,
    required this.apiBasePath,
    required Map<String, bool> capabilities,
    required this.privacyPolicyUrl,
    required this.termsUrl,
    required this.supportUrl,
    required this.verifiedAt,
  }) : capabilities = UnmodifiableMapView(Map.of(capabilities));

  final Uri origin;
  final String instanceId;
  final String name;
  final int protocolVersion;
  final String minimumClientVersion;
  final String apiBasePath;
  final Map<String, bool> capabilities;
  final Uri privacyPolicyUrl;
  final Uri termsUrl;
  final Uri supportUrl;
  final DateTime verifiedAt;

  Uri get apiBaseUri => origin.replace(path: apiBasePath);

  Map<String, dynamic> toJson() => {
    'origin': origin.toString(),
    'instanceId': instanceId,
    'name': name,
    'protocolVersion': protocolVersion,
    'minimumClientVersion': minimumClientVersion,
    'apiBasePath': apiBasePath,
    'capabilities': capabilities,
    'privacyPolicyUrl': privacyPolicyUrl.toString(),
    'termsUrl': termsUrl.toString(),
    'supportUrl': supportUrl.toString(),
    'verifiedAt': verifiedAt.toUtc().toIso8601String(),
  };

  factory ServerInstance.fromJson(Map<String, dynamic> json) {
    final capabilitiesValue = json['capabilities'];
    if (capabilitiesValue is! Map<String, dynamic>) {
      throw const FormatException('Server capabilities are invalid.');
    }
    final capabilities = <String, bool>{};
    for (final entry in capabilitiesValue.entries) {
      if (entry.value is! bool) {
        throw const FormatException('Server capabilities are invalid.');
      }
      capabilities[entry.key] = entry.value as bool;
    }

    final origin = Uri.tryParse(json['origin'] as String? ?? '');
    final privacy = Uri.tryParse(json['privacyPolicyUrl'] as String? ?? '');
    final terms = Uri.tryParse(json['termsUrl'] as String? ?? '');
    final support = Uri.tryParse(json['supportUrl'] as String? ?? '');
    final verifiedAt = DateTime.tryParse(json['verifiedAt'] as String? ?? '');
    final instanceId = json['instanceId'];
    final name = json['name'];
    final protocolVersion = json['protocolVersion'];
    final minimumClientVersion = json['minimumClientVersion'];
    final apiBasePath = json['apiBasePath'];
    if (origin == null ||
        privacy == null ||
        terms == null ||
        support == null ||
        verifiedAt == null ||
        instanceId is! String ||
        name is! String ||
        protocolVersion is! int ||
        minimumClientVersion is! String ||
        apiBasePath is! String) {
      throw const FormatException('Stored server profile is invalid.');
    }
    if (!_instanceIdPattern.hasMatch(instanceId) ||
        instanceId == '00000000-0000-0000-0000-000000000000' ||
        name.trim().isEmpty ||
        name.length > 80 ||
        protocolVersion < 1 ||
        !_semanticVersionPattern.hasMatch(minimumClientVersion) ||
        !_validApiBasePath(apiBasePath) ||
        _requiredCapabilities.any((key) => capabilities[key] is! bool)) {
      throw const FormatException('Stored server profile is invalid.');
    }

    return ServerInstance(
      origin: origin,
      instanceId: instanceId,
      name: name,
      protocolVersion: protocolVersion,
      minimumClientVersion: minimumClientVersion,
      apiBasePath: apiBasePath,
      capabilities: capabilities,
      privacyPolicyUrl: privacy,
      termsUrl: terms,
      supportUrl: support,
      verifiedAt: verifiedAt.toUtc(),
    );
  }
}

const _requiredCapabilities = {
  'invitations',
  'accountDeletion',
  'rangeStreaming',
  'lyrics',
  'offlineDownloads',
};

final _instanceIdPattern = RegExp(
  r'^[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[1-5][0-9a-fA-F]{3}-[89abAB][0-9a-fA-F]{3}-[0-9a-fA-F]{12}$',
);
final _semanticVersionPattern = RegExp(
  r'^[0-9]+\.[0-9]+\.[0-9]+(?:-[0-9A-Za-z]+(?:[.-][0-9A-Za-z]+)*)?$',
);

bool _validApiBasePath(String value) =>
    value.startsWith('/') &&
    !value.startsWith('//') &&
    !value.endsWith('/') &&
    !value.contains(RegExp(r'[\\?#\s\x00-\x1f\x7f]')) &&
    !Uri.decodeFull(value)
        .split('/')
        .where((segment) => segment.isNotEmpty)
        .any((segment) => segment == '.' || segment == '..');
