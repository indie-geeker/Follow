import 'package:follow/core/network/audio_quality.dart';
import 'package:follow/data/providers/audio_quality_provider.dart';
import 'package:follow/shared/widgets/player/audio_quality_menu.dart';
import 'package:auto_route/auto_route.dart';
import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_cache_manager/flutter_cache_manager.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:follow/core/config/app_config.dart';
import 'package:follow/core/l10n/l10n.dart';
import 'package:follow/core/platform/platform_capabilities.dart';
import 'package:follow/core/theme/follow_theme_tokens.dart';
import 'package:follow/core/theme/theme_provider.dart';
import 'package:follow/core/utils/snackbar_helper.dart';
import 'package:follow/data/models/user.dart';
import 'package:follow/data/providers/auth_provider.dart';
import 'package:follow/data/providers/api_provider.dart';
import 'package:follow/data/providers/download_provider.dart';
import 'package:follow/features/settings/delete_account_dialog.dart';
import 'package:follow/features/settings/session_management_sheet.dart';
import 'package:follow/shared/widgets/section_header.dart';
import 'package:follow/shared/widgets/surfaces/aurora_background.dart';

/// Overridable disk image cache clearer (defaults to DefaultCacheManager).
final clearDiskImageCacheProvider = Provider<Future<void> Function()>(
  (ref) =>
      () => DefaultCacheManager().emptyCache(),
);

