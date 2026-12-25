import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:follow/core/l10n/l10n.dart';
import 'package:follow/data/models/track.dart';
import 'package:follow/data/providers/audio_provider.dart';
import 'package:follow/data/providers/history_provider.dart';
import 'package:follow/data/providers/api_provider.dart';
import 'package:follow/router/player_navigation.dart';
import 'package:follow/shared/widgets/orbit/record_shelf.dart';
import 'package:follow/shared/widgets/orbit/shelf_page.dart';
import 'package:follow/shared/widgets/orbit/song_row.dart';
import 'package:follow/shared/widgets/smart_track_tile.dart';
import 'package:follow/shared/widgets/play_all_tile.dart';
import 'package:follow/core/utils/snackbar_helper.dart';
import 'package:follow/shared/widgets/loading/app_content_skeleton.dart';
import 'package:follow/shared/widgets/states/app_state_kind.dart';
import 'package:follow/shared/widgets/states/app_state_view.dart';

class RecentlyPlayedView extends ConsumerWidget {
  const RecentlyPlayedView({
    super.key,
    required this.onBrowseLibrary,
    this.plainRows = false,
  });

  /// Lists the songs in plain rows, like the library on phones.
  final bool plainRows;

  final VoidCallback onBrowseLibrary;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);

    Future<void> remove(Track track) async {
      try {
        final apiService = ref.read(apiServiceProvider);
        await apiService.removeFromHistory(track.id);
        ref.invalidate(historyProvider);
        if (!context.mounted) return;
        SnackBarHelper.showSuccess(context, l10n.get('removedFromHistory'));
      } catch (_) {
        if (!context.mounted) return;
        SnackBarHelper.showError(context, l10n.get('operationFailed'));
      }
    }

    final historyAsync = ref.watch(historyProvider);
    return historyAsync.when(
      data: (tracks) {
        if (tracks.isEmpty) {
          return RefreshIndicator(
            onRefresh: () => ref.refresh(historyProvider.future),
            child: LayoutBuilder(
              builder: (context, constraints) => SingleChildScrollView(
                physics: const AlwaysScrollableScrollPhysics(),
                child: ConstrainedBox(
                  constraints: BoxConstraints(minHeight: constraints.maxHeight),
                  child: AppStateView(
                    kind: AppStateKind.nothingPlaying,
                    title: l10n.get('noPlayHistory'),
                    description: l10n.get('noPlayHistoryDesc'),
                    actionLabel: l10n.get('browseLibrary'),
                    onAction: onBrowseLibrary,
                  ),
                ),
              ),
            ),
          );
        }
        return RefreshIndicator(
          onRefresh: () => ref.refresh(historyProvider.future),
          child: ListView.builder(
            physics: const AlwaysScrollableScrollPhysics(),
            padding: plainRows
                ? EdgeInsets.only(
                    bottom: MediaQuery.paddingOf(context).bottom + 24,
                  )
                : EdgeInsets.zero,
            itemCount: tracks.length + 1,
            itemBuilder: (context, index) {
              if (index == 0) {
                void playAll() =>
                    ref.read(audioPlayerServiceProvider).playAll(tracks);
                if (plainRows) {
                  return Padding(
                    padding: const EdgeInsets.fromLTRB(
                      recordShelfPadding,
                      8,
                      recordShelfPadding,
                      16,
                    ),
                    child: PlayAllRow(count: tracks.length, onPlay: playAll),
                  );
                }
                return PlayAllTile(count: tracks.length, onTap: playAll);
              }
              final track = tracks[index - 1];
              if (plainRows) {
                return SongRow(
                  track: track,
                  onPlay: () => playTrackAndOpenPlayer(
                    context,
                    play: () => ref
                        .read(audioPlayerServiceProvider)
                        .playAll(tracks, startIndex: index - 1),
                  ),
                  removeLabel: l10n.get('removeFromHistory'),
                  onRemove: () => remove(track),
                );
              }
              return SmartTrackTile(
                track: track,
                playlist: tracks,
                removeLabel: l10n.get('removeFromHistory'),
                onRemoveFromList: () => remove(track),
              );
            },
          ),
        );
      },
      loading: () => const Padding(
        padding: EdgeInsets.all(16),
        child: AppContentSkeleton(),
      ),
      error: (e, _) => AppStateView(
        kind: AppStateKind.failure,
        title: l10n.get('historyLoadFailed'),
        description: l10n.get('historyLoadFailedDesc'),
        actionLabel: l10n.get('retry'),
        onAction: () => ref.invalidate(historyProvider),
      ),
    );
  }
}
