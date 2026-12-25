import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:follow/core/config/app_config.dart';
import 'package:follow/core/l10n/l10n.dart';
import 'package:follow/core/theme/follow_theme_tokens.dart';
import 'package:follow/core/theme/theme_provider.dart';
import 'package:follow/data/models/server_instance.dart';
import 'package:follow/data/providers/auth_provider.dart';
import 'package:follow/data/services/server/server_discovery_service.dart';
import 'package:follow/data/services/server/server_origin_policy.dart';
import 'package:follow/data/services/server/server_profile_store.dart';
import 'package:follow/shared/widgets/orbit/form_page.dart';
import 'package:follow/shared/widgets/orbit/pill_buttons.dart';
import 'package:follow/shared/widgets/orbit/tab_field.dart';
import 'package:shared_preferences/shared_preferences.dart';

ServerOriginPolicy _originPolicy() => ServerOriginPolicy(
  isDebug: kDebugMode,
  isAndroid: !kIsWeb && defaultTargetPlatform == TargetPlatform.android,
);

/// Verifies that an origin hosts a compatible Follow server.
final discoverServerProvider =
    Provider<Future<ServerInstance> Function(String origin)>(
      (ref) =>
          (origin) => ServerDiscoveryService(
            dio: Dio(),
            originPolicy: _originPolicy(),
            clientVersion: AppConfig.appVersion,
            supportedProtocolVersion: 1,
          ).discover(origin),
    );

/// What the current server said about itself, or null when that is not known.
final selectedServerProfileProvider =
    FutureProvider.autoDispose<ServerInstance?>((ref) async {
      try {
        final prefs =
            ref.watch(sharedPreferencesProvider) ??
            await SharedPreferences.getInstance();
        final policy = ServerOriginPolicy(
          isDebug: kDebugMode,
          isAndroid: !kIsWeb && defaultTargetPlatform == TargetPlatform.android,
        );
        final profile = await ServerProfileStore(
          prefs,
          originPolicy: policy,
        ).load();
        if (profile != null && profile.origin == AppConfig.apiBaseUri) {
          return profile;
        }
      } catch (_) {}
      return null;
    });

/// Lets the user point the app at another server, from login or settings.
///
/// Returns the verified server, or null when cancelled. The new address is
/// always verified before the current session is touched.
Future<ServerInstance?> showServerAddressDialog(BuildContext context) {
  if (usesFormPages(context)) {
    return openFormPage<ServerInstance>(
      context,
      (_) => const _ServerAddressDialog(asPage: true),
    );
  }
  return showDialog<ServerInstance>(
    context: context,
    barrierDismissible: false,
    builder: (_) => const _ServerAddressDialog(),
  );
}

class _ServerAddressDialog extends ConsumerStatefulWidget {
  const _ServerAddressDialog({this.asPage = false});

  /// Fills the screen, as on phones, instead of opening a dialog.
  final bool asPage;

  @override
  ConsumerState<_ServerAddressDialog> createState() =>
      _ServerAddressDialogState();
}

class _ServerAddressDialogState extends ConsumerState<_ServerAddressDialog> {
  final _controller = TextEditingController(text: AppConfig.apiBaseUrl);
  late final bool _signedIn;
  bool _busy = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    _signedIn = ref.read(authProvider) is AuthStateAuthenticated;
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    if (_busy) return;
    final l10n = AppLocalizations.of(context);
    var address = _controller.text.trim();
    if (address.isNotEmpty && !address.contains('://')) {
      address = 'https://$address';
    }
    final Uri origin;
    try {
      origin = AppConfig.validateServerOrigin(address);
    } on StateError {
      setState(() => _error = l10n.get('invalidServerAddress'));
      return;
    }

