import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:follow/core/l10n/l10n.dart';
import 'package:follow/data/providers/audio_provider.dart';
import 'package:follow/data/models/track.dart';
import 'playlist_management.dart';
import 'package:follow/shared/widgets/smart_track_tile.dart';
import 'package:follow/shared/widgets/play_all_tile.dart';
import 'package:follow/core/utils/snackbar_helper.dart';
import 'package:follow/shared/widgets/loading/app_content_skeleton.dart';
import 'package:follow/shared/widgets/states/app_state_kind.dart';
import 'package:follow/shared/widgets/states/app_state_view.dart';

import '../../../data/providers/playlist_provider.dart';

class PlaylistView extends ConsumerWidget {
  final String playlistId;

  final VoidCallback? onDeleted;

  const PlaylistView({super.key, required this.playlistId, this.onDeleted});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    final playlistAsync = ref.watch(playlistDetailProvider(playlistId));
    return playlistAsync.when(
      data: (playlist) => Column(
        children: [
          if (playlist.canEdit)
            PlaylistManagement(playlist: playlist, onDeleted: onDeleted),
          Expanded(child: _buildTracks(context, ref, playlist)),
        ],
      ),
      loading: () => const Padding(
        padding: EdgeInsets.all(16),
        child: AppContentSkeleton(),
      ),
      error: (e, _) => AppStateView(
        kind: AppStateKind.failure,
        title: l10n.get('playlistLoadFailed'),
        description: l10n.get('playlistLoadFailedDesc'),
        actionLabel: l10n.get('retry'),
        onAction: () => ref.invalidate(playlistDetailProvider(playlistId)),
      ),
    );
  }

  Widget _buildTracks(
    BuildContext context,
    WidgetRef ref,
    PlaylistDetail playlist,
  ) {
    final l10n = AppLocalizations.of(context);
    final tracks = playlist.tracks;
    if (tracks.isEmpty) {
      return RefreshIndicator(
        onRefresh: () => ref.refresh(playlistDetailProvider(playlistId).future),
        child: LayoutBuilder(
          builder: (context, constraints) => SingleChildScrollView(
            physics: const AlwaysScrollableScrollPhysics(),
            child: ConstrainedBox(
              constraints: BoxConstraints(minHeight: constraints.maxHeight),
              child: AppStateView(
                kind: AppStateKind.emptyPlaylist,
                title: l10n.get('emptyPlaylist'),
                description: playlist.canEdit
                    ? l10n.get('emptyPlaylistEditableDesc')
                    : l10n.format('emptyPlaylistReadOnlyDesc', {
                        'owner':
                            playlist.ownerName ??
                            l10n.get('otherFamilyMember'),
                      }),
              ),
            ),
          ),
        ),
      );
    }
    return RefreshIndicator(
      onRefresh: () => ref.refresh(playlistDetailProvider(playlistId).future),
      child: ListView.builder(
        physics: const AlwaysScrollableScrollPhysics(),
        padding: EdgeInsets.zero,
        itemCount: tracks.length + 1,
        itemBuilder: (context, index) {
          if (index == 0) {
            return PlayAllTile(
              count: tracks.length,
              onTap: () {
                ref
                    .read(audioPlayerServiceProvider)
                    .playPlaylist(playlistId, tracks);
              },
            );
          }
          final track = tracks[index - 1];
          return SmartTrackTile(
            track: track,
            playlist: tracks,
            sourcePlaylistId: playlistId,
            onRemoveFromList: playlist.canEdit
                ? () async {
                    try {
                      await ref
                          .read(playlistsProvider.notifier)
                          .removeTrack(playlistId, track.id);
                      if (!context.mounted) return;
                      SnackBarHelper.showSuccess(
                        context,
                        l10n.get('removedFromPlaylist'),
                      );
                    } catch (_) {
                      if (!context.mounted) return;
                      SnackBarHelper.showError(
                        context,
                        l10n.get('operationFailed'),
                      );
                    }
                  }
                : null,
          );
        },
      ),
    );
  }
}
