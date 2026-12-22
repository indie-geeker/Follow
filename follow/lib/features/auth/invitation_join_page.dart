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
import 'package:follow/features/onboarding/invitation_scanner_page.dart';
import 'package:follow/shared/widgets/surfaces/aurora_background.dart';
import 'package:follow/shared/widgets/surfaces/glass_panel.dart';

typedef DiscoverServer =
    Future<ServerInstance> Function(Uri origin, {required bool allowDebugHttp});
typedef CreateInvitationService = InvitationService Function(
  ServerInstance server,
);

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

  Future<void> _scanQr() async {
    final scanned = await Navigator.of(context).push<String>(
      MaterialPageRoute(builder: (_) => const InvitationScannerPage()),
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
        throw const FormatException('该服务器未启用邀请加入功能');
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
      setState(() => _error = _mapLinkError(error));
    } on ServerDiscoveryException catch (error) {
      if (!mounted) return;
      setState(() => _error = _mapDiscoveryError(error));
    } on DioException catch (error) {
      if (!mounted) return;
      setState(() => _error = _mapInvitationApiError(error));
    } on FormatException catch (error) {
      if (!mounted) return;
      setState(() => _error = error.message);
    } on Object {
      if (!mounted) return;
      setState(() => _error = '无法验证邀请，请检查链接和网络连接后重试。');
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
    if (!_accountFormKey.currentState!.validate()) return;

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
      await ref
          .read(authProvider.notifier)
          .completeInvitationSignIn(
            serverOrigin: server.origin.toString(),
            authResponse: response,
          );
      if (mounted) {
        Navigator.of(context).pop(true);
      }
    } on DioException catch (error) {
      if (!mounted) return;
      setState(() => _error = _mapInvitationApiError(error));
    } on Object {
      if (!mounted) return;
      setState(() => _error = '创建账号失败，请重试。');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  String _mapLinkError(InvitationLinkException error) {
    return switch (error.code) {
      'invalid_server' => '邀请中的服务器地址无效，必须为可信 HTTPS 源地址。',
      _ => '邀请链接格式无效，请粘贴完整的 follow://join 邀请链接。',
    };
  }

  String _mapDiscoveryError(ServerDiscoveryException error) {
    return switch (error.failure) {
      ServerDiscoveryFailure.timeout => '连接服务器超时，请检查网络或地址。',
      ServerDiscoveryFailure.unavailable => '无法连接到目标服务器，请检查网络或地址。',
      ServerDiscoveryFailure.invalidDocument => '该地址不是有效的 Follow 服务器。',
      ServerDiscoveryFailure.unsupportedProtocol => '服务器协议版本不受当前客户端支持。',
      ServerDiscoveryFailure.clientUpdateRequired => '需要更新 Follow 客户端才能连接该服务器。',
      ServerDiscoveryFailure.crossOriginRedirect => '服务器发生了不安全的重定向，已拒绝连接。',
      ServerDiscoveryFailure.certificateRejected => '服务器 TLS 证书不受信任，已拒绝连接。',
      ServerDiscoveryFailure.missingCapability => '服务器未启用所需的自托管能力。',
      ServerDiscoveryFailure.invalidPolicyUrl => '服务器公开元数据中的链接无效。',
      ServerDiscoveryFailure.instanceChanged => '服务器实例身份已变更，已拒绝连接。',
    };
  }

  String _mapInvitationApiError(DioException error) {
    final data = error.response?.data;
    final errorCode = data is Map ? data['errorCode'] : null;
    final message = data is Map ? data['message'] : null;
    return switch (errorCode) {
      'invitation_invalid' => '邀请链接无效，请向管理员确认。',
      'invitation_used' => '此邀请已被使用，每个邀请仅可使用一次。',
      'invitation_revoked' => '此邀请已被管理员撤销。',
      'invitation_expired' => '此邀请已过期，请向管理员索取新邀请。',
      'invitation_email_mismatch' => '输入的邮箱与邀请指定邮箱不一致。',
      'identity_conflict' => '用户名或邮箱已被占用，请更换后重试。',
      'account_details_invalid' => '用户名、邮箱或密码不符合要求（密码需 6–128 位且不含空白）。',
      _ when message is String && message.isNotEmpty => message,
      _ => '服务器未接受该邀请，请稍后重试。',
    };
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final tokens = context.followTokens;
    final server = _verifiedServer;
    final inspection = _inspection;

    return Scaffold(
      appBar: AppBar(
        title: Text(l10n.get('joinWithInvitation')),
        backgroundColor: Colors.transparent,
        elevation: 0,
      ),
      extendBodyBehindAppBar: true,
      body: AuroraBackground(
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
                        '粘贴管理员发送的邀请链接或扫描二维码，确认服务器信息后自行设置账号密码。',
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
                          hintText: 'follow://join?server=https://...&token=...',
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
                            color: tokens.surfaceElevated.withValues(alpha: 0.6),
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
                                '角色：${inspection.role == 'Admin' ? '管理员' : '普通成员'}',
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
                                validator: (v) {
                                  final value = v?.trim() ?? '';
                                  if (value.length < 3 || value.length > 32) {
                                    return l10n.get('usernameLengthError');
                                  }
                                  return null;
                                },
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
                                validator: (v) {
                                  if (v == null || !v.contains('@')) {
                                    return l10n.get('invalidEmailError');
                                  }
                                  return null;
                                },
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
                                      () => _obscurePassword =
                                          !_obscurePassword,
                                    ),
                                    icon: Icon(
                                      _obscurePassword
                                          ? Icons.visibility_off_outlined
                                          : Icons.visibility_outlined,
                                    ),
                                  ),
                                ),
                                validator: (v) {
                                  if (v == null || v.length < 6) {
                                    return l10n.get('passwordLengthError');
                                  }
                                  return null;
                                },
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
                                    : const Text('确认并加入服务器'),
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
