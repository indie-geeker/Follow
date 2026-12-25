import 'package:background_downloader/background_downloader.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:follow/core/l10n/l10n.dart';
import 'package:follow/core/utils/snackbar_helper.dart';
import 'package:follow/data/models/track.dart';
import 'package:follow/data/providers/audio_provider.dart';
import 'package:follow/data/providers/download_provider.dart';
import 'package:follow/shared/widgets/add_to_playlist_dialog.dart';
import 'package:follow/shared/widgets/surfaces/app_sheet.dart';

class TrackOptionsSheet extends ConsumerWidget {
  final Track track;
  final VoidCallback? onRemove;
  final String? removeLabel;

  /// Rows shown above the options for the track itself.
  final List<Widget> leading;

  const TrackOptionsSheet({
    super.key,
    required this.track,
    this.onRemove,
    this.removeLabel,
    this.leading = const [],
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

    return AppSheet(
      title: track.title,
      subtitle: track.artist?.name ?? l10n.get('unknownArtist'),
      children: [
        ...leading,
        if (!isMissingUnplayable) ...[
          AppSheetOption(
            icon: Icons.queue_play_next_rounded,
            title: l10n.get('playNextInQueue'),
            onTap: () {
              final navigator = Navigator.of(context);
              final hostContext = navigator.context;
              navigator.pop();
              ref.read(audioPlayerServiceProvider).playNextInQueue(track);
              if (!hostContext.mounted) return;
              SnackBarHelper.showInfo(hostContext, l10n.get('addedToPlayNext'));
            },
          ),
          AppSheetOption(
            icon: Icons.add_to_queue_rounded,
            title: l10n.get('addToQueue'),
            onTap: () {
              final navigator = Navigator.of(context);
              final hostContext = navigator.context;
              navigator.pop();
              ref.read(audioPlayerServiceProvider).enqueueTrack(track);
              if (!hostContext.mounted) return;
              SnackBarHelper.showInfo(hostContext, l10n.get('addedToQueue'));
            },
          ),
        ],
        AppSheetOption(
          icon: isFavorite
              ? Icons.favorite_rounded
              : Icons.favorite_border_rounded,
          title: isFavorite ? l10n.get('unfavorite') : l10n.get('favorite'),
          onTap: () async {
            final navigator = Navigator.of(context);
            final hostContext = navigator.context;
            navigator.pop();
            try {
              await ref.read(isFavoriteProvider(track.id).notifier).toggle();
              if (!hostContext.mounted) return;
              if (isFavorite) {
                SnackBarHelper.showInfo(hostContext, l10n.get('unfavorited'));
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
        AppSheetOption(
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
          AppSheetOption(
            icon: Icons.playlist_remove_rounded,
            title: removeLabel ?? l10n.get('removeFromPlaylist'),
            onTap: () {
              Navigator.pop(context);
              onRemove!();
            },
          ),
        if (!isMissingUnplayable)
          AppSheetOption(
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
              ref.read(downloadManagerProvider.notifier).downloadTrack(track);
              if (!hostContext.mounted) return;
              SnackBarHelper.showInfo(
                hostContext,
                l10n.get('addedToDownloadQueue'),
              );
            },
          ),
        AppSheetOption(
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
    );
  }
}