@RoutePage()
class SettingsPage extends ConsumerWidget {
  const SettingsPage({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    final theme = Theme.of(context);
    final isDark = theme.brightness == Brightness.dark;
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

    return Scaffold(
      backgroundColor: Colors.transparent,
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
                    // Header
                    SectionHeader(
                      title: l10n.settings,
                      padding: const EdgeInsets.fromLTRB(20, 16, 20, 24),
                    ),

                    // Appearance section
                    _SectionCard(
                      isDark: isDark,
                      children: [
                        _SectionHeader(
                          title: l10n.get('appearance'),
                          isDark: isDark,
                        ),
                        _SettingsTile(
                          icon: Icons.palette_outlined,
                          title: l10n.theme,
                          subtitle: _getThemeName(themeMode, l10n),
                          onTap: () => _showThemeDialog(
                            context,
                            ref,
                            themeMode,
                            l10n,
                            isDark,
                          ),
                          isDark: isDark,
                        ),
                        _SettingsTile(
                          icon: Icons.language_rounded,
                          title: l10n.language,
                          subtitle: locale.languageCode == 'zh'
                              ? '中文'
                              : 'English',
                          onTap: () =>
                              _showLanguageDialog(context, ref, locale, isDark),
                          isDark: isDark,
                        ),
                      ],
                    ),

                    const SizedBox(height: 16),

                    if (qualities != null && qualities.length > 1) ...[
                      _SectionCard(
                        isDark: isDark,
                        children: [
                          _SectionHeader(
                            title: l10n.get('audioQuality'),
                            isDark: isDark,
                          ),
                          _SettingsTile(
                            icon: Icons.headphones_outlined,
                            title: l10n.get('streamAudioQuality'),
                            subtitle: audioQualityLabel(l10n, streamQuality),
                            isDark: isDark,
                            onTap: () => _selectAudioQuality(
                              context,
                              qualities,
                              streamQuality,
                              ref.read(streamingAudioQualityProvider.notifier),
                              l10n.get('streamAudioQuality'),
                            ),
                          ),
                          if (!kIsWeb)
                            _SettingsTile(
                              icon: Icons.download_outlined,
                              title: l10n.get('downloadAudioQuality'),
                              subtitle: audioQualityLabel(
                                l10n,
                                downloadQuality,
                              ),
                              isDark: isDark,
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
                      const SizedBox(height: 16),
                    ],

                    // Storage section
                    _SectionCard(
                      isDark: isDark,
                      children: [
                        _SectionHeader(
                          title: l10n.get('storage'),
                          isDark: isDark,
                        ),
                        if (canBrowseDownloadFolder)
                          Consumer(
                            builder: (context, ref, _) {
                              final downloadPathAsync = ref.watch(
                                downloadPathProvider,
                              );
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
                                  isDark,
                                  downloadPathAsync.value,
                                ),
                                isDark: isDark,
                              );
                            },
                          )
                        else
                          _SettingsTile(
                            icon: Icons.smartphone_rounded,
                            title: l10n.get('downloadLocation'),
                            subtitle: l10n.get('inAppStorage'),
                            showArrow: false,
                            isDark: isDark,
                          ),
                        _SettingsTile(
                          icon: Icons.cleaning_services_outlined,
                          title: l10n.get('clearCache'),
                          subtitle: l10n.get('clearCacheSubtitle'),
                          onTap: () => _clearImageCache(context, ref, l10n),
                          isDark: isDark,
                        ),
                      ],
                    ),

                    const SizedBox(height: 16),

                    // Account section
                    _SectionCard(
                      isDark: isDark,
                      children: [
                        _SectionHeader(
                          title: l10n.get('account'),
                          isDark: isDark,
                        ),
                        _SettingsTile(
                          icon: Icons.dns_outlined,
                          title: l10n.get('serverAddress'),
                          subtitle: AppConfig.apiBaseUrl,
                          showArrow: false,
                          isDark: isDark,
                        ),
                        if (user != null) ...[
                          _UserTile(user: user, isDark: isDark),
                          _SettingsTile(
                            icon: Icons.password_rounded,
                            title: l10n.get('changePassword'),
                            onTap: () => _changePassword(context, ref, l10n),
                            isDark: isDark,
                          ),
                          _SettingsTile(
                            icon: Icons.devices_rounded,
                            title: l10n.get('loginDevices'),
                            subtitle: l10n.get('loginDevicesSubtitle'),
                            onTap: () => _showSessions(context, ref),
                            isDark: isDark,
                          ),
                          _SettingsTile(
                            icon: Icons.logout_rounded,
                            title: l10n.logout,
                            isDestructive: true,
                            onTap: () =>
                                _confirmLogout(context, ref, l10n, isDark),
                            isDark: isDark,
                          ),
                          _SettingsTile(
                            icon: Icons.delete_forever_outlined,
                            title: l10n.get('deleteAccount'),
                            subtitle: l10n.get('deleteAccountSubtitle'),
                            isDestructive: true,
                            onTap: () =>
                                _showDeleteAccountDialog(context, ref, l10n),
                            isDark: isDark,
                          ),
                        ] else if (authState is AuthStateError) ...[
                          _SettingsTile(
                            icon: Icons.refresh_rounded,
                            title: l10n.get('retryConnection'),
                            subtitle: authState.message,
                            onTap: () =>
                                ref.read(authProvider.notifier).retryRestore(),
                            isDark: isDark,
                          ),
                          _SettingsTile(
                            icon: Icons.logout_rounded,
                            title: l10n.get('logoutOrSwitchServer'),
                            isDestructive: true,
                            onTap: () => _confirmOfflineLogout(
                              context,
                              ref,
                              l10n,
                              isDark,
                            ),
                            isDark: isDark,
                          ),
                        ] else
                          _SettingsTile(
                            icon: Icons.login_rounded,
                            title: l10n.login,
                            onTap: () => context.router.pushPath('/login'),
                            isDark: isDark,
                          ),
                      ],
                    ),

                    const SizedBox(height: 16),

                    // About section
                    _SectionCard(
                      isDark: isDark,
                      children: [
                        _SectionHeader(
                          title: l10n.get('about'),
                          isDark: isDark,
                        ),
                        _SettingsTile(
                          icon: Icons.info_outline_rounded,
                          title: l10n.get('version'),
                          subtitle: AppConfig.appVersion,
                          showArrow: false,
                          isDark: isDark,
                        ),
                      ],
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  Future<void> _clearImageCache(
    BuildContext context,
    WidgetRef ref,
    AppLocalizations l10n,
  ) async {
    PaintingBinding.instance.imageCache.clear();
    PaintingBinding.instance.imageCache.clearLiveImages();
    try {
      await ref.read(clearDiskImageCacheProvider)();
    } catch (_) {
      // Safe fallback when cache storage plugins are unavailable in headless tests.
    }
    if (!context.mounted) return;
    SnackBarHelper.showSuccess(context, l10n.get('cacheCleared'));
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
    bool isDark,
    String? currentPath,
  ) {
    if (kIsWeb || !supportsNativeFolderBrowsing(defaultTargetPlatform)) {
      return;
    }

    showModalBottomSheet(
      context: context,
      backgroundColor: isDark ? context.followTokens.surface : null,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
      ),
      builder: (ctx) => SafeArea(
        child: Padding(
          padding: const EdgeInsets.only(bottom: 8),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Padding(
                padding: const EdgeInsets.symmetric(
                  horizontal: 20,
                  vertical: 8,
                ),
                child: Column(
                  children: [
                    Text(
                      l10n.get('downloadLocation'),
                      style: TextStyle(
                        fontSize: 18,
                        fontWeight: FontWeight.bold,
                        color: isDark
                            ? Colors.white
                            : Theme.of(context).colorScheme.onSurface,
                      ),
                    ),
                    if (currentPath != null) ...[
                      const SizedBox(height: 8),
                      Text(
                        currentPath,
                        style: TextStyle(
                          fontSize: 12,
                          color: isDark
                              ? context.followTokens.textSecondary
                              : Colors.grey.shade600,
                        ),
                        textAlign: TextAlign.center,
                      ),
                    ],
                  ],
                ),
              ),
              _DialogOption(
                title: l10n.get('changeLocation'),
                icon: Icons.folder_open_rounded,
                selected: false,
                isDark: isDark,
                onTap: () async {
                  Navigator.pop(ctx);
                  await ref
                      .read(downloadPathProvider.notifier)
                      .pickDownloadFolder();
                },
              ),
              _DialogOption(
                title: l10n.get('openFolder'),
                icon: Icons.open_in_new_rounded,
                selected: false,
                isDark: isDark,
                onTap: () async {
                  Navigator.pop(ctx);
                  final opened = await ref
                      .read(downloadPathProvider.notifier)
                      .openDownloadFolder();
                  if (opened || !context.mounted) return;
                  ScaffoldMessenger.of(context).showSnackBar(
                    SnackBar(
                      content: Text(l10n.get('cannotOpenDownloadFolder')),
                    ),
                  );
                },
              ),
              _DialogOption(
                title: l10n.get('resetToDefault'),
                icon: Icons.restore_rounded,
                selected: false,
                isDark: isDark,
                onTap: () async {
                  Navigator.pop(ctx);
                  await ref
                      .read(downloadPathProvider.notifier)
                      .resetToDefault();
                },
              ),
              const SizedBox(height: 8),
            ],
          ),
        ),
      ),
    );
  }

  void _showThemeDialog(
    BuildContext context,
    WidgetRef ref,
    ThemeMode current,
    AppLocalizations l10n,
    bool isDark,
  ) {
    showModalBottomSheet(
      context: context,
      backgroundColor: isDark ? context.followTokens.surface : null,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
      ),
      builder: (ctx) => SafeArea(
        child: Padding(
          padding: const EdgeInsets.only(bottom: 8),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Padding(
                padding: const EdgeInsets.symmetric(
                  horizontal: 20,
                  vertical: 8,
                ),
                child: Text(
                  l10n.theme,
                  style: TextStyle(
                    fontSize: 18,
                    fontWeight: FontWeight.bold,
                    color: isDark
                        ? Colors.white
                        : Theme.of(context).colorScheme.onSurface,
                  ),
                ),
              ),
              _DialogOption(
                title: l10n.get('system'),
                icon: Icons.brightness_auto_rounded,
                selected: current == ThemeMode.system,
                isDark: isDark,
                onTap: () {
                  ref
                      .read(appThemeModeProvider.notifier)
                      .setThemeMode(ThemeMode.system);
                  Navigator.pop(ctx);
                },
              ),
              _DialogOption(
                title: l10n.get('light'),
                icon: Icons.light_mode_rounded,
                selected: current == ThemeMode.light,
                isDark: isDark,
                onTap: () {
                  ref
                      .read(appThemeModeProvider.notifier)
                      .setThemeMode(ThemeMode.light);
                  Navigator.pop(ctx);
                },
              ),
              _DialogOption(
                title: l10n.get('dark'),
                icon: Icons.dark_mode_rounded,
                selected: current == ThemeMode.dark,
                isDark: isDark,
                onTap: () {
                  ref
                      .read(appThemeModeProvider.notifier)
                      .setThemeMode(ThemeMode.dark);
                  Navigator.pop(ctx);
                },
              ),
              const SizedBox(height: 8),
            ],
          ),
        ),
      ),
    );
  }

  void _showLanguageDialog(
    BuildContext context,
    WidgetRef ref,
    Locale current,
    bool isDark,
  ) {
    showModalBottomSheet(
      context: context,
      backgroundColor: isDark ? context.followTokens.surface : null,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
      ),
      builder: (ctx) => SafeArea(
        child: Padding(
          padding: const EdgeInsets.only(bottom: 8),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Padding(
                padding: const EdgeInsets.symmetric(
                  horizontal: 20,
                  vertical: 8,
                ),
                child: Text(
                  '语言 / Language',
                  style: TextStyle(
                    fontSize: 18,
                    fontWeight: FontWeight.bold,
                    color: isDark
                        ? Colors.white
                        : Theme.of(context).colorScheme.onSurface,
                  ),
                ),
              ),
              _DialogOption(
                title: '中文',
                icon: Icons.translate_rounded,
                selected: current.languageCode == 'zh',
                isDark: isDark,
                onTap: () {
                  ref
                      .read(appLocaleProvider.notifier)
                      .setLocale(const Locale('zh', 'CN'));
                  Navigator.pop(ctx);
                },
              ),
              _DialogOption(
                title: 'English',
                icon: Icons.translate_rounded,
                selected: current.languageCode == 'en',
                isDark: isDark,
                onTap: () {
                  ref
                      .read(appLocaleProvider.notifier)
                      .setLocale(const Locale('en', 'US'));
                  Navigator.pop(ctx);
                },
              ),
              const SizedBox(height: 8),
            ],
          ),
        ),
      ),
    );
  }

  Future<void> _changePassword(
    BuildContext context,
    WidgetRef ref,
    AppLocalizations l10n,
  ) async {
    var current = '';
    var next = '';
    var busy = false;
    String? error;
    final api = ref.read(apiServiceProvider);
    final changed = await showDialog<bool>(
      context: context,
      barrierDismissible: false,
      builder: (dialog) => StatefulBuilder(
        builder: (context, update) {
          return PopScope(
            canPop: !busy,
            child: AlertDialog(
              title: Text(l10n.get('changePassword')),
              content: SingleChildScrollView(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(l10n.get('changePasswordHint')),
                    TextField(
                      obscureText: true,
                      enabled: !busy,
                      decoration: InputDecoration(
                        labelText: l10n.get('currentPassword'),
                      ),
                      onChanged: (value) => update(() => current = value),
                    ),
                    TextField(
                      obscureText: true,
                      enabled: !busy,
                      maxLength: 128,
                      decoration: InputDecoration(
                        labelText: l10n.get('newPassword'),
                        errorText: error,
                      ),
                      onChanged: (value) => update(() {
                        next = value;
                        error = null;
                      }),
                    ),
                  ],
                ),
              ),
              actions: [
                TextButton(
                  onPressed: busy ? null : () => Navigator.pop(dialog),
                  child: Text(l10n.get('cancel')),
                ),
                FilledButton(
                  onPressed: busy || current.isEmpty || next.length < 6
                      ? null
                      : () async {
                          update(() => busy = true);
                          try {
                            await api.changePassword(current, next);
                            if (dialog.mounted) Navigator.pop(dialog, true);
                          } catch (failure) {
                            if (!dialog.mounted) return;
                            final data = failure is DioException
                                ? failure.response?.data
                                : null;
                            update(() {
                              error = data is Map && data['message'] is String
                                  ? data['message'] as String
                                  : l10n.get('networkErrorRetry');
                              busy = false;
                            });
                          }
                        },
                  child: Text(l10n.get('save')),
                ),
              ],
            ),
          );
        },
      ),
    );
    if (changed == true && context.mounted) {
      SnackBarHelper.showSuccess(context, l10n.get('passwordChanged'));
    }
  }

  void _confirmLogout(
    BuildContext context,
    WidgetRef ref,
    AppLocalizations l10n,
    bool isDark,
  ) {
    showDialog(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: isDark ? context.followTokens.surface : null,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
        title: Text(
          l10n.get('confirmLogoutTitle'),
          style: TextStyle(
            color: isDark ? Colors.white : null,
            fontWeight: FontWeight.bold,
          ),
        ),
        content: Text(
          l10n.get('confirmLogoutContent'),
          style: TextStyle(
            color: isDark ? context.followTokens.textSecondary : null,
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: Text(
              l10n.get('cancel'),
              style: TextStyle(
                color: isDark ? context.followTokens.textSecondary : null,
              ),
            ),
          ),
          TextButton(
            onPressed: () async {
              final revoked = await ref.read(authProvider.notifier).logout();
              if (!ctx.mounted) return;
              if (!revoked) {
                ScaffoldMessenger.of(context).showSnackBar(
                  SnackBar(content: Text(l10n.get('logoutServerUnconfirmed'))),
                );
                return;
              }
              Navigator.pop(ctx);
            },
            child: Text(
              l10n.get('logoutAction'),
              style: const TextStyle(color: Colors.red),
            ),
          ),
        ],
      ),
    );
  }

  void _confirmOfflineLogout(
    BuildContext context,
    WidgetRef ref,
    AppLocalizations l10n,
    bool isDark,
  ) {
    showDialog(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: isDark ? context.followTokens.surface : null,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
        title: Text(
          l10n.get('logoutOrSwitchServer'),
          style: TextStyle(
            color: isDark ? Colors.white : null,
            fontWeight: FontWeight.bold,
          ),
        ),
        content: Text(
          l10n.get('logoutOfflineConfirmContent'),
          style: TextStyle(
            color: isDark ? context.followTokens.textSecondary : null,
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: Text(
              l10n.get('cancel'),
              style: TextStyle(
                color: isDark ? context.followTokens.textSecondary : null,
              ),
            ),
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
    final deleted = await showDialog<bool>(
      context: context,
      barrierDismissible: false,
      builder: (_) => DeleteAccountDialog(
        onDelete: (password) async {
          await ref.read(authProvider.notifier).deleteAccount(password);
        },
      ),
    );
    if (deleted == true && context.mounted) {
      SnackBarHelper.showSuccess(context, l10n.get('accountDeleted'));
    }
  }

  void _showSessions(BuildContext context, WidgetRef ref) {
    final api = ref.read(apiServiceProvider);
    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      showDragHandle: false,
      builder: (_) => SessionManagementSheet(
        loadSessions: api.getSessions,
        onRevoke: (session) async {
          await api.revokeSession(session.id);
          if (session.isCurrent) {
            await ref.read(authProvider.notifier).sessionExpired();
          }
        },
        onLogoutAll: () async {
          await api.logoutAll();
          await ref.read(authProvider.notifier).sessionExpired();
        },
      ),
    );
  }
}

class _SectionCard extends StatelessWidget {
  final List<Widget> children;
  final bool isDark;

  const _SectionCard({required this.children, required this.isDark});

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
  final bool isDark;

  const _SectionHeader({required this.title, required this.isDark});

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
              color: isDark
                  ? context.followTokens.brandPrimary
                  : Theme.of(context).colorScheme.primary,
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
  final bool isDark;

  const _SettingsTile({
    required this.icon,
    required this.title,
    this.subtitle,
    this.onTap,
    this.isDestructive = false,
    this.showArrow = true,
    required this.isDark,
  });

  @override
  Widget build(BuildContext context) {
    final tokens = context.followTokens;
    final color = isDestructive
        ? tokens.error
        : (isDark ? Colors.white : Theme.of(context).colorScheme.onSurface);

    return ListTile(
      contentPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 4),
      leading: Container(
        padding: const EdgeInsets.all(8),
        decoration: BoxDecoration(
          color: isDestructive
              ? tokens.error.withValues(alpha: 0.15)
              : (isDark
                    ? context.followTokens.brandPrimary.withValues(alpha: 0.2)
                    : Theme.of(context).colorScheme.primaryContainer),
          borderRadius: BorderRadius.circular(10),
        ),
        child: Icon(
          icon,
          color: isDestructive
              ? tokens.error
              : (isDark
                    ? context.followTokens.brandPrimary
                    : Theme.of(context).colorScheme.primary),
          size: 20,
        ),
      ),
      title: Text(
        title,
        style: TextStyle(color: color, fontWeight: FontWeight.w500),
      ),
      subtitle: subtitle != null
          ? Text(
              subtitle!,
              style: TextStyle(
                color: isDark
                    ? context.followTokens.textSecondary
                    : Theme.of(context).colorScheme.onSurfaceVariant,
                fontSize: 13,
              ),
            )
          : null,
      trailing: showArrow && onTap != null
          ? Icon(
              Icons.chevron_right_rounded,
              color: isDark
                  ? context.followTokens.textSecondary
                  : Theme.of(context).colorScheme.onSurfaceVariant,
            )
          : null,
      onTap: onTap,
    );
  }
}

