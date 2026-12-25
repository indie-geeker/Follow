import 'dart:async';

import 'package:follow/core/network/audio_quality.dart';
import 'package:follow/data/providers/audio_quality_provider.dart';
import 'package:follow/shared/widgets/player/audio_quality_menu.dart';
import 'package:auto_route/auto_route.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:follow/core/cache/cache_settings_provider.dart';
import 'package:follow/core/cache/disk_cache.dart';
import 'package:follow/core/config/app_config.dart';
import 'package:follow/core/l10n/l10n.dart';
import 'package:follow/core/platform/download_locations.dart';
import 'package:follow/core/platform/platform_capabilities.dart';
import 'package:follow/core/theme/follow_theme_tokens.dart';
import 'package:follow/core/theme/theme_provider.dart';
import 'package:follow/core/utils/snackbar_helper.dart';
import 'package:follow/data/models/user.dart';
import 'package:follow/data/providers/audio_provider.dart';
import 'package:follow/data/providers/auth_provider.dart';
import 'package:follow/data/providers/api_provider.dart';
import 'package:follow/data/providers/connectivity_provider.dart';
import 'package:follow/data/providers/download_provider.dart';
import 'package:follow/data/services/auth/auth_repository.dart';
import 'package:follow/features/server/server_address_dialog.dart';
import 'package:follow/features/settings/change_password_dialog.dart';
import 'package:follow/features/settings/delete_account_dialog.dart';
import 'package:follow/features/settings/session_management_sheet.dart';
import 'package:follow/features/settings/settings_row.dart';
import 'package:follow/shared/widgets/orbit/folder.dart';
import 'package:follow/shared/widgets/orbit/form_page.dart';
import 'package:follow/shared/widgets/orbit/orbit_tab_page.dart';
import 'package:follow/shared/widgets/orbit/pill_buttons.dart';
import 'package:follow/shared/widgets/section_header.dart';
import 'package:follow/shared/widgets/surfaces/app_sheet.dart';
import 'package:follow/shared/widgets/surfaces/aurora_background.dart';

/// Overridable disk cache clearer.
final clearDiskCacheProvider = Provider<Future<void> Function()>(
  (ref) => ref.watch(diskCacheProvider).clear,
);

/// Overridable disk cache measurement, in bytes.
final diskCacheSizeProvider = Provider<Future<int> Function()>(
  (ref) => ref.watch(diskCacheProvider).sizeInBytes,
);

/// Folders the user can choose between on Android; empty elsewhere.
final downloadLocationsProvider =
    FutureProvider.autoDispose<List<DownloadLocation>>(
      (ref) => listDownloadLocations(),
    );

