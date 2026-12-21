import 'package:background_downloader/background_downloader.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:follow/core/l10n/l10n.dart';
import 'package:follow/core/theme/follow_theme_tokens.dart';
import 'package:follow/core/utils/snackbar_helper.dart';
import 'package:follow/data/models/track.dart';
import 'package:follow/data/providers/audio_provider.dart';
import 'package:follow/data/providers/download_provider.dart';
import 'package:follow/shared/widgets/add_to_playlist_dialog.dart';

class TrackOptionsSheet extends ConsumerWidget {
  final Track track;
  final VoidCallback? onRemove;
  final String? removeLabel;

  const TrackOptionsSheet({
    super.key,
    required this.track,
    this.onRemove,
    this.removeLabel,
  });

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    final isFavorite = ref.watch(isFavoriteProvider(track.id)).value ?? false;
    final isDownloaded =
        track.isDownloaded ||
        (ref.watch(isTrackDownloadedProvider(track.id)).value ?? false);
    final isMissingUnplayable = track.missingSince != null && !isDownloaded;
    final activeTask = ref.watch(
      downloadManagerProvider.select((tasks) => tasks[track.id]),
    );
    final isDownloading =
        activeTask != null &&
        (activeTask.status == TaskStatus.enqueued ||
            activeTask.status == TaskStatus.running ||
            activeTask.status == TaskStatus.paused);

    return SafeArea(
      child: Padding(
        padding: const EdgeInsets.only(bottom: 12),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (!isMissingUnplayable) ...[
              _OptionItem(
                icon: Icons.queue_play_next_rounded,
                title: l10n.get('playNextInQueue'),
                onTap: () {
                  final navigator = Navigator.of(context);
                  final hostContext = navigator.context;
                  navigator.pop();
                  ref.read(audioPlayerServiceProvider).playNextInQueue(track);
                  if (!hostContext.mounted) return;
                  SnackBarHelper.showInfo(
                    hostContext,
                    l10n.get('addedToPlayNext'),
                  );
                },
              ),
              _OptionItem(
                icon: Icons.add_to_queue_rounded,
                title: l10n.get('addToQueue'),
                onTap: () {
                  final navigator = Navigator.of(context);
                  final hostContext = navigator.context;
                  navigator.pop();
                  ref.read(audioPlayerServiceProvider).enqueueTrack(track);
                  if (!hostContext.mounted) return;
                  SnackBarHelper.showInfo(
                    hostContext,
                    l10n.get('addedToQueue'),
                  );
                },
              ),
            ],
            _OptionItem(
              icon: isFavorite
                  ? Icons.favorite_rounded
                  : Icons.favorite_border_rounded,
              title: isFavorite
                  ? l10n.get('unfavorite')
                  : l10n.get('favorite'),
              onTap: () async {
                final navigator = Navigator.of(context);
                final hostContext = navigator.context;
                navigator.pop();
                try {
                  await ref.read(isFavoriteProvider(track.id).notifier).toggle();
                  if (!hostContext.mounted) return;
                  if (isFavorite) {
                    SnackBarHelper.showInfo(
                      hostContext,
                      l10n.get('unfavorited'),
                    );
                  } else {
                    SnackBarHelper.showSuccess(
                      hostContext,
                      l10n.get('addedToFavorites'),
                    );
                  }
                } catch (_) {
                  if (!hostContext.mounted) return;
                  SnackBarHelper.showError(
                    hostContext,
                    l10n.get('operationFailed'),
                  );
                }
              },
            ),
            _OptionItem(
              icon: Icons.playlist_add_rounded,
              title: l10n.get('addToPlaylist'),
              onTap: () {
                final navigator = Navigator.of(context);
                final hostContext = navigator.context;
                navigator.pop();
                if (!hostContext.mounted) return;
                showDialog(
                  context: hostContext,
                  builder: (_) => AddToPlaylistDialog(track: track),
                );
              },
            ),
            if (onRemove != null)
              _OptionItem(
                icon: Icons.playlist_remove_rounded,
                title: removeLabel ?? l10n.get('removeFromPlaylist'),
                onTap: () {
                  Navigator.pop(context);
                  onRemove!();
                },
              ),
            if (!isMissingUnplayable)
              _OptionItem(
                icon: isDownloaded
                    ? Icons.offline_pin_rounded
                    : Icons.download_outlined,
                title: isDownloaded
                    ? l10n.get('downloaded')
                    : (isDownloading
                          ? l10n.get('downloadingEllipsis')
                          : l10n.get('download')),
                onTap: () {
                  final navigator = Navigator.of(context);
                  final hostContext = navigator.context;
                  navigator.pop();
                  if (isDownloaded) {
                    if (!hostContext.mounted) return;
                    SnackBarHelper.showInfo(
                      hostContext,
                      l10n.get('alreadyDownloadedLocally'),
                    );
                    return;
                  }
                  if (isDownloading) {
                    if (!hostContext.mounted) return;
                    SnackBarHelper.showInfo(
                      hostContext,
                      l10n.get('alreadyDownloading'),
                    );
                    return;
                  }
                  ref
                      .read(downloadManagerProvider.notifier)
                      .downloadTrack(track);
                  if (!hostContext.mounted) return;
                  SnackBarHelper.showInfo(
                    hostContext,
                    l10n.get('addedToDownloadQueue'),
                  );
                },
              ),
            _OptionItem(
              icon: Icons.share_outlined,
              title: l10n.get('share'),
              onTap: () async {
                final navigator = Navigator.of(context);
                final hostContext = navigator.context;
                navigator.pop();
                final artistName = track.artist?.name;
                final shareText = artistName != null && artistName.isNotEmpty
                    ? '${track.title} - $artistName'
                    : track.title;
                await Clipboard.setData(ClipboardData(text: shareText));
                if (!hostContext.mounted) return;
                SnackBarHelper.showSuccess(
                  hostContext,
                  l10n.get('copiedTrackInfo'),
                );
              },
            ),
          ],
        ),
      ),
    );
  }
}

class _OptionItem extends StatelessWidget {
  final IconData icon;
  final String title;
  final VoidCallback onTap;

  const _OptionItem({
    required this.icon,
    required this.title,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final isDark = theme.brightness == Brightness.dark;

    return ListTile(
      leading: Container(
        padding: const EdgeInsets.all(8),
        decoration: BoxDecoration(
          color: isDark
              ? context.followTokens.brandPrimary.withValues(alpha: 0.2)
              : theme.colorScheme.primaryContainer,
          borderRadius: BorderRadius.circular(8),
        ),
        child: Icon(
          icon,
          color: isDark
              ? context.followTokens.brandPrimary
              : theme.colorScheme.primary,
          size: 20,
        ),
      ),
      title: Text(
        title,
        style: TextStyle(
          color: isDark ? Colors.white : theme.colorScheme.onSurface,
          fontWeight: FontWeight.w500,
        ),
      ),
      onTap: onTap,
    );
  }
}
