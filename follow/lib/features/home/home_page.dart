import 'package:auto_route/auto_route.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter/services.dart';
import 'package:follow/core/l10n/l10n.dart';
import 'package:follow/core/theme/follow_theme_tokens.dart';
import 'package:follow/core/theme/player_palette.dart';
import 'package:follow/core/theme/player_palette_provider.dart';
import 'package:follow/data/models/track.dart';
import 'package:follow/data/providers/auth_provider.dart';
import 'package:follow/data/providers/history_provider.dart';
import 'package:follow/data/providers/playlist_provider.dart';
import 'package:follow/features/home/widgets/home_aurora_header.dart';
import 'package:follow/features/home/views/favorites_view.dart';
import 'package:follow/features/home/views/playlist_view.dart';
import 'package:follow/features/home/views/recently_played_view.dart';
import 'package:follow/features/home/widgets/home_racks.dart';
import 'package:follow/router/app_router.dart';
import 'package:follow/router/mobile_navigation.dart';
import 'package:follow/shared/widgets/app_logo.dart';
import 'package:follow/shared/widgets/create_playlist_dialog.dart';
import 'package:follow/shared/widgets/surfaces/aurora_background.dart';
import 'package:follow/shared/widgets/user_avatar.dart';

class HomeScrollSafeArea extends StatelessWidget {
  const HomeScrollSafeArea({super.key, required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) {
    final brightness = Theme.of(context).brightness;
    return AnnotatedRegion<SystemUiOverlayStyle>(
      value: SystemUiOverlayStyle(
        statusBarColor: Colors.transparent,
        statusBarIconBrightness: brightness == Brightness.dark
            ? Brightness.light
            : Brightness.dark,
        statusBarBrightness: brightness,
      ),
      child: child,
    );
  }
}

const homeHeaderFlexibleSpaceKey = ValueKey(
  'home-collapsing-header-flexible-space',
);
const homePinnedTabSurfaceKey = ValueKey('home-pinned-tab-surface');
const homePinnedStatusSurfaceKey = ValueKey('home-pinned-status-surface');

double _pinnedChromeProgress(double collapseProgress) => Curves.easeOut
    .transform(((collapseProgress - 0.62) / 0.38).clamp(0.0, 1.0));

class HomeHeaderSnapScrollPhysics extends ScrollPhysics {
  const HomeHeaderSnapScrollPhysics({
    required this.collapseRange,
    this.snapThreshold = 0.4,
    super.parent,
  });

  final double collapseRange;
  final double snapThreshold;

  @override
  HomeHeaderSnapScrollPhysics applyTo(ScrollPhysics? ancestor) {
    return HomeHeaderSnapScrollPhysics(
      collapseRange: collapseRange,
      snapThreshold: snapThreshold,
      parent: buildParent(ancestor),
    );
  }

  @override
  Simulation? createBallisticSimulation(
    ScrollMetrics position,
    double velocity,
  ) {
    final pixels = position.pixels;
    if (position.outOfRange ||
        collapseRange <= 0 ||
        pixels <= 0 ||
        pixels >= collapseRange) {
      return super.createBallisticSimulation(position, velocity);
    }

    final tolerance = toleranceFor(position);
    final target = velocity.abs() > tolerance.velocity * 24
        ? velocity > 0
              ? collapseRange
              : 0.0
        : pixels < collapseRange * snapThreshold
        ? 0.0
        : collapseRange;

    return ScrollSpringSimulation(
      spring,
      pixels,
      target,
      velocity,
      tolerance: tolerance,
    );
  }
}

class HomeCollapsingHeader extends StatelessWidget {
  const HomeCollapsingHeader({
    required this.expandedHeight,
    required this.heroBuilder,
    required this.tabs,
    super.key,
  });

  static const collapsedHeight = 48.0;

  final double expandedHeight;
  final Widget Function(double collapseProgress) heroBuilder;
  final Widget tabs;

