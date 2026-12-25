import 'package:auto_route/auto_route.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:follow/core/l10n/l10n.dart';
import 'package:follow/core/theme/follow_theme_tokens.dart';
import 'package:follow/data/models/track.dart';
import 'package:follow/data/providers/track_filter_provider.dart';
import 'package:follow/data/providers/track_provider.dart';
import 'package:follow/shared/widgets/smart_track_tile.dart';
import 'package:follow/features/library/widgets/artists_tab.dart';
import 'package:follow/features/library/widgets/albums_tab.dart';
import 'package:follow/features/library/widgets/library_racks.dart';
import 'package:follow/features/library/widgets/library_search_box.dart';
import 'package:follow/features/library/widgets/track_filter_bar.dart';
import 'package:follow/router/mobile_navigation.dart';
import 'package:follow/shared/widgets/loading/app_content_skeleton.dart';
import 'package:follow/shared/widgets/section_header.dart';
import 'package:follow/shared/widgets/states/app_state_kind.dart';
import 'package:follow/shared/widgets/states/app_state_view.dart';
import 'package:follow/shared/widgets/surfaces/aurora_background.dart';
import 'package:follow/shared/widgets/surfaces/glass_panel.dart';

@RoutePage()
class LibraryPage extends StatelessWidget {
  const LibraryPage({super.key});

  @override
  Widget build(BuildContext context) =>
      usesDesktopNavigation(MediaQuery.sizeOf(context).width)
      ? const _DesktopLibrary()
      : const LibraryRacks();
}

class _DesktopLibrary extends StatefulWidget {
  const _DesktopLibrary();

  @override
  State<_DesktopLibrary> createState() => _DesktopLibraryState();
}

