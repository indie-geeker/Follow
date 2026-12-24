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
  static final _embeddedCandidatePattern = RegExp(
    r'(?:follow://join\?[^\s]+|https?://[^\s]+/invite/?#[^\s]+)',
    caseSensitive: false,
  );
  static const _maximumLinkLength = 2048;

  final ServerOriginPolicy _originPolicy;

  ServerInvitationLink parse(String input) {
    final raw = input.trim();
    if (raw.isEmpty || raw.length > _maximumLinkLength) {
      throw const InvitationLinkException('invalid_link');
    }

    if (RegExp(r'\s').hasMatch(raw)) {
      return _parseEmbeddedText(raw);
    }

    if (raw.codeUnits.any((unit) => unit > 0x7f || unit < 0x21)) {
      throw const InvitationLinkException('invalid_link');
    }

    final lower = raw.toLowerCase();
    if (lower.startsWith('follow://')) {
      return _parseDeepLink(raw);
    }
    if (lower.startsWith('https://') || lower.startsWith('http://')) {
      return _parseWebInvitationUrl(raw);
    }

    throw const InvitationLinkException('invalid_link');
  }

  ServerInvitationLink _parseEmbeddedText(String raw) {
    final matches = _embeddedCandidatePattern.allMatches(raw).toList();
    if (matches.isEmpty) {
      throw const InvitationLinkException('invalid_link');
    }

    ServerInvitationLink? resolved;
    for (final match in matches) {
      final candidate = match
          .group(0)!
          .replaceFirst(RegExp(r'[.,;:!?)\]>]+$'), '');
      if (candidate.codeUnits.any((unit) => unit > 0x7f || unit < 0x21)) {
        throw const InvitationLinkException('invalid_link');
      }
      final parsed = candidate.toLowerCase().startsWith('follow://')
          ? _parseDeepLink(candidate)
          : _parseWebInvitationUrl(candidate);
      if (resolved == null) {
        resolved = parsed;
      } else if (resolved.serverOrigin != parsed.serverOrigin ||
          resolved.token != parsed.token) {
        throw const InvitationLinkException('invalid_link');
      }
    }

    return resolved!;
  }

  ServerInvitationLink _parseDeepLink(String raw) {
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

    return _buildInvitation(
      serverValue: uri.queryParametersAll['server']!.single,
      token: uri.queryParametersAll['token']!.single,
    );
  }

  ServerInvitationLink _parseWebInvitationUrl(String raw) {
    late final Uri uri;
    try {
      uri = Uri.parse(raw);
    } on FormatException {
      throw const InvitationLinkException('invalid_link');
    }

    if ((uri.path != '/invite' && uri.path != '/invite/') ||
        uri.hasQuery ||
        uri.fragment.isEmpty ||
        uri.userInfo.isNotEmpty) {
      throw const InvitationLinkException('invalid_link');
    }

    late final Uri pageOrigin;
    try {
      pageOrigin = _originPolicy.normalize(
        Uri(
          scheme: uri.scheme,
          host: uri.host,
          port: uri.hasPort ? uri.port : null,
        ).toString(),
      );
    } on FormatException {
      throw const InvitationLinkException('invalid_server');
    }

    final Map<String, List<String>> params;
    try {
      params = Uri(query: uri.fragment).queryParametersAll;
    } on FormatException {
      throw const InvitationLinkException('invalid_link');
    }

    if (params.length != 2 ||
        params.keys.any((key) => key != 'server' && key != 'token') ||
        params['server']?.length != 1 ||
        params['token']?.length != 1) {
      throw const InvitationLinkException('invalid_link');
    }

    final invitation = _buildInvitation(
      serverValue: params['server']!.single,
      token: params['token']!.single,
    );
    if (invitation.serverOrigin != pageOrigin) {
      throw const InvitationLinkException('invalid_server');
    }
    return invitation;
  }

  ServerInvitationLink _buildInvitation({
    required String serverValue,
    required String token,
  }) {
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
