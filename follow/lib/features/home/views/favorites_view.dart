import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:follow/core/l10n/l10n.dart';
import 'package:follow/data/providers/audio_provider.dart';
import 'package:follow/data/providers/track_provider.dart';
import 'package:follow/data/providers/api_provider.dart';
import 'package:follow/shared/widgets/smart_track_tile.dart';
import 'package:follow/shared/widgets/play_all_tile.dart';
import 'package:follow/core/utils/snackbar_helper.dart';
import 'package:follow/shared/widgets/loading/app_content_skeleton.dart';
import 'package:follow/shared/widgets/states/app_state_kind.dart';
import 'package:follow/shared/widgets/states/app_state_view.dart';

class FavoritesView extends ConsumerWidget {
  const FavoritesView({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    final favoritesAsync = ref.watch(favoritesProvider);
    return favoritesAsync.when(
      data: (tracks) {
        if (tracks.isEmpty) {
          return RefreshIndicator(
            onRefresh: () => ref.refresh(favoritesProvider.future),
            child: LayoutBuilder(
              builder: (context, constraints) => SingleChildScrollView(
                physics: const AlwaysScrollableScrollPhysics(),
                child: ConstrainedBox(
                  constraints: BoxConstraints(minHeight: constraints.maxHeight),
                  child: AppStateView(
                    kind: AppStateKind.emptyLibrary,
                    title: l10n.get('noFavorites'),
                    description: l10n.get('noFavoritesDesc'),
                  ),
                ),
              ),
            ),
          );
        }
        return RefreshIndicator(
          onRefresh: () => ref.refresh(favoritesProvider.future),
          child: ListView.builder(
            physics: const AlwaysScrollableScrollPhysics(),
            padding: EdgeInsets.zero,
            itemCount: tracks.length + 1,
            itemBuilder: (context, index) {
              if (index == 0) {
                return PlayAllTile(
                  count: tracks.length,
                  onTap: () {
                    ref.read(audioPlayerServiceProvider).playAll(tracks);
                  },
                );
              }
              final track = tracks[index - 1];
              return SmartTrackTile(
                track: track,
                playlist: tracks,
                removeLabel: l10n.get('removeFromFavorites'),
                onRemoveFromList: () async {
                  try {
                    final apiService = ref.read(apiServiceProvider);
                    await apiService.removeFromFavorites(track.id);
                    ref.invalidate(favoritesProvider);
                    if (!context.mounted) return;
                    SnackBarHelper.showSuccess(
                      context,
                      l10n.get('removedFromFavorites'),
                    );
                  } catch (_) {
                    if (!context.mounted) return;
                    SnackBarHelper.showError(
                      context,
                      l10n.get('operationFailed'),
                    );
                  }
                },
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
        title: l10n.get('favoritesLoadFailed'),
        description: l10n.get('favoritesLoadFailedDesc'),
        actionLabel: l10n.get('retry'),
        onAction: () => ref.invalidate(favoritesProvider),
      ),
    );
  }
}
