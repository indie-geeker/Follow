import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:follow/core/config/app_config.dart';
import 'package:follow/core/l10n/l10n.dart';
import 'package:follow/core/theme/follow_theme_tokens.dart';
import 'package:follow/data/models/server_instance.dart';
import 'package:follow/data/models/server_invitation.dart';
import 'package:follow/data/providers/auth_provider.dart';
import 'package:follow/data/services/auth/client_device.dart';
import 'package:follow/data/services/server/invitation_link_parser.dart';
import 'package:follow/data/services/server/invitation_service.dart';
import 'package:follow/data/services/server/server_discovery_service.dart';
import 'package:follow/data/services/server/server_origin_policy.dart';
import 'package:follow/data/services/server/server_profile_store.dart';
import 'package:follow/features/auth/invitation_steps.dart';
import 'package:follow/features/onboarding/invitation_scanner_page.dart';
import 'package:follow/shared/widgets/orbit/form_page.dart';
import 'package:follow/shared/widgets/surfaces/aurora_background.dart';
import 'package:follow/shared/widgets/surfaces/glass_panel.dart';
import 'package:shared_preferences/shared_preferences.dart';

typedef DiscoverServer =
    Future<ServerInstance> Function(Uri origin, {required bool allowDebugHttp});
typedef CreateInvitationService =
    InvitationService Function(ServerInstance server);

class InvitationJoinPage extends ConsumerStatefulWidget {
  const InvitationJoinPage({
    this.initialLink,
    this.discoverServer,
    this.createInvitationService,
    super.key,
  });

  final String? initialLink;
  final DiscoverServer? discoverServer;
  final CreateInvitationService? createInvitationService;

  @override
  ConsumerState<InvitationJoinPage> createState() => _InvitationJoinPageState();
}

class _InvitationJoinPageState extends ConsumerState<InvitationJoinPage> {
  final _linkController = TextEditingController();
  final _usernameController = TextEditingController();
  final _emailController = TextEditingController();
  final _passwordController = TextEditingController();
  final _accountFormKey = GlobalKey<FormState>();

  ServerInvitationLink? _parsedLink;
  ServerInstance? _verifiedServer;
  ServerInvitationInspection? _inspection;
  bool _busy = false;
  bool _obscurePassword = true;
  String? _error;

  /// How often the phone pages had something to point out.
  int _mistakes = 0;

  bool get _supportsQrScan =>
      !kIsWeb &&
      (defaultTargetPlatform == TargetPlatform.iOS ||
          defaultTargetPlatform == TargetPlatform.android);