    setState(() {
      _busy = true;
      _error = null;
    });
    // Read before awaiting: signing out may replace the page under the dialog.
    final auth = ref.read(authProvider.notifier);
    try {
      final server = await ref.read(discoverServerProvider)(origin.toString());
      final prefs = await SharedPreferences.getInstance();
      await ServerProfileStore(
        prefs,
        originPolicy: _originPolicy(),
      ).save(server);
      await auth.changeServer(server.origin.toString(), signOut: _signedIn);
      if (!mounted) return;
      if (ModalRoute.of(context)?.isCurrent ?? false) {
        Navigator.of(context).pop(server);
      }
    } on ServerDiscoveryException {
      _fail(l10n.get('serverDiscoveryFailed'));
    } catch (_) {
      _fail(l10n.get('saveServerFailed'));
    }
  }

  void _fail(String message) {
    if (!mounted) return;
    setState(() {
      _busy = false;
      _error = message;
    });
  }

  Widget _buildPage(AppLocalizations l10n) {
    final tokens = context.followTokens;
    return FormPage(
      title: l10n.get('serverAddress'),
      hint: l10n.get('serverAddressHint'),
      busy: _busy,
      children: [
        TabField(
          label:
              ref.watch(selectedServerProfileProvider).value?.name ??
              AppConfig.apiBaseUri.host,
          semanticLabel: l10n.get('serverAddress'),
          controller: _controller,
          icon: Icons.dns_outlined,
          hintText: 'https://music.example.com',
          error: _error,
          readOnly: _busy,
          keyboardType: TextInputType.url,
          textInputAction: TextInputAction.done,
          onChanged: (_) {
            if (_error != null) setState(() => _error = null);
          },
          onSubmitted: (_) => _submit(),
        ),
        if (_signedIn)
          Padding(
            padding: const EdgeInsets.fromLTRB(4, 4, 4, 0),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Icon(
                  Icons.info_outline_rounded,
                  size: 22,
                  color: tokens.textSecondary,
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: Text(
                    l10n.get('switchServerSignOutNotice'),
                    style: Theme.of(context).textTheme.bodyLarge?.copyWith(
                      fontSize: 16,
                      height: 22 / 16,
                      color: tokens.textSecondary,
                    ),
                  ),
                ),
              ],
            ),
          ),
        const SizedBox(height: 24),
        MainPill(
          label: l10n.get('verifyAndConnect'),
          busy: _busy,
          onPressed: _submit,
        ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final tokens = context.followTokens;
    final textTheme = Theme.of(context).textTheme;
    if (widget.asPage) return _buildPage(l10n);
    return PopScope(
      canPop: !_busy,
      child: AlertDialog(
        title: Text(l10n.get('serverAddress')),
        content: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(l10n.get('serverAddressHint'), style: textTheme.bodyMedium),
              const SizedBox(height: 16),
              TextField(
                controller: _controller,
                enabled: !_busy,
                keyboardType: TextInputType.url,
                textInputAction: TextInputAction.done,
                autocorrect: false,
                enableSuggestions: false,
                onSubmitted: (_) => _submit(),
                decoration: InputDecoration(
                  prefixIcon: const Icon(Icons.dns_outlined),
                  hintText: 'https://music.example.com',
                  errorText: _error,
                  errorMaxLines: 3,
                ),
              ),
              if (_signedIn) ...[
                const SizedBox(height: 16),
                Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Icon(
                      Icons.info_outline_rounded,
                      size: 18,
                      color: tokens.warning,
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        l10n.get('switchServerSignOutNotice'),
                        style: textTheme.bodySmall,
                      ),
                    ),
                  ],
                ),
              ],
            ],
          ),
        ),
        actions: [
          TextButton(
            onPressed: _busy ? null : () => Navigator.of(context).pop(),
            child: Text(l10n.get('cancel')),
          ),
          FilledButton(
            onPressed: _busy ? null : _submit,
            child: _busy
                ? const SizedBox.square(
                    dimension: 18,
                    child: CircularProgressIndicator(strokeWidth: 2),
                  )
                : Text(l10n.get('verifyAndConnect')),
          ),
        ],
      ),
    );
  }
}
