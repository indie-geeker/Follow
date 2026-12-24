import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:follow/core/l10n/l10n.dart';
import 'package:follow/core/theme/follow_theme_tokens.dart';
import 'package:follow/data/providers/connectivity_provider.dart';

/// A slim notice shown while the server does not answer. Tapping it checks
/// again right away.
class OfflineBanner extends ConsumerWidget {
  const OfflineBanner({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    if (!ref.watch(serverOfflineProvider)) return const SizedBox.shrink();
    final l10n = AppLocalizations.of(context);
    final tokens = context.followTokens;
    final scheme = Theme.of(context).colorScheme;
    return Semantics(
      button: true,
      liveRegion: true,
      child: Material(
        color: scheme.surfaceContainerHighest,
        child: InkWell(
          onTap: () => ref.read(serverOfflineProvider.notifier).retry(),
          child: ConstrainedBox(
            constraints: BoxConstraints(minHeight: tokens.minimumTapTarget),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
              child: Row(
                children: [
                  Icon(
                    Icons.cloud_off_rounded,
                    size: 20,
                    color: tokens.textSecondary,
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Text(
                      l10n.get('serverOffline'),
                      style: TextStyle(color: tokens.textPrimary, fontSize: 13),
                    ),
                  ),
                  const SizedBox(width: 12),
                  Text(
                    l10n.get('retry'),
                    style: TextStyle(
                      color: scheme.primary,
                      fontSize: 13,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}
