// ignore_for_file: prefer_initializing_formals

import 'package:follow/data/models/server_invitation.dart';
import 'package:follow/data/services/server/server_origin_policy.dart';

class InvitationLinkException implements Exception {
  const InvitationLinkException(this.code);

  final String code;

  @override
  String toString() => 'InvitationLinkException($code)';
}

class InvitationLinkParser {
  InvitationLinkParser({
    ServerOriginPolicy originPolicy = const ServerOriginPolicy(isDebug: false),
  }) : _originPolicy = originPolicy;

  static final _tokenPattern = RegExp(r'^[A-Za-z0-9_-]{43}$');
  static const _maximumLinkLength = 2048;

  final ServerOriginPolicy _originPolicy;

  ServerInvitationLink parse(String input) {
    final raw = input.trim();
    if (raw.isEmpty ||
        raw.length > _maximumLinkLength ||
        raw.codeUnits.any((unit) => unit > 0x7f || unit < 0x21)) {
      throw const InvitationLinkException('invalid_link');
    }

    late final Uri uri;
    try {
      uri = Uri.parse(raw);
    } on FormatException {
      throw const InvitationLinkException('invalid_link');
    }
    if (uri.scheme != 'follow' ||
        uri.host != 'join' ||
        uri.hasPort ||
        uri.userInfo.isNotEmpty ||
        (uri.path.isNotEmpty && uri.path != '/') ||
        uri.fragment.isNotEmpty ||
        uri.queryParametersAll.length != 2 ||
        uri.queryParametersAll.keys.any(
          (key) => key != 'server' && key != 'token',
        ) ||
        uri.queryParametersAll['server']?.length != 1 ||
        uri.queryParametersAll['token']?.length != 1) {
      throw const InvitationLinkException('invalid_link');
    }

    final token = uri.queryParametersAll['token']!.single;
    final serverValue = uri.queryParametersAll['server']!.single;
    if (!_tokenPattern.hasMatch(token) || !_isAscii(serverValue)) {
      throw const InvitationLinkException('invalid_link');
    }

    try {
      final serverOrigin = _originPolicy.normalize(serverValue);
      return ServerInvitationLink(serverOrigin: serverOrigin, token: token);
    } on FormatException {
      throw const InvitationLinkException('invalid_server');
    }
  }
}

bool _isAscii(String value) => value.codeUnits.every((unit) => unit <= 0x7f);

String redactInvitationText(String value) {
  return value.replaceAllMapped(
    RegExp(r'([?&#]token=)[^&#\s]*', caseSensitive: false),
    (match) => '${match.group(1)}[redacted]',
  );
}