  @override
  void initState() {
    super.initState();
    final initial = widget.initialLink?.trim();
    if (initial != null && initial.isNotEmpty) {
      _linkController.text = initial;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _verifyLink();
      });
    }
  }

  @override
  void dispose() {
    _linkController.dispose();
    _usernameController.dispose();
    _emailController.dispose();
    _passwordController.dispose();
    super.dispose();
  }

  void _showError(String error) => setState(() {
    _error = error;
    _mistakes++;
  });

  void _clearError() {
    if (_error != null) setState(() => _error = null);
  }

  /// From the account back to the link.
  void _backToLink() => setState(() {
    _verifiedServer = null;
    _inspection = null;
    _error = null;
  });

  Future<void> _scanQr() async {
    final scanned = await Navigator.of(context).push<String>(
      MaterialPageRoute(
        builder: (_) => InvitationScannerPage(
          onFound: (link) async {
            if (!mounted) return;
            _linkController.text = link;
            await _verifyLink();
          },
        ),
      ),
    );
    if (!mounted || scanned == null || scanned.trim().isEmpty) return;
    _linkController.text = scanned.trim();
    await _verifyLink();
  }

  Future<void> _verifyLink() async {
    if (_busy) return;
    setState(() {
      _busy = true;
      _error = null;
      _verifiedServer = null;
      _inspection = null;
    });

    try {
      final originPolicy = ServerOriginPolicy(
        isDebug: kDebugMode,
        isAndroid: !kIsWeb && defaultTargetPlatform == TargetPlatform.android,
      );
      final parsed = InvitationLinkParser(
        originPolicy: originPolicy,
      ).parse(_linkController.text);
      final discover =
          widget.discoverServer ??
          (Uri origin, {required bool allowDebugHttp}) =>
              ServerDiscoveryService(
                dio: Dio(),
                originPolicy: originPolicy,
                clientVersion: AppConfig.appVersion,
                supportedProtocolVersion: 1,
              ).discover(origin.toString());
      final server = await discover(
        parsed.serverOrigin,
        allowDebugHttp: kDebugMode,
      );
      if (server.capabilities['invitations'] != true) {
        if (!mounted) return;
        throw FormatException(
          AppLocalizations.of(context).get('invitationServerDisabled'),
        );
      }
      final invitationService =
          widget.createInvitationService?.call(server) ??
          InvitationService(server: server);
      final inspection = await invitationService.inspect(parsed.token);
      if (!mounted) return;
      setState(() {
        _parsedLink = parsed;
        _verifiedServer = server;
        _inspection = inspection;
        if (inspection.intendedEmail != null) {
          _emailController.text = inspection.intendedEmail!;
        }
      });
    } on InvitationLinkException catch (error) {
      if (!mounted) return;
      final l10n = AppLocalizations.of(context);
      _showError(_mapLinkError(l10n, error));
    } on ServerDiscoveryException catch (error) {
      if (!mounted) return;
      final l10n = AppLocalizations.of(context);
      _showError(_mapDiscoveryError(l10n, error));
    } on DioException catch (error) {
      if (!mounted) return;
      final l10n = AppLocalizations.of(context);
      _showError(_mapInvitationApiError(l10n, error));
    } on FormatException catch (error) {
      if (!mounted) return;
      _showError(error.message);
    } on Object {
      if (!mounted) return;
      final l10n = AppLocalizations.of(context);
      _showError(l10n.get('invitationVerifyFailed'));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _acceptInvitation() async {
    if (_busy) return;
    final parsed = _parsedLink;
    final server = _verifiedServer;
    final inspection = _inspection;
    if (parsed == null || server == null || inspection == null) return;
    if (!_accountFormKey.currentState!.validate()) {
      setState(() => _mistakes++);
      return;
    }

    setState(() {
      _busy = true;
      _error = null;
    });

    try {
      final invitationService =
          widget.createInvitationService?.call(server) ??
          InvitationService(server: server);
      final response = await invitationService.accept(
        token: parsed.token,
        username: _usernameController.text.trim(),
        email: (inspection.intendedEmail ?? _emailController.text).trim(),
        password: _passwordController.text,
        deviceName: clientDeviceName(),
      );
      try {
        final prefs = await SharedPreferences.getInstance();
        final originPolicy = ServerOriginPolicy(
          isDebug: kDebugMode,
          isAndroid: !kIsWeb && defaultTargetPlatform == TargetPlatform.android,
        );
        await ServerProfileStore(
          prefs,
          originPolicy: originPolicy,
        ).save(server);
      } catch (_) {}
      await ref
          .read(authProvider.notifier)
          .completeInvitationSignIn(
            serverOrigin: server.origin.toString(),
            authResponse: response,
          );
      if (mounted && Navigator.of(context).canPop()) {
        Navigator.of(context).pop(true);
      }
    } on DioException catch (error) {
      if (!mounted) return;
      final l10n = AppLocalizations.of(context);
      _showError(_mapInvitationApiError(l10n, error));
    } on Object {
      if (!mounted) return;
      final l10n = AppLocalizations.of(context);
      _showError(l10n.get('invitationCreateAccountFailed'));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  String _mapLinkError(AppLocalizations l10n, InvitationLinkException error) {
    return switch (error.code) {
      'invalid_server' => l10n.get('invitationInvalidServer'),
      _ => l10n.get('invitationInvalidLink'),
    };
  }

  String _mapDiscoveryError(
    AppLocalizations l10n,
    ServerDiscoveryException error,
  ) {
    return switch (error.failure) {
      ServerDiscoveryFailure.timeout => l10n.get('discoveryTimeout'),
      ServerDiscoveryFailure.unavailable => l10n.get('discoveryUnavailable'),
      ServerDiscoveryFailure.invalidDocument => l10n.get(
        'discoveryInvalidDocument',
      ),
      ServerDiscoveryFailure.unsupportedProtocol => l10n.get(
        'discoveryUnsupportedProtocol',
      ),
      ServerDiscoveryFailure.clientUpdateRequired => l10n.get(
        'discoveryClientUpdateRequired',
      ),
      ServerDiscoveryFailure.crossOriginRedirect => l10n.get(
        'discoveryCrossOriginRedirect',
      ),
      ServerDiscoveryFailure.certificateRejected => l10n.get(
        'discoveryCertificateRejected',
      ),
      ServerDiscoveryFailure.missingCapability => l10n.get(
        'discoveryMissingCapability',
      ),
      ServerDiscoveryFailure.invalidPolicyUrl => l10n.get(
        'discoveryInvalidPolicyUrl',
      ),
      ServerDiscoveryFailure.instanceChanged => l10n.get(
        'discoveryInstanceChanged',
      ),
    };
  }

  String _mapInvitationApiError(AppLocalizations l10n, DioException error) {
    final data = error.response?.data;
    final errorCode = data is Map ? data['errorCode'] : null;
    final message = data is Map ? data['message'] : null;
    return switch (errorCode) {
      'invitation_invalid' => l10n.get('invitationApiInvalid'),
      'invitation_used' => l10n.get('invitationApiUsed'),
      'invitation_revoked' => l10n.get('invitationApiRevoked'),
      'invitation_expired' => l10n.get('invitationApiExpired'),
      'invitation_email_mismatch' => l10n.get('invitationApiEmailMismatch'),
      'identity_conflict' => l10n.get('invitationApiIdentityConflict'),
      'account_details_invalid' => l10n.get('invitationApiDetailsInvalid'),
      _ when message is String && message.isNotEmpty => message,
      _ => l10n.get('invitationApiRejected'),
    };
  }

  String? _checkUsername(String? value) {
    final length = value?.trim().length ?? 0;
    return length < 3 || length > 32
        ? AppLocalizations.of(context).get('usernameLengthError')
        : null;
  }

  String? _checkEmail(String? value) => value == null || !value.contains('@')
      ? AppLocalizations.of(context).get('invalidEmailError')
      : null;

  String? _checkPassword(String? value) {
    final l10n = AppLocalizations.of(context);
    if (value == null || value.length < 6 || value.length > 128) {
      return l10n.get('passwordLengthError');
    }
    return RegExp(r'\s').hasMatch(value)
        ? l10n.get('passwordWhitespaceError')
        : null;
  }

  String _roleText(AppLocalizations l10n, String role) =>
      l10n.get(role == 'Admin' ? 'roleAdmin' : 'roleMember');

  Widget _buildPhone(AppLocalizations l10n) {
    final server = _verifiedServer;
    final inspection = _inspection;
    if (server == null || inspection == null) {
      return InvitationLinkStep(
        controller: _linkController,
        error: _error,
        mistakes: _mistakes,
        busy: _busy,
        onChanged: _clearError,
        onVerify: _verifyLink,
        onScan: _supportsQrScan ? _scanQr : null,
      );
    }
    return InvitationAccountStep(
      formKey: _accountFormKey,
      serverName: server.name,
      serverDetails: '${server.origin} · ${_roleText(l10n, inspection.role)}',
      username: _usernameController,
      email: _emailController,
      password: _passwordController,
      checkUsername: _checkUsername,
      checkEmail: _checkEmail,
      checkPassword: _checkPassword,
      emailFixed: inspection.intendedEmail != null,
      obscurePassword: _obscurePassword,
      onToggleObscured: () =>
          setState(() => _obscurePassword = !_obscurePassword),
      error: _error,
      mistakes: _mistakes,
      busy: _busy,
      onChanged: _clearError,
      onBack: _backToLink,
      onJoin: _acceptInvitation,
    );
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final tokens = context.followTokens;
    final server = _verifiedServer;
    final inspection = _inspection;

    if (usesFormPages(context)) return _buildPhone(l10n);
    return Scaffold(
      appBar: AppBar(
        title: Text(l10n.get('joinWithInvitation')),
        backgroundColor: Colors.transparent,
        elevation: 0,
      ),
      extendBodyBehindAppBar: true,
      resizeToAvoidBottomInset: false,
      body: AuroraBackground(
        avoidKeyboard: true,
        child: SafeArea(
          child: Center(
            child: SingleChildScrollView(
              padding: const EdgeInsets.all(24),
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 460),
                child: GlassPanel(
                  padding: const EdgeInsets.all(28),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Text(
                        l10n.get('joinWithInvitation'),
                        style: Theme.of(context).textTheme.headlineSmall
                            ?.copyWith(
                              fontWeight: FontWeight.w700,
                              color: tokens.textPrimary,
                            ),
                      ),
                      const SizedBox(height: 8),
                      Text(
                        l10n.get('invitationJoinIntro'),
                        style: TextStyle(
                          color: tokens.textSecondary,
                          fontSize: 13,
                        ),
                      ),
                      const SizedBox(height: 20),
                      TextField(
                        key: const ValueKey('invitation-link-input'),
                        controller: _linkController,
                        enabled: !_busy,
                        minLines: 2,
                        maxLines: 4,
                        autocorrect: false,
                        decoration: InputDecoration(
                          labelText: l10n.get('pasteInvitationLink'),
                          hintText:
                              'follow://join?server=https://...&token=...',
                          border: const OutlineInputBorder(),
                        ),
                      ),
                      const SizedBox(height: 12),
                      Row(
                        children: [
                          Expanded(
                            child: FilledButton(
                              key: const ValueKey('verify-invitation-button'),
                              onPressed: _busy ? null : _verifyLink,
                              child: _busy && inspection == null
                                  ? const SizedBox.square(
                                      dimension: 18,
                                      child: CircularProgressIndicator(
                                        strokeWidth: 2,
                                      ),
                                    )
                                  : Text(l10n.get('verifyInvitation')),
                            ),
                          ),
                          if (_supportsQrScan) ...[
                            const SizedBox(width: 12),
                            OutlinedButton.icon(
                              onPressed: _busy ? null : _scanQr,
                              icon: const Icon(Icons.qr_code_scanner_rounded),
                              label: Text(l10n.get('scanInvitationQr')),
                            ),
                          ],
                        ],
                      ),
                      if (_error case final error?) ...[
                        const SizedBox(height: 16),
                        Text(
                          error,
                          key: const ValueKey('invitation-error'),
                          style: TextStyle(
                            color: Theme.of(context).colorScheme.error,
                          ),
                        ),
                      ],
                      if (server != null && inspection != null) ...[
                        const SizedBox(height: 20),
                        Container(
                          padding: const EdgeInsets.all(14),
                          decoration: BoxDecoration(
                            color: tokens.surfaceElevated.withValues(
                              alpha: 0.6,
                            ),
                            borderRadius: BorderRadius.circular(12),
                            border: Border.all(
                              color: Theme.of(
                                context,
                              ).colorScheme.outlineVariant,
                            ),
                          ),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                server.name,
                                key: const ValueKey('verified-instance-name'),
                                style: TextStyle(
                                  fontWeight: FontWeight.w700,
                                  color: tokens.textPrimary,
                                  fontSize: 15,
                                ),
                              ),
                              const SizedBox(height: 4),
                              Text(
                                server.origin.toString(),
                                style: TextStyle(
                                  color: tokens.textSecondary,
                                  fontSize: 12,
                                ),
                              ),
                              const SizedBox(height: 6),
                              Text(
                                l10n.format('invitationRoleLabel', {
                                  'role': _roleText(l10n, inspection.role),
                                }),
                                style: TextStyle(
                                  color: tokens.textSecondary,
                                  fontSize: 12,
                                ),
                              ),
                            ],
                          ),
                        ),
                        const SizedBox(height: 16),
                        Form(
                          key: _accountFormKey,
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.stretch,
                            children: [
                              TextFormField(
                                key: const ValueKey('invitation-username'),
                                controller: _usernameController,
                                enabled: !_busy,
                                textInputAction: TextInputAction.next,
                                decoration: InputDecoration(
                                  labelText: l10n.get('username'),
                                  border: const OutlineInputBorder(),
                                ),
                                validator: _checkUsername,
                              ),
                              const SizedBox(height: 12),
                              TextFormField(
                                key: const ValueKey('invitation-email'),
                                controller: _emailController,
                                enabled:
                                    !_busy && inspection.intendedEmail == null,
                                keyboardType: TextInputType.emailAddress,
                                textInputAction: TextInputAction.next,
                                decoration: InputDecoration(
                                  labelText: l10n.get('email'),
                                  border: const OutlineInputBorder(),
                                ),
                                validator: _checkEmail,
                              ),
                              const SizedBox(height: 12),
                              TextFormField(
                                key: const ValueKey('invitation-password'),
                                controller: _passwordController,
                                enabled: !_busy,
                                obscureText: _obscurePassword,
                                decoration: InputDecoration(
                                  labelText: l10n.get('password'),
                                  border: const OutlineInputBorder(),
                                  suffixIcon: IconButton(
                                    onPressed: () => setState(
                                      () =>
                                          _obscurePassword = !_obscurePassword,
                                    ),
                                    icon: Icon(
                                      _obscurePassword
                                          ? Icons.visibility_off_outlined
                                          : Icons.visibility_outlined,
                                    ),
                                  ),
                                ),
                                validator: _checkPassword,
                              ),
                              const SizedBox(height: 16),
                              FilledButton(
                                key: const ValueKey('accept-invitation-button'),
                                onPressed: _busy ? null : _acceptInvitation,
                                child: _busy
                                    ? const SizedBox.square(
                                        dimension: 18,
                                        child: CircularProgressIndicator(
                                          strokeWidth: 2,
                                        ),
                                      )
                                    : Text(l10n.get('confirmAndJoinServer')),
                              ),
                            ],
                          ),
                        ),
                      ],
                    ],
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
