import 'package:auto_route/auto_route.dart';
import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:follow/core/l10n/l10n.dart';
import 'package:follow/core/network/media_url.dart';
import 'package:follow/data/providers/artist_provider.dart';
import 'package:follow/data/providers/audio_provider.dart';
import 'package:follow/data/providers/track_provider.dart';
import 'package:follow/router/app_router.dart';
import 'package:follow/router/mobile_navigation.dart';
import 'package:follow/shared/widgets/loading/app_content_skeleton.dart';
import 'package:follow/shared/widgets/mini_player.dart';
import 'package:follow/shared/widgets/play_all_tile.dart';
import 'package:follow/shared/widgets/smart_track_tile.dart';
import 'package:follow/shared/widgets/states/app_state_kind.dart';
import 'package:follow/shared/widgets/states/app_state_view.dart';

@RoutePage()
class ArtistDetailPage extends ConsumerWidget {
  const ArtistDetailPage({@PathParam('id') required this.id, super.key});
  final String id;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    final artistAsync = ref.watch(artistProvider(id));
    final tracksAsync = ref.watch(artistTracksProvider(id));
    final currentTrack = ref.watch(currentTrackProvider);
    final isMobile = !usesDesktopNavigation(MediaQuery.sizeOf(context).width);
    final theme = Theme.of(context);
    final artistName = artistAsync.value?.name ?? '';

    return Scaffold(
      bottomNavigationBar: isMobile && currentTrack != null
          ? SafeArea(
              top: false,
              child: MiniPlayer(
                onTap: () => context.router.push(const PlayerRoute()),
              ),
            )
          : null,
      body: CustomScrollView(
        slivers: [
          SliverAppBar(
            pinned: true,
            expandedHeight: 280,
            iconTheme: const IconThemeData(color: Colors.white),
            flexibleSpace: LayoutBuilder(
              builder: (context, constraints) {
                final topPadding = MediaQuery.paddingOf(context).top;
                final collapsedThreshold = kToolbarHeight + topPadding + 24;
                final isCollapsed =
                    constraints.biggest.height <= collapsedThreshold;
                return FlexibleSpaceBar(
                  title: isCollapsed && artistName.isNotEmpty
                      ? Text(
                          artistName,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(color: Colors.white),
                        )
                      : null,
                  background: artistAsync.when(
                    data: (artist) {
                      final coverUri = resolveCoverUri(artist.coverUrl);
                      return Stack(
                        fit: StackFit.expand,
                        children: [
                          if (coverUri != null)
                            CachedNetworkImage(
                              imageUrl: coverUri.toString(),
                              fit: BoxFit.cover,
                              placeholder: (_, __) => Container(
                                color: theme.colorScheme.primaryContainer,
                                child: Icon(
                                  Icons.person,
                                  size: 120,
                                  color: theme.colorScheme.onPrimaryContainer,
                                ),
                              ),
                              errorWidget: (_, __, ___) => Container(
                                color: theme.colorScheme.primaryContainer,
                                child: Icon(
                                  Icons.person,
                                  size: 120,
                                  color: theme.colorScheme.onPrimaryContainer,
                                ),
                              ),
                            )
                          else
                            Container(
                              color: theme.colorScheme.primaryContainer,
                              child: Icon(
                                Icons.person,
                                size: 120,
                                color: theme.colorScheme.onPrimaryContainer,
                              ),
                            ),
                          // Top & bottom gradient scrim for legibility on bright covers
                          DecoratedBox(
                            decoration: BoxDecoration(
                              gradient: LinearGradient(
                                begin: Alignment.topCenter,
                                end: Alignment.bottomCenter,
                                stops: const [0.0, 0.3, 0.6, 1.0],
                                colors: [
                                  Colors.black.withValues(alpha: 0.45),
                                  Colors.transparent,
                                  Colors.transparent,
                                  Colors.black.withValues(alpha: 0.72),
                                ],
                              ),
                            ),
                          ),
                          Positioned(
                            bottom: 16,
                            left: 16,
                            right: 16,
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                Text(
                                  artist.name,
                                  style: const TextStyle(
                                    color: Colors.white,
                                    fontSize: 24,
                                    fontWeight: FontWeight.bold,
                                  ),
                                ),
                                if (artist.bio != null)
                                  Text(
                                    artist.bio!,
                                    style: const TextStyle(
                                      color: Colors.white70,
                                      fontSize: 14,
                                    ),
                                    maxLines: 2,
                                    overflow: TextOverflow.ellipsis,
                                  ),
                              ],
                            ),
                          ),
                        ],
                      );
                    },
                    loading: () => Container(color: theme.colorScheme.surface),
                    error: (_, __) =>
                        Container(color: theme.colorScheme.errorContainer),
                  ),
                );
              },
            ),
          ),
          SliverPadding(
            padding: const EdgeInsets.symmetric(vertical: 16),
            sliver: tracksAsync.when(
              data: (tracks) {
                if (tracks.isEmpty) {
                  return SliverFillRemaining(
                    child: AppStateView(
                      kind: AppStateKind.emptyLibrary,
                      title: l10n.get('noTracks'),
                      description: l10n.get('artistNoTracksDesc'),
                    ),
                  );
                }
                return SliverList.builder(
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
                    return SmartTrackTile(track: track, playlist: tracks);
                  },
                );
              },
              loading: () => const SliverToBoxAdapter(
                child: Padding(
                  padding: EdgeInsets.all(16),
                  child: AppContentSkeleton(itemCount: 4),
                ),
              ),
              error: (e, _) => SliverFillRemaining(
                child: AppStateView(
                  kind: AppStateKind.failure,
                  title: l10n.get('artistTracksLoadFailed'),
                  description: l10n.get('artistTracksLoadFailedDesc'),
                  actionLabel: l10n.get('retry'),
                  onAction: () => ref.invalidate(artistTracksProvider(id)),
                ),
              ),
            ),
          ),
          const SliverPadding(padding: EdgeInsets.only(bottom: 100)),
        ],
      ),
    );
  }
}