  @override
  Widget build(BuildContext context) {
    final topInset = MediaQuery.paddingOf(context).top;
    final effectiveExpandedHeight = expandedHeight + topInset;
    final effectiveCollapsedHeight = collapsedHeight + topInset;
    return SliverAppBar(
      automaticallyImplyLeading: false,
      toolbarHeight: 0,
      expandedHeight: expandedHeight,
      pinned: true,
      floating: false,
      elevation: 0,
      scrolledUnderElevation: 0,
      backgroundColor: Colors.transparent,
      surfaceTintColor: Colors.transparent,
      flexibleSpace: LayoutBuilder(
        builder: (context, constraints) {
          final settings = context
              .dependOnInheritedWidgetOfExactType<FlexibleSpaceBarSettings>();
          final currentExtent =
              settings?.currentExtent ?? constraints.maxHeight;
          final range = effectiveExpandedHeight - effectiveCollapsedHeight;
          final progress = range <= 0
              ? 1.0
              : ((effectiveExpandedHeight - currentExtent) / range).clamp(
                  0.0,
                  1.0,
                );
          final pinnedChromeProgress = _pinnedChromeProgress(progress);
          return SizedBox.expand(
            key: homeHeaderFlexibleSpaceKey,
            child: Stack(
              fit: StackFit.expand,
              children: [
                heroBuilder(progress),
                Positioned(
                  top: 0,
                  left: 0,
                  right: 0,
                  height: topInset,
                  child: IgnorePointer(
                    child: ColoredBox(
                      key: homePinnedStatusSurfaceKey,
                      color: context.followTokens.surface.withValues(
                        alpha: pinnedChromeProgress,
                      ),
                    ),
                  ),
                ),
              ],
            ),
          );
        },
      ),
      bottom: PreferredSize(
        preferredSize: const Size.fromHeight(collapsedHeight),
        child: _PinnedTabSurface(child: tabs),
      ),
    );
  }
}

class _PinnedTabSurface extends StatelessWidget {
  const _PinnedTabSurface({required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) {
    final settings = context
        .dependOnInheritedWidgetOfExactType<FlexibleSpaceBarSettings>();
    final range = (settings?.maxExtent ?? 1) - (settings?.minExtent ?? 0);
    final progress = range <= 0
        ? 1.0
        : (((settings?.maxExtent ?? 1) - (settings?.currentExtent ?? 1)) /
                  range)
              .clamp(0.0, 1.0);
    final pinnedChromeProgress = _pinnedChromeProgress(progress);
    final tokens = context.followTokens;

    return DecoratedBox(
      key: homePinnedTabSurfaceKey,
      decoration: BoxDecoration(
        color: tokens.surface.withValues(alpha: pinnedChromeProgress),
        border: Border(
          bottom: BorderSide(
            color: tokens.textPrimary.withValues(
              alpha: 0.08 * pinnedChromeProgress,
            ),
            width: 0.5,
          ),
        ),
      ),
      child: SizedBox(
        height: HomeCollapsingHeader.collapsedHeight,
        child: child,
      ),
    );
  }
}

@RoutePage()
class HomePage extends StatelessWidget {
  const HomePage({super.key});

  @override
  Widget build(BuildContext context) =>
      usesDesktopNavigation(MediaQuery.sizeOf(context).width)
      ? const _DesktopHome()
      : const HomeRacks();
}

class _DesktopHome extends ConsumerStatefulWidget {
  const _DesktopHome();

