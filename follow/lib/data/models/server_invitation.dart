class ServerInvitationLink {
  const ServerInvitationLink({required this.serverOrigin, required this.token});

  final Uri serverOrigin;
  final String token;

  @override
  String toString() =>
      'ServerInvitationLink(serverOrigin: $serverOrigin, token=[redacted])';
}

class ServerInvitationInspection {
  const ServerInvitationInspection({
    required this.id,
    required this.role,
    required this.expiresAt,
    this.intendedEmail,
  });

  final String id;
  final String role;
  final String? intendedEmail;
  final DateTime expiresAt;

  factory ServerInvitationInspection.fromJson(Map<String, dynamic> json) {
    return ServerInvitationInspection(
      id: json['id'] as String,
      role: json['role'] as String,
      intendedEmail: json['intendedEmail'] as String?,
      expiresAt: DateTime.parse(json['expiresAt'] as String).toUtc(),
    );
  }
}