@RoutePage()
class SettingsPage extends ConsumerWidget {
  const SettingsPage({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    final themeMode = ref.watch(appThemeModeProvider);
    final locale = ref.watch(appLocaleProvider);
    final authState = ref.watch(authProvider);
    final user = ref.watch(currentUserProvider);
    final qualities = ref.watch(availableAudioQualitiesProvider).value;
    final streamQuality =
        ref.watch(streamingAudioQualityProvider).value ?? AudioQuality.original;
    final downloadQuality =
        ref.watch(downloadAudioQualityProvider).value ?? AudioQuality.original;
    final canBrowseDownloadFolder =
        !kIsWeb && supportsNativeFolderBrowsing(defaultTargetPlatform);

    final sections = <({String title, List<Widget> rows})>[
      // Appearance section
      (
        title: l10n.get('appearance'),
        rows: [
          _SettingsTile(
            icon: Icons.palette_outlined,
            title: l10n.theme,
            subtitle: _getThemeName(themeMode, l10n),
            onTap: () => _showThemeDialog(context, ref, themeMode, l10n),
          ),
          _SettingsTile(
            icon: Icons.language_rounded,
            title: l10n.language,
            subtitle: locale.languageCode == 'zh' ? '中文' : 'English',
            onTap: () => _showLanguageDialog(context, ref, locale),
          ),
        ],
      ),

      if (qualities != null && qualities.length > 1)
        (
          title: l10n.get('audioQuality'),
          rows: [
            _SettingsTile(
              icon: Icons.headphones_outlined,
              title: l10n.get('streamAudioQuality'),
              subtitle: audioQualityLabel(l10n, streamQuality),
              onTap: () => _selectAudioQuality(
                context,
                qualities,
                streamQuality,
                ref.read(streamingAudioQualityProvider.notifier),
                l10n.get('streamAudioQuality'),
                onSelected: (selected) => ref
                    .read(audioPlayerServiceProvider)
                    .switchAudioQuality(selected),
              ),
            ),
            if (!kIsWeb)
              _SettingsTile(
                icon: Icons.download_outlined,
                title: l10n.get('downloadAudioQuality'),
                subtitle: audioQualityLabel(l10n, downloadQuality),
                onTap: () => _selectAudioQuality(
                  context,
                  qualities,
                  downloadQuality,
                  ref.read(downloadAudioQualityProvider.notifier),
                  l10n.get('downloadAudioQuality'),
                ),
              ),
          ],
        ),

      // Storage section
      (
        title: l10n.get('storage'),
        rows: [
          if (canBrowseDownloadFolder)
            Consumer(
              builder: (context, ref, _) {
                final downloadPathAsync = ref.watch(downloadPathProvider);
                return _SettingsTile(
                  icon: Icons.folder_outlined,
                  title: l10n.get('downloadLocation'),
                  subtitle: downloadPathAsync.when(
                    data: (path) => _truncatePath(path, 30),
                    loading: () => '...',
                    error: (_, __) => l10n.get('loadFailed'),
                  ),
                  onTap: () => _showDownloadPathDialog(
                    context,
                    ref,
                    l10n,
                    downloadPathAsync.value,
                  ),
                );
              },
            )
          else
            const _DownloadLocationTile(),
          const _CacheTiles(),
        ],
      ),

      // Account section
      (
        title: l10n.get('account'),
        rows: [
          _SettingsTile(
            icon: Icons.dns_outlined,
            title: l10n.get('serverAddress'),
            subtitle: (() {
              final profile = ref.watch(selectedServerProfileProvider).value;
              return profile != null
                  ? '${profile.name} · ${AppConfig.apiBaseUrl}'
                  : AppConfig.apiBaseUrl;
            })(),
            onTap: () => _changeServer(context, ref, l10n),
          ),
          if (user != null) ...[
            _UserTile(user: user),
            _SettingsTile(
              icon: Icons.password_rounded,
              title: l10n.get('changePassword'),
              onTap: () => _changePassword(context, l10n),
            ),
            _SettingsTile(
              icon: Icons.devices_rounded,
              title: l10n.get('loginDevices'),
              subtitle: l10n.get('loginDevicesSubtitle'),
              onTap: () => _showSessions(context, ref),
            ),
            _SettingsTile(
              icon: Icons.logout_rounded,
              title: l10n.logout,
              isDestructive: true,
              // The normal way needs an answer from the server.
              onTap: () => ref.read(serverOfflineProvider)
                  ? _confirmOfflineLogout(context, ref, l10n)
                  : _confirmLogout(context, ref, l10n),
            ),
            _SettingsTile(
              icon: Icons.delete_forever_outlined,
              title: l10n.get('deleteAccount'),
              subtitle: l10n.get('deleteAccountSubtitle'),
              isDestructive: true,
              onTap: () => _showDeleteAccountDialog(context, ref, l10n),
            ),
          ] else if (authState is AuthStateError) ...[
            _SettingsTile(
              icon: Icons.refresh_rounded,
              title: l10n.get('retryConnection'),
              subtitle: authState.message,
              onTap: () => ref.read(authProvider.notifier).retryRestore(),
            ),
            _SettingsTile(
              icon: Icons.logout_rounded,
              title: l10n.get('logoutOrSwitchServer'),
              isDestructive: true,
              onTap: () => _confirmOfflineLogout(context, ref, l10n),
            ),
          ] else
            _SettingsTile(
              icon: Icons.login_rounded,
              title: l10n.login,
              onTap: () => context.router.pushPath('/login'),
            ),
        ],
      ),

      // About section
      (
        title: l10n.get('about'),
        rows: [
          _SettingsTile(
            icon: Icons.info_outline_rounded,
            title: l10n.get('version'),
            subtitle: AppConfig.appVersion,
            showArrow: false,
          ),
          if (ref.watch(selectedServerProfileProvider).value
              case final profile?) ...[
            _SettingsTile(
              icon: Icons.privacy_tip_outlined,
              title: l10n.get('privacyPolicy'),
              subtitle: profile.privacyPolicyUrl.toString(),
              onTap: () =>
                  _copyLink(context, profile.privacyPolicyUrl.toString(), l10n),
            ),
            _SettingsTile(
              icon: Icons.description_outlined,
              title: l10n.get('termsOfService'),
              subtitle: profile.termsUrl.toString(),
              onTap: () =>
                  _copyLink(context, profile.termsUrl.toString(), l10n),
            ),
            _SettingsTile(
              icon: Icons.support_agent_outlined,
              title: l10n.get('supportLink'),
              subtitle: profile.supportUrl.toString(),
              onTap: () =>
                  _copyLink(context, profile.supportUrl.toString(), l10n),
            ),
          ],
        ],
      ),
    ];

    if (usesFormPages(context)) return _SettingsFolders(sections: sections);
    return Scaffold(
      backgroundColor: context.followTokens.background,
      extendBodyBehindAppBar: true,
      body: AuroraBackground(
        child: SafeArea(
          child: SingleChildScrollView(
            padding: const EdgeInsets.only(bottom: 100),
            child: Center(
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 760),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    SectionHeader(
                      title: l10n.settings,
                      padding: const EdgeInsets.fromLTRB(20, 16, 20, 24),
                    ),
                    for (final (index, section) in sections.indexed) ...[
                      if (index > 0) const SizedBox(height: 16),
                      _SectionCard(
                        children: [
                          _SectionHeader(title: section.title),
                          ...section.rows,
                        ],
                      ),
                    ],
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  String _getThemeName(ThemeMode mode, AppLocalizations l10n) {
    switch (mode) {
      case ThemeMode.light:
        return l10n.get('light');
      case ThemeMode.dark:
        return l10n.get('dark');
      case ThemeMode.system:
        return l10n.get('system');
    }
  }

  String _truncatePath(String path, int maxLength) {
    if (path.length <= maxLength) return path;
    final separator = path.contains('\\') && !path.contains('/') ? '\\' : '/';
    final parts = path
        .split(RegExp(r'[/\\]'))
        .where((p) => p.isNotEmpty)
        .toList();
    if (parts.isEmpty) return path;
    String result = parts.last;
    for (int i = parts.length - 2; i >= 0; i--) {
      final candidate = parts.sublist(i).join(separator);
      if (candidate.length > maxLength) break;
      result = candidate;
    }
    return '...$separator$result';
  }

  void _showDownloadPathDialog(
    BuildContext context,
    WidgetRef ref,
    AppLocalizations l10n,
    String? currentPath,
  ) {
    if (kIsWeb || !supportsNativeFolderBrowsing(defaultTargetPlatform)) {
      return;
    }

    showAppSheet<void>(
      context,
      builder: (sheet) => AppSheet(
        title: l10n.get('downloadLocation'),
        subtitle: currentPath,
        children: [
          AppSheetOption(
            title: l10n.get('changeLocation'),
            icon: Icons.folder_open_rounded,
            onTap: () async {
              Navigator.pop(sheet);
              await ref
                  .read(downloadPathProvider.notifier)
                  .pickDownloadFolder();
            },
          ),
          AppSheetOption(
            title: l10n.get('openFolder'),
            icon: Icons.open_in_new_rounded,
            onTap: () async {
              Navigator.pop(sheet);
              final opened = await ref
                  .read(downloadPathProvider.notifier)
                  .openDownloadFolder();
              if (opened || !context.mounted) return;
              SnackBarHelper.showError(
                context,
                l10n.get('cannotOpenDownloadFolder'),
              );
            },
          ),
          AppSheetOption(
            title: l10n.get('resetToDefault'),
            icon: Icons.restore_rounded,
            onTap: () async {
              Navigator.pop(sheet);
              await ref.read(downloadPathProvider.notifier).resetToDefault();
            },
          ),
        ],
      ),
    );
  }

  Future<void> _showThemeDialog(
    BuildContext context,
    WidgetRef ref,
    ThemeMode current,
    AppLocalizations l10n,
  ) async {
    final notifier = ref.read(appThemeModeProvider.notifier);
    final selected = await showAppSheet<ThemeMode>(
      context,
      builder: (sheet) => AppSheet(
        title: l10n.theme,
        children: [
          for (final (mode, icon) in const [
            (ThemeMode.system, Icons.brightness_auto_rounded),
            (ThemeMode.light, Icons.light_mode_rounded),
            (ThemeMode.dark, Icons.dark_mode_rounded),
          ])
            AppSheetOption(
              title: _getThemeName(mode, l10n),
              icon: icon,
              selected: mode == current,
              onTap: () => Navigator.pop(sheet, mode),
            ),
        ],
      ),
    );
    if (selected != null) notifier.setThemeMode(selected);
  }

  Future<void> _showLanguageDialog(
    BuildContext context,
    WidgetRef ref,
    Locale current,
  ) async {
    final notifier = ref.read(appLocaleProvider.notifier);
    final selected = await showAppSheet<Locale>(
      context,
      builder: (sheet) => AppSheet(
        title: '语言 / Language',
        children: [
          for (final (locale, name) in const [
            (Locale('zh', 'CN'), '中文'),
            (Locale('en', 'US'), 'English'),
          ])
            AppSheetOption(
              title: name,
              icon: Icons.translate_rounded,
              selected: locale.languageCode == current.languageCode,
              onTap: () => Navigator.pop(sheet, locale),
            ),
        ],
      ),
    );
    if (selected != null) notifier.setLocale(selected);
  }

  Future<void> _changeServer(
    BuildContext context,
    WidgetRef ref,
    AppLocalizations l10n,
  ) async {
    final server = await showServerAddressDialog(context);
    if (server == null || !context.mounted) return;
    ref.invalidate(selectedServerProfileProvider);
    SnackBarHelper.showSuccess(context, l10n.get('serverUpdated'));
  }

  Future<void> _copyLink(
    BuildContext context,
    String url,
    AppLocalizations l10n,
  ) async {
    await Clipboard.setData(ClipboardData(text: url));
    if (!context.mounted) return;
    SnackBarHelper.showSuccess(context, l10n.get('copiedToClipboard'));
  }

  Future<void> _changePassword(
    BuildContext context,
    AppLocalizations l10n,
  ) async {
    final changed = await showChangePassword(context);
    if (changed && context.mounted) {
      SnackBarHelper.showSuccess(context, l10n.get('passwordChanged'));
    }
  }

  void _confirmLogout(
    BuildContext context,
    WidgetRef ref,
    AppLocalizations l10n,
  ) {
    if (usesFormPages(context)) {
      unawaited(_logoutFromSheet(context, ref, l10n));
      return;
    }
    var busy = false;
    showDialog(
      context: context,
      barrierDismissible: false,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setDialogState) => PopScope(
          canPop: !busy,
          child: AlertDialog(
            title: Text(l10n.get('confirmLogoutTitle')),
            content: Text(l10n.get('confirmLogoutContent')),
            actions: [
              TextButton(
                onPressed: busy ? null : () => Navigator.pop(ctx),
                child: Text(l10n.get('cancel')),
              ),
              TextButton(
                onPressed: busy
                    ? null
                    : () async {
                        setDialogState(() => busy = true);
                        final revoked = await ref
                            .read(authProvider.notifier)
                            .logout();
                        if (!ctx.mounted) return;
                        if (!revoked) {
                          setDialogState(() => busy = false);
                          if (context.mounted) {
                            ScaffoldMessenger.of(context).showSnackBar(
                              SnackBar(
                                content: Text(
                                  l10n.get('logoutServerUnconfirmed'),
                                ),
                              ),
                            );
                          }
                          return;
                        }
                        if (Navigator.of(ctx).canPop()) {
                          Navigator.pop(ctx);
                        }
                      },
                child: busy
                    ? const SizedBox.square(
                        dimension: 16,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      )
                    : Text(
                        l10n.get('logoutAction'),
                        style: TextStyle(color: context.followTokens.error),
                      ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Future<void> _logoutFromSheet(
    BuildContext context,
    WidgetRef ref,
    AppLocalizations l10n,
  ) async {
    var revoked = false;
    final auth = ref.read(authProvider.notifier);
    final confirmed = await confirmInSheet(
      context,
      title: l10n.get('confirmLogoutTitle'),
      text: l10n.get('confirmLogoutContent'),
      confirmLabel: l10n.get('logoutAction'),
      action: () async => revoked = await auth.logout(),
    );
    if (!confirmed || revoked || !context.mounted) return;
    SnackBarHelper.showInfo(context, l10n.get('logoutServerUnconfirmed'));
  }

  Future<void> _confirmOfflineLogout(
    BuildContext context,
    WidgetRef ref,
    AppLocalizations l10n,
  ) async {
    if (usesFormPages(context)) {
      final auth = ref.read(authProvider.notifier);
      final confirmed = await confirmInSheet(
        context,
        title: l10n.get('logoutOrSwitchServer'),
        text: l10n.get('logoutOfflineConfirmContent'),
        confirmLabel: l10n.get('logoutAction'),
      );
      if (confirmed) await auth.sessionExpired();
      return;
    }
    await showDialog<void>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(l10n.get('logoutOrSwitchServer')),
        content: Text(l10n.get('logoutOfflineConfirmContent')),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: Text(l10n.get('cancel')),
          ),
          TextButton(
            onPressed: () async {
              Navigator.pop(ctx);
              await ref.read(authProvider.notifier).sessionExpired();
            },
            child: Text(
              l10n.get('logoutAction'),
              style: TextStyle(color: context.followTokens.error),
            ),
          ),
        ],
      ),
    );
  }

  Future<void> _showDeleteAccountDialog(
    BuildContext context,
    WidgetRef ref,
    AppLocalizations l10n,
  ) async {
    AccountDeletionResult? deletionResult;
    final auth = ref.read(authProvider.notifier);
    final asPage = usesFormPages(context);
    Widget build(BuildContext _) => DeleteAccountDialog(
      asPage: asPage,
      onDelete: (password) async {
        deletionResult = await auth.deleteAccount(password);
      },
    );
    final deleted = asPage
        ? await openFormPage<bool>(context, build)
        : await showDialog<bool>(
            context: context,
            barrierDismissible: false,
            builder: build,
          );
    if (deleted == true && context.mounted) {
      if (deletionResult == AccountDeletionResult.localCleanupPending) {
        SnackBarHelper.showInfo(
          context,
          l10n.get('accountDeletedCleanupPending'),
        );
      } else {
        SnackBarHelper.showSuccess(context, l10n.get('accountDeleted'));
      }
    }
  }

  void _showSessions(BuildContext context, WidgetRef ref) {
    final api = ref.read(apiServiceProvider);
    final asPage = usesFormPages(context);
    Widget build(BuildContext sheetContext) => SessionManagementSheet(
      asPage: asPage,
      loadSessions: api.getSessions,
      onRevoke: (session) async {
        await api.revokeSession(session.id);
        if (session.isCurrent) {
          if (sheetContext.mounted && Navigator.of(sheetContext).canPop()) {
            Navigator.of(sheetContext).pop();
          }
          await ref.read(authProvider.notifier).sessionExpired();
        }
      },
      onLogoutAll: () async {
        await api.logoutAll();
        if (sheetContext.mounted && Navigator.of(sheetContext).canPop()) {
          Navigator.of(sheetContext).pop();
        }
        await ref.read(authProvider.notifier).sessionExpired();
      },
    );
    if (asPage) {
      openFormPage<void>(context, build);
      return;
    }
    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      showDragHandle: false,
      builder: build,
    );
  }
}

/// Settings on phones: one folder per section.
class _SettingsFolders extends StatelessWidget {
  const _SettingsFolders({required this.sections});

  final List<({String title, List<Widget> rows})> sections;

  @override
  Widget build(BuildContext context) {
    final tokens = context.followTokens;
    return Scaffold(
      backgroundColor: tokens.background,
      body: SafeArea(
        // The list runs on behind the dock.
        bottom: false,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            OrbitPageHeader(title: AppLocalizations.of(context).settings),
            Expanded(
              child: SingleChildScrollView(
                padding: EdgeInsets.fromLTRB(
                  16,
                  6,
                  16,
                  MediaQuery.paddingOf(context).bottom + 24,
                ),
                child: Column(
                  children: [
                    for (final section in sections)
                      Padding(
                        padding: const EdgeInsets.only(bottom: 22),
                        child: Folder(
                          tabPadding: const EdgeInsets.fromLTRB(18, 9, 18, 7),
                          tab: Semantics(
                            container: true,
                            header: true,
                            child: Text(
                              section.title,
                              style: Theme.of(context).textTheme.titleMedium
                                  ?.copyWith(
                                    fontSize: 17,
                                    height: 22 / 17,
                                    fontWeight: FontWeight.w500,
                                    color: tokens.textPrimary,
                                  ),
                            ),
                          ),
                          child: FolderCard(children: section.rows),
                        ),
                      ),
                  ],
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _SectionCard extends StatelessWidget {
  final List<Widget> children;

  const _SectionCard({required this.children});

  @override
  Widget build(BuildContext context) {
    return Card(
      margin: const EdgeInsets.symmetric(horizontal: 16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: children,
      ),
    );
  }
}

class _SectionHeader extends StatelessWidget {
  final String title;

  const _SectionHeader({required this.title});

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 16, 16, 8),
      child: Row(
        children: [
          Container(
            width: 4,
            height: 16,
            decoration: BoxDecoration(
              gradient: LinearGradient(
                begin: Alignment.topCenter,
                end: Alignment.bottomCenter,
                colors: [
                  context.followTokens.brandPrimary,
                  context.followTokens.brandSecondary,
                ],
              ),
              borderRadius: BorderRadius.circular(2),
            ),
          ),
          const SizedBox(width: 8),
          Text(
            title,
            style: TextStyle(
              fontSize: 14,
              fontWeight: FontWeight.w600,
              color: context.followTokens.brandPrimary,
            ),
          ),
        ],
      ),
    );
  }
}

class _SettingsTile extends StatelessWidget {
  final IconData icon;
  final String title;
  final String? subtitle;
  final VoidCallback? onTap;
  final bool isDestructive;
  final bool showArrow;

  const _SettingsTile({
    required this.icon,
    required this.title,
    this.subtitle,
    this.onTap,
    this.isDestructive = false,
    this.showArrow = true,
  });

  @override
  Widget build(BuildContext context) {
    final tokens = context.followTokens;
    final color = isDestructive ? tokens.error : tokens.textPrimary;

    if (usesFormPages(context)) {
      return SettingsRow(
        leading: Icon(icon),
        title: title,
        subtitle: subtitle,
        color: isDestructive ? alertColor(context) : null,
        showArrow: showArrow,
        onTap: onTap,
      );
    }
    return ListTile(
      contentPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 4),
      leading: AppIconBadge(
        icon: icon,
        color: isDestructive ? tokens.error : null,
      ),
      title: Text(
        title,
        style: TextStyle(color: color, fontWeight: FontWeight.w500),
      ),
      subtitle: subtitle != null
          ? Text(
              subtitle!,
              style: TextStyle(
                color: context.followTokens.textSecondary,
                fontSize: 13,
              ),
            )
          : null,
      trailing: showArrow && onTap != null
          ? Icon(
              Icons.chevron_right_rounded,
              color: context.followTokens.textSecondary,
            )
          : null,
      onTap: onTap,
    );
  }
}

class _UserTile extends StatelessWidget {
  final User user;

  const _UserTile({required this.user});

  @override
  Widget build(BuildContext context) {
    final trimmedUsername = user.username.trim();
    final initial = trimmedUsername.isNotEmpty
        ? trimmedUsername[0].toUpperCase()
        : '?';

    if (usesFormPages(context)) {
      final tokens = context.followTokens;
      return SettingsRow(
        leading: CircleAvatar(
          radius: 20,
          backgroundColor: tokens.brandPrimary,
          foregroundColor: tokens.onBrandPrimary,
          child: Text(
            initial,
            textScaler: TextScaler.noScaling,
            style: const TextStyle(fontSize: 20, fontWeight: FontWeight.w500),
          ),
        ),
        title: user.username,
        subtitle: user.email,
      );
    }
    return ListTile(
      contentPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
      leading: Container(
        decoration: BoxDecoration(
          shape: BoxShape.circle,
          gradient: LinearGradient(
            colors: [
              context.followTokens.brandPrimary,
              context.followTokens.brandSecondary,
            ],
          ),
          boxShadow: [
            BoxShadow(
              color: context.followTokens.brandPrimary.withValues(alpha: 0.3),
              blurRadius: 8,
            ),
          ],
        ),
        child: CircleAvatar(
          radius: 22,
          backgroundColor: Colors.transparent,
          child: Text(
            initial,
            style: TextStyle(
              color: context.followTokens.onBrandPrimary,
              fontWeight: FontWeight.bold,
              fontSize: 18,
            ),
          ),
        ),
      ),
      title: Text(
        user.username,
        style: TextStyle(
          color: context.followTokens.textPrimary,
          fontWeight: FontWeight.w600,
        ),
      ),
      subtitle: Text(
        user.email,
        style: TextStyle(
          color: context.followTokens.textSecondary,
          fontSize: 13,
        ),
      ),
    );
  }
}

Future<void> _selectAudioQuality(
  BuildContext context,
  List<AudioQuality> profiles,
  AudioQuality current,
  AudioQualityPreference preference,
  String title, {
  Future<bool> Function(AudioQuality selected)? onSelected,
}) async {
  final selected = await showAudioQualityPicker(
    context,
    title: title,
    profiles: profiles,
    current: current,
    asList: usesFormPages(context),
  );
  if (selected != null) {
    await preference.select(selected);
    if (onSelected != null && !await onSelected(selected) && context.mounted) {
      SnackBarHelper.showError(
        context,
        AppLocalizations.of(context).get('audioQualitySwitchFailed'),
      );
    }
  }
}

/// Chooses between the app's folders on phone storage and an SD card. Without
/// an alternative, as on iOS, it only states where downloads are kept.
class _DownloadLocationTile extends ConsumerWidget {
  const _DownloadLocationTile();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    final locations = ref.watch(downloadLocationsProvider).value ?? const [];
    if (locations.length < 2) {
      return _SettingsTile(
        icon: Icons.smartphone_rounded,
        title: l10n.get('downloadLocation'),
        subtitle: l10n.get('inAppStorage'),
        showArrow: false,
      );
    }

    final path = ref.watch(downloadPathProvider).value;
    final current = path == null
        ? null
        : locations.where((location) => location.contains(path)).firstOrNull;
    return _SettingsTile(
      icon: Icons.folder_outlined,
      title: l10n.get('downloadLocation'),
      subtitle: current == null ? path ?? '...' : _label(l10n, current.kind),
      onTap: () => _choose(context, ref, l10n, locations, current),
    );
  }

  String _label(AppLocalizations l10n, DownloadLocationKind kind) =>
      l10n.get(switch (kind) {
        DownloadLocationKind.appStorage => 'locationAppStorage',
        DownloadLocationKind.sharedStorage => 'locationSharedStorage',
        DownloadLocationKind.sdCard => 'locationSdCard',
      });

  Future<void> _choose(
    BuildContext context,
    WidgetRef ref,
    AppLocalizations l10n,
    List<DownloadLocation> locations,
    DownloadLocation? current,
  ) async {
    final notifier = ref.read(downloadPathProvider.notifier);
    final selected = await showAppSheet<DownloadLocation>(
      context,
      builder: (sheet) => AppSheet(
        title: l10n.get('downloadLocation'),
        subtitle: l10n.get('downloadLocationHint'),
        children: [
          for (final location in locations)
            AppSheetOption(
              icon: switch (location.kind) {
                DownloadLocationKind.appStorage => Icons.lock_outline_rounded,
                DownloadLocationKind.sharedStorage => Icons.smartphone_rounded,
                DownloadLocationKind.sdCard => Icons.sd_card_outlined,
              },
              title: _label(l10n, location.kind),
              subtitle: location.path,
              selected: identical(location, current),
              onTap: () => Navigator.pop(sheet, location),
            ),
        ],
      ),
    );
    if (selected == null || identical(selected, current)) return;
    final changed = await notifier.selectLocation(selected);
    if (!context.mounted) return;
    if (changed) {
      SnackBarHelper.showSuccess(context, l10n.get('downloadLocationUpdated'));
    } else {
      SnackBarHelper.showError(
        context,
        l10n.get('downloadLocationUnavailable'),
      );
    }
  }
}

class _CacheTiles extends ConsumerStatefulWidget {
  const _CacheTiles();

  @override
  ConsumerState<_CacheTiles> createState() => _CacheTilesState();
}

class _CacheTilesState extends ConsumerState<_CacheTiles> {
  int? _bytes;
  bool _visible = false;
  bool _clearing = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    // Tabs stay alive offstage with tickers off, so measure on every return.
    final visible = TickerMode.valuesOf(context).enabled;
    if (visible && !_visible) _measure();
    _visible = visible;
  }

  Future<void> _measure() async {
    int? bytes;
    try {
      bytes = await ref.read(diskCacheSizeProvider)();
    } catch (_) {
      // Unknown size: the tile falls back to its plain description.
    }
    if (mounted) setState(() => _bytes = bytes);
  }

  static String _limitLabel(int megabytes) =>
      megabytes < 1024 ? '$megabytes MB' : '${megabytes ~/ 1024} GB';

  Future<void> _chooseLimit(int current) async {
    final l10n = AppLocalizations.of(context);
    final selected = await showAppSheet<int>(
      context,
      builder: (sheet) => AppSheet(
        title: l10n.get('cacheLimit'),
        subtitle: l10n.get('cacheLimitHint'),
        children: [
          for (final megabytes in cacheLimitOptions)
            AppSheetOption(
              icon: Icons.storage_rounded,
              title: _limitLabel(megabytes),
              selected: megabytes == current,
              onTap: () => Navigator.pop(sheet, megabytes),
            ),
        ],
      ),
    );
    if (selected == null || selected == current || !mounted) return;
    try {
      await ref.read(cacheLimitProvider.notifier).select(selected);
    } catch (error) {
      debugPrint('Failed to change the cache limit: $error');
      if (mounted) {
        SnackBarHelper.showError(context, l10n.get('operationFailed'));
      }
    }
    await _measure();
  }

  Future<void> _clear() async {
    if (_clearing) return;
    setState(() => _clearing = true);
    final l10n = AppLocalizations.of(context);
    final before = _bytes ?? 0;
    PaintingBinding.instance.imageCache.clear();
    PaintingBinding.instance.imageCache.clearLiveImages();
    var cleared = true;
    try {
      await ref.read(clearDiskCacheProvider)();
    } catch (error) {
      debugPrint('Failed to clear the cache: $error');
      cleared = false;
    }
    await _measure();
    if (!mounted) return;
    setState(() => _clearing = false);
    if (!cleared) {
      SnackBarHelper.showError(context, l10n.get('operationFailed'));
      return;
    }
    final freed = before - (_bytes ?? before);
    SnackBarHelper.showSuccess(
      context,
      freed > 0
          ? l10n.format('cacheClearedSize', {'size': formatByteSize(freed)})
          : l10n.get('cacheCleared'),
    );
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final bytes = _bytes;
    final limit = ref.watch(cacheLimitProvider) ~/ DiskCache.megabyte;
    return Column(
      children: [
        // The browser manages its own cache.
        if (!kIsWeb) ...[
          _SettingsTile(
            icon: Icons.storage_rounded,
            title: l10n.get('cacheLimit'),
            subtitle: l10n.format('cacheLimitSubtitle', {
              'size': _limitLabel(limit),
            }),
            onTap: () => _chooseLimit(limit),
          ),
          if (usesFormPages(context))
            SettingsRow(
              leading: const Icon(Icons.queue_music_rounded),
              title: l10n.get('preloadNextSong'),
              subtitle: l10n.get('preloadNextSongSubtitle'),
              switchedOn: ref.watch(preloadNextSongProvider),
              onSwitched: ref.read(preloadNextSongProvider.notifier).set,
            )
          else
            SwitchListTile(
              contentPadding: const EdgeInsets.symmetric(
                horizontal: 16,
                vertical: 4,
              ),
              secondary: const AppIconBadge(icon: Icons.queue_music_rounded),
              title: Text(
                l10n.get('preloadNextSong'),
                style: TextStyle(
                  color: context.followTokens.textPrimary,
                  fontWeight: FontWeight.w500,
                ),
              ),
              subtitle: Text(
                l10n.get('preloadNextSongSubtitle'),
                style: TextStyle(
                  color: context.followTokens.textSecondary,
                  fontSize: 13,
                ),
              ),
              value: ref.watch(preloadNextSongProvider),
              onChanged: ref.read(preloadNextSongProvider.notifier).set,
            ),
        ],
        _SettingsTile(
          icon: Icons.cleaning_services_outlined,
          title: l10n.get('clearCache'),
          subtitle: bytes == null
              ? l10n.get('clearCacheSubtitle')
              : l10n.format('cacheSizeSubtitle', {
                  'size': formatByteSize(bytes),
                }),
          onTap: _clearing ? null : _clear,
        ),
      ],
    );
  }
}