class _DesktopLibraryState extends State<_DesktopLibrary>
    with SingleTickerProviderStateMixin {
  late TabController _tabController;

  @override
  void initState() {
    super.initState();
    _tabController = TabController(length: 3, vsync: this);
  }

  @override
  void dispose() {
    _tabController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);

    return Scaffold(
      backgroundColor: context.followTokens.background,
      extendBodyBehindAppBar: true,
      body: AuroraBackground(
        child: SafeArea(
          child: Column(
            children: [
              // Custom header
              Padding(
                padding: const EdgeInsets.fromLTRB(20, 16, 20, 16),
                child: Row(
                  children: [
                    Expanded(
                      child: SectionHeader(
                        title: l10n.library,
                        padding: EdgeInsets.zero,
                      ),
                    ),
                    const LibrarySearchBox(),
                  ],
                ),
              ),

              // Tab bar
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 16),
                child: GlassPanel(
                  tier: GlassTier.standard,
                  borderRadius: BorderRadius.circular(
                    context.followTokens.radiusInput,
                  ),
                  child: TabBar(
                    controller: _tabController,
                    labelPadding: EdgeInsets.zero,
                    indicatorSize: TabBarIndicatorSize.tab,
                    dividerColor: Colors.transparent,
                    indicator: BoxDecoration(
                      gradient: LinearGradient(
                        colors: [
                          context.followTokens.brandPrimary,
                          context.followTokens.brandSecondary,
                        ],
                      ),
                      borderRadius: BorderRadius.circular(10),
                    ),
                    labelColor: context.followTokens.onBrandPrimary,
                    unselectedLabelColor: context.followTokens.textSecondary,
                    labelStyle: const TextStyle(
                      fontSize: 14,
                      fontWeight: FontWeight.w600,
                    ),
                    unselectedLabelStyle: const TextStyle(
                      fontSize: 14,
                      fontWeight: FontWeight.w500,
                    ),
                    tabs: [
                      Tab(text: l10n.tracks),
                      Tab(text: l10n.artists),
                      Tab(text: l10n.albums),
                    ],
                  ),
                ),
              ),

              const SizedBox(height: 16),

              // Tab content
              Expanded(
                child: TabBarView(
                  controller: _tabController,
                  children: [
                    const Column(
                      children: [
                        TrackFilterBar(),
                        Expanded(child: LibraryTracks()),
                      ],
                    ),
                    const ArtistsTab(),
                    const AlbumsTab(),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Every track of the library, loading the next page near the end.
class LibraryTracks extends ConsumerWidget {
  const LibraryTracks({
    super.key,
    this.padding = const EdgeInsets.only(bottom: 100),
    this.itemBuilder = _tile,
  });

  final EdgeInsets padding;
  final Widget Function(List<Track> tracks, int index) itemBuilder;

  static Widget _tile(List<Track> tracks, int index) =>
      SmartTrackTile(track: tracks[index], playlist: tracks);

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    final tracksAsync = ref.watch(tracksProvider);
    return tracksAsync.when(
      data: (tracks) {
        final notifier = ref.read(tracksProvider.notifier);
        if (tracks.isEmpty) {
          final filtered = ref.watch(
            trackFilterProvider.select((filter) => filter.hidesTracks),
          );
          return RefreshIndicator(
            onRefresh: notifier.refresh,
            child: LayoutBuilder(
              builder: (context, constraints) => SingleChildScrollView(
                physics: const AlwaysScrollableScrollPhysics(),
                child: ConstrainedBox(
                  constraints: BoxConstraints(minHeight: constraints.maxHeight),
                  // On phones the dock covers the bottom of the list.
                  child: SafeArea(
                    top: false,
                    child: filtered
                        ? AppStateView(
                            kind: AppStateKind.noResults,
                            title: l10n.get('noMatchingSongs'),
                            description: l10n.get('noMatchingSongsDesc'),
                            actionLabel: l10n.get('clearFilter'),
                            onAction: ref
                                .read(trackFilterProvider.notifier)
                                .clearFilters,
                          )
                        : AppStateView(
                            kind: AppStateKind.emptyLibrary,
                            title: l10n.get('noTracks'),
                            description: l10n.get('noTracksDesc'),
                          ),
                  ),
                ),
              ),
            ),
          );
        }
        final hasMore = notifier.hasMore;
        final hasLoadMoreError = notifier.hasLoadMoreError;
        return NotificationListener<ScrollNotification>(
          onNotification: (notification) {
            if (notification.metrics.axis == Axis.vertical &&
                notification.metrics.extentAfter < 400 &&
                hasMore &&
                !hasLoadMoreError) {
              notifier.loadMore();
            }
            return false;
          },
          child: RefreshIndicator(
            onRefresh: notifier.refresh,
            child: ListView.builder(
              padding: padding,
              itemCount: tracks.length + (hasMore ? 1 : 0),
              itemBuilder: (context, index) {
                if (index == tracks.length) {
                  if (hasLoadMoreError) {
                    return Padding(
                      padding: const EdgeInsets.symmetric(vertical: 16),
                      child: Center(
                        child: TextButton.icon(
                          onPressed: () => notifier.loadMore(retry: true),
                          icon: const Icon(Icons.refresh, size: 18),
                          label: Text(l10n.get('retry')),
                        ),
                      ),
                    );
                  }
                  return const Padding(
                    padding: EdgeInsets.symmetric(vertical: 20),
                    child: Center(
                      child: CircularProgressIndicator(strokeWidth: 2),
                    ),
                  );
                }
                return itemBuilder(tracks, index);
              },
            ),
          ),
        );
      },
      // Cut off, rather than too tall, on a phone held sideways.
      loading: () => const SingleChildScrollView(
        physics: NeverScrollableScrollPhysics(),
        padding: EdgeInsets.all(16),
        child: AppContentSkeleton(),
      ),
      error: (e, _) => SafeArea(
        top: false,
        child: AppStateView(
          kind: AppStateKind.failure,
          title: l10n.get('libraryLoadFailed'),
          description: l10n.get('libraryLoadFailedDesc'),
          actionLabel: l10n.get('retry'),
          onAction: () => ref.read(tracksProvider.notifier).refresh(),
        ),
      ),
    );
  }
}
