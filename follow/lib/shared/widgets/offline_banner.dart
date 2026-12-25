import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:follow/core/l10n/l10n.dart';
import 'package:follow/core/theme/follow_theme_tokens.dart';
import 'package:follow/data/providers/connectivity_provider.dart';

/// A slim notice shown while the server does not answer. Tapping it checks
/// again right away.
class OfflineBanner extends ConsumerWidget {
  const OfflineBanner({super.key, this.floating = false});

  /// Draws a rounded pill that stands clear of the curved dock below it,
  /// instead of a bar from edge to edge.
  final bool floating;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    if (!ref.watch(serverOfflineProvider)) return const SizedBox.shrink();
    final l10n = AppLocalizations.of(context);
    final tokens = context.followTokens;
    final scheme = Theme.of(context).colorScheme;
    // Tighter, so the message fits one line from a 390 wide screen up.
    final gap = floating ? 8.0 : 12.0;
    final banner = Semantics(
      button: true,
      liveRegion: true,
      child: Material(
        color: scheme.surfaceContainerHighest,
        clipBehavior: floating ? Clip.antiAlias : Clip.none,
        shape: floating
            ? RoundedRectangleBorder(
                side: BorderSide(color: tokens.plankEdge),
                borderRadius: BorderRadius.circular(24),
              )
            : null,
        child: InkWell(
          onTap: () => ref.read(serverOfflineProvider.notifier).retry(),
          child: ConstrainedBox(
            constraints: BoxConstraints(minHeight: tokens.minimumTapTarget),
            child: Padding(
              padding: EdgeInsets.symmetric(
                horizontal: floating ? 14 : 16,
                vertical: 8,
              ),
              child: Row(
                children: [
                  Icon(
                    Icons.cloud_off_rounded,
                    size: 20,
                    color: tokens.textSecondary,
                  ),
                  SizedBox(width: gap),
                  Expanded(
                    child: Text(
                      l10n.get('serverOffline'),
                      style: TextStyle(color: tokens.textPrimary, fontSize: 13),
                    ),
                  ),
                  SizedBox(width: gap),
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
    if (!floating) return banner;
    return Padding(
      padding: const EdgeInsets.fromLTRB(12, 0, 12, 12),
      child: banner,
    );
  }
}