  @override
  ConsumerState<_DesktopHome> createState() => _DesktopHomeState();
}

class _DesktopHomeState extends ConsumerState<_DesktopHome>
    with TickerProviderStateMixin {
  late TabController _tabController;
  int _tabCount = 2; // Initial: Recently Played + Favorites
  final List<TabController> _pendingDisposeControllers = [];

  @override
  void initState() {
    super.initState();
    final initialPlaylists = ref.read(playlistsProvider).value ?? const [];
    _tabCount = 2 + initialPlaylists.length;
    _tabController = TabController(length: _tabCount, vsync: this);
  }

  @override
  void dispose() {
    for (final controller in _pendingDisposeControllers) {
      controller.dispose();
    }
    _pendingDisposeControllers.clear();
    _tabController.dispose();
    super.dispose();
  }

  void _syncTabController(int newCount) {
    if (newCount == _tabCount) return;
    final oldController = _tabController;
    final oldIndex = oldController.index;
    final nextController = TabController(
      length: newCount,
      vsync: this,
      initialIndex: oldIndex >= newCount ? 0 : oldIndex,
    );
    _pendingDisposeControllers.add(oldController);
    setState(() {
      _tabController = nextController;
      _tabCount = newCount;
    });
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (_pendingDisposeControllers.remove(oldController)) {
        oldController.dispose();
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final theme = Theme.of(context);
    final user = ref.watch(currentUserProvider);
    final playlistsAsync = ref.watch(playlistsProvider);
    ref.listen<AsyncValue<List<Playlist>>>(playlistsProvider, (_, next) {
      final count = 2 + (next.value?.length ?? 0);
      _syncTabController(count);
    });

    final playlists = playlistsAsync.value ?? const <Playlist>[];
    final displayedPlaylists = playlists
        .take((_tabCount - 2).clamp(0, playlists.length))
        .toList(growable: false);
    final recentTracks = ref.watch(historyProvider).value;
    final headerTrack = recentTracks == null || recentTracks.isEmpty
        ? null
        : recentTracks.first;
    final headerPaletteAsync = ref.watch(
      playerPaletteProvider(
        PlayerPaletteRequest.fromTrack(headerTrack, theme.brightness),
      ),
    );
    final headerPalette =
        headerPaletteAsync.value ??
        PlayerPalette.fallback(
          brightness: theme.brightness,
          tokens: context.followTokens,
        );

    return Scaffold(
      backgroundColor: context.followTokens.background,
      extendBodyBehindAppBar: true,
      body: AuroraBackground(
        child: HomeScrollSafeArea(
          child: NestedScrollView(
            physics: const HomeHeaderSnapScrollPhysics(collapseRange: 160),
            headerSliverBuilder: (context, innerBoxIsScrolled) {
              return [
                HomeCollapsingHeader(
                  expandedHeight: 208,
                  heroBuilder: (collapseProgress) => HomeAuroraHeader(
                    palette: headerPalette,
                    usesBrandFallback:
                        headerTrack == null || headerPaletteAsync.value == null,
                    collapseProgress: collapseProgress,
                    title: user != null
                        ? l10n.format('helloUser', {'name': user.username})
                        : l10n.get('welcome'),
                    subtitle: l10n.get('homeSubtitle'),
                    leading: const AppLogo(),
                    trailing: user == null
                        ? const SizedBox.shrink()
                        : UserAvatar(user: user),
                  ),
                  tabs: Row(
                    children: [
                      Expanded(
                        child: TabBar(
                          controller: _tabController,
                          isScrollable: true,
                          tabAlignment: TabAlignment.start,
                          dividerColor: Colors.transparent,
                          indicatorColor: context.followTokens.brandPrimary,
                          labelColor: theme.colorScheme.primary,
                          unselectedLabelColor:
                              context.followTokens.textSecondary,
                          tabs: [
                            Tab(text: l10n.get('recentlyPlayed')),
                            Tab(text: l10n.get('favorites')),
                            ...displayedPlaylists.map((p) => Tab(text: p.name)),
                          ],
                        ),
                      ),
                      if (playlistsAsync.isLoading)
                        const Padding(
                          padding: EdgeInsets.symmetric(horizontal: 8),
                          child: SizedBox(
                            width: 16,
                            height: 16,
                            child: CircularProgressIndicator(strokeWidth: 2),
                          ),
                        )
                      else if (playlistsAsync.hasError)
                        IconButton(
                          icon: Icon(
                            Icons.refresh_rounded,
                            size: 20,
                            color: context.followTokens.error,
                          ),
                          tooltip: l10n.get('playlistsLoadFailedRetry'),
                          onPressed: () => ref.invalidate(playlistsProvider),
                        ),
                      IconButton(
                        icon: const Icon(Icons.add),
                        tooltip: l10n.get('createPlaylist'),
                        onPressed: () => showCreatePlaylistDialog(
                          context,
                          onCreate: (name) =>
                              ref.read(playlistsProvider.notifier).create(name),
                        ),
                      ),
                      const SizedBox(width: 8),
                    ],
                  ),
                ),
              ];
            },
            body: TabBarView(
              controller: _tabController,
              children: [
                RecentlyPlayedView(
                  onBrowseLibrary: () {
                    AutoTabsRouter.of(context).navigate(const LibraryRoute());
                  },
                ),
                const FavoritesView(),
                ...displayedPlaylists.map(
                  (p) => PlaylistView(key: ValueKey(p.id), playlistId: p.id),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
