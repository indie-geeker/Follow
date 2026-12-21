import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:follow/core/l10n/l10n.dart';
import 'package:follow/core/theme/follow_theme_tokens.dart';
import 'package:follow/core/utils/snackbar_helper.dart';
import 'package:follow/data/models/track.dart';
import 'package:follow/data/providers/audio_provider.dart';
import 'package:follow/data/providers/download_provider.dart';
import 'package:follow/router/player_navigation.dart';
import 'package:follow/shared/widgets/track_options_sheet.dart';
import 'package:follow/shared/widgets/track_tile.dart';

class SmartTrackTile extends ConsumerWidget {
  final Track track;
  final List<Track> playlist;
  final String? sourcePlaylistId;
  final VoidCallback? onRemoveFromList;
  final String? removeLabel;

  const SmartTrackTile({
    super.key,
    required this.track,
    required this.playlist,
    this.sourcePlaylistId,
    this.onRemoveFromList,
    this.removeLabel,
  });

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    final isPlaying = ref.watch(
      currentTrackProvider.select((t) => t?.id == track.id),
    );
    final isFavorite = ref.watch(isFavoriteProvider(track.id)).value ?? false;
    final theme = Theme.of(context);
    final isDark = theme.brightness == Brightness.dark;

    return TrackTile(
      track: track,
      isPlaying: isPlaying,
      isFavorite: isFavorite,
      onTap:
          track.missingSince != null &&
              ref.watch(isTrackDownloadedProvider(track.id)).value != true
          ? null
          : () async {
              final index = playlist.indexOf(track);
              final startIndex = index < 0 ? 0 : index;
              final audioService = ref.read(audioPlayerServiceProvider);
              await playTrackAndOpenPlayer(
                context,
                play: () => sourcePlaylistId == null
                    ? audioService.playAll(playlist, startIndex: startIndex)
                    : audioService.playPlaylist(
                        sourcePlaylistId!,
                        playlist,
                        startIndex: startIndex,
                      ),
              );
            },
      onFavoriteToggle: (val) async {
        try {
          await ref.read(isFavoriteProvider(track.id).notifier).toggle();
          if (context.mounted) {
            if (val) {
              SnackBarHelper.showSuccess(context, l10n.get('addedToFavorites'));
            } else {
              SnackBarHelper.showInfo(context, l10n.get('unfavorited'));
            }
          }
        } catch (_) {
          if (context.mounted) {
            SnackBarHelper.showError(context, l10n.get('operationFailed'));
          }
        }
      },
      onMorePressed: () {
        showModalBottomSheet(
          context: context,
          backgroundColor: isDark ? context.followTokens.surface : null,
          shape: const RoundedRectangleBorder(
            borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
          ),
          builder: (context) => TrackOptionsSheet(
            track: track,
            onRemove: onRemoveFromList,
            removeLabel: removeLabel,
          ),
        );
      },
    );
  }
}
