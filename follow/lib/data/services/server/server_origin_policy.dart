class ServerOriginPolicy {
  const ServerOriginPolicy({required this.isDebug, this.isAndroid = false});

  final bool isDebug;
  final bool isAndroid;

  Uri normalize(String value, {bool allowCertificateOverride = false}) {
    if (allowCertificateOverride) {
      throw const FormatException('Certificate overrides are not supported.');
    }
    final raw = value.trim();
    final uri = _parseAbsolute(raw);
    final hasOnlyOriginPath = uri.path.isEmpty || uri.path == '/';
    if (!hasOnlyOriginPath || uri.hasQuery || uri.hasFragment) {
      throw const FormatException('A server address must be an origin only.');
    }
    _validateTransport(uri);
    return Uri(
      scheme: uri.scheme.toLowerCase(),
      host: uri.host.toLowerCase(),
      port: uri.hasPort ? uri.port : null,
    );
  }

  Uri normalizePublicUrl(String value) {
    final raw = value.trim();
    final uri = _parseAbsolute(raw);
    if (uri.hasQuery || uri.hasFragment) {
      throw const FormatException(
        'Policy URLs must not contain a query or fragment.',
      );
    }
    _validateTransport(uri);
    return uri.replace(
      scheme: uri.scheme.toLowerCase(),
      host: uri.host.toLowerCase(),
    );
  }

  Uri _parseAbsolute(String raw) {
    if (raw.isEmpty ||
        raw.contains(RegExp(r'[\x00-\x20\x7f]')) ||
        raw.contains(r'\') ||
        raw.codeUnits.any((value) => value > 0x7f)) {
      throw const FormatException('Server URLs must contain valid ASCII.');
    }
    final uri = Uri.tryParse(raw);
    if (uri == null ||
        !uri.hasScheme ||
        uri.host.isEmpty ||
        uri.userInfo.isNotEmpty ||
        !_isValidHost(uri.host) ||
        uri.hasPort && (uri.port < 1 || uri.port > 65535)) {
      throw const FormatException('Server URL is invalid.');
    }
    return uri;
  }

  void _validateTransport(Uri uri) {
    final scheme = uri.scheme.toLowerCase();
    if (scheme == 'https') return;

    final localHost = isAndroid
        ? uri.host == '10.0.2.2'
        : uri.host == 'localhost' ||
              uri.host == '127.0.0.1' ||
              uri.host == '::1';
    if (!isDebug || scheme != 'http' || uri.port != 5050 || !localHost) {
      throw const FormatException(
        'Follow servers must use system-trusted HTTPS.',
      );
    }
  }
}

bool _isValidHost(String host) {
  if (host.contains(':')) {
    return RegExp(r'^[0-9a-fA-F:]+$').hasMatch(host) &&
        host.contains(RegExp(r'[0-9a-fA-F]'));
  }
  if (host.length > 253 || host.startsWith('.') || host.endsWith('.')) {
    return false;
  }
  final labels = host.split('.');
  return labels.every(
    (label) =>
        label.isNotEmpty &&
        label.length <= 63 &&
        !label.startsWith('-') &&
        !label.endsWith('-') &&
        RegExp(r'^[A-Za-z0-9-]+$').hasMatch(label),
  );
}