class _UserTile extends StatelessWidget {
  final User user;
  final bool isDark;

  const _UserTile({required this.user, required this.isDark});

  @override
  Widget build(BuildContext context) {
    final trimmedUsername = user.username.trim();
    final initial = trimmedUsername.isNotEmpty
        ? trimmedUsername[0].toUpperCase()
        : '?';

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
          color: isDark
              ? Colors.white
              : Theme.of(context).colorScheme.onSurface,
          fontWeight: FontWeight.w600,
        ),
      ),
      subtitle: Text(
        user.email,
        style: TextStyle(
          color: isDark
              ? context.followTokens.textSecondary
              : Theme.of(context).colorScheme.onSurfaceVariant,
          fontSize: 13,
        ),
      ),
    );
  }
}

class _DialogOption extends StatelessWidget {
  final String title;
  final IconData icon;
  final bool selected;
  final bool isDark;
  final VoidCallback onTap;

  const _DialogOption({
    required this.title,
    required this.icon,
    required this.selected,
    required this.isDark,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return ListTile(
      leading: Container(
        padding: const EdgeInsets.all(8),
        decoration: BoxDecoration(
          color: selected
              ? context.followTokens.brandPrimary.withValues(alpha: 0.2)
              : (isDark ? context.followTokens.surface : Colors.grey.shade100),
          borderRadius: BorderRadius.circular(8),
        ),
        child: Icon(
          icon,
          color: selected
              ? context.followTokens.brandPrimary
              : (isDark
                    ? context.followTokens.textSecondary
                    : Colors.grey.shade600),
          size: 20,
        ),
      ),
      title: Text(
        title,
        style: TextStyle(
          color: selected
              ? context.followTokens.brandPrimary
              : (isDark
                    ? Colors.white
                    : Theme.of(context).colorScheme.onSurface),
          fontWeight: selected ? FontWeight.w600 : FontWeight.w500,
        ),
      ),
      trailing: selected
          ? Icon(Icons.check_rounded, color: context.followTokens.brandPrimary)
          : null,
      onTap: onTap,
    );
  }
}

Future<void> _selectAudioQuality(
  BuildContext context,
  List<AudioQuality> profiles,
  AudioQuality current,
  AudioQualityPreference preference,
  String title,
) async {
  final l10n = AppLocalizations.of(context);
  final selected = await showDialog<AudioQuality>(
    context: context,
    builder: (context) => SimpleDialog(
      title: Text(title),
      children: [
        for (final profile in profiles)
          SimpleDialogOption(
            onPressed: () => Navigator.of(context).pop(profile),
            child: ListTile(
              title: Text(audioQualityLabel(l10n, profile)),
              trailing: profile == current ? const Icon(Icons.check) : null,
            ),
          ),
      ],
    ),
  );
  if (selected != null) await preference.select(selected);
}
