import 'dart:async';

import 'package:auto_route/auto_route.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:follow/core/l10n/l10n.dart';
import 'package:follow/core/theme/follow_theme_tokens.dart';
import 'package:follow/shared/widgets/offline_banner.dart';
import 'package:follow/shared/widgets/orbit/orbit_dock.dart';
import 'package:follow/shared/widgets/desktop_player_bar.dart';
import 'package:follow/data/providers/audio_provider.dart';
import 'package:follow/data/services/api/api_client.dart';
import 'package:follow/data/providers/lyrics_provider.dart';
import 'package:follow/data/providers/playlist_provider.dart';
import 'package:follow/features/home/views/playlist_view.dart';
import 'package:follow/features/home/widgets/playlist_shelf_page.dart';
import 'package:follow/features/player/lyrics_overlay.dart';
import 'package:follow/router/app_page_route.dart';
import 'package:follow/router/mobile_navigation.dart';
import 'package:follow/router/player_navigation.dart';

// Import actual page implementations
import 'package:follow/features/home/home_page.dart';
import 'package:follow/features/home/home_list_pages.dart';
import 'package:follow/features/library/library_page.dart';
import 'package:follow/features/search/search_page.dart';
import 'package:follow/features/downloads/downloads_page.dart';
import 'package:follow/features/settings/settings_page.dart';
import 'package:follow/features/auth/login_page.dart';
import 'package:follow/features/player/player_page.dart';
import 'package:follow/features/library/album_detail_page.dart';
import 'package:follow/features/library/artist_detail_page.dart';

part 'app_router.gr.dart';

@AutoRouterConfig(replaceInRouteName: 'Page|Screen,Route')
class AppRouter extends RootStackRouter {
  @override
  RouteType get defaultRouteType => _pageRouteType;

  static final _pageRouteType = RouteType.custom(
    customRouteBuilder: buildAppPageRoute,
  );

  bool _openingLogin = false;

  /// Clears every page and shows the login page, unless it is there already.
  ///
  /// The guard and the app both ask for it when a signed-out app starts, in
  /// the same moment, so the second call must not open another one.
  void showLogin() {
    if (_openingLogin || current.name == LoginRoute.name) return;
    _openingLogin = true;
    unawaited(
      replaceAll([
        const LoginRoute(),
      ]).whenComplete(() => _openingLogin = false),
    );
  }

  @override
  List<AutoRoute> get routes => [
    AutoRoute(page: LoginRoute.page, path: '/login'),
    AutoRoute(
      page: MainShellRoute.page,
      path: '/',
      initial: true,
      guards: [AuthGuard()],
      children: [
        AutoRoute(page: HomeRoute.page, path: 'home', initial: true),
        AutoRoute(page: LibraryRoute.page, path: 'library'),
        AutoRoute(page: DownloadsRoute.page, path: 'downloads'),
        AutoRoute(page: SettingsRoute.page, path: 'settings'),
      ],
    ),
    AutoRoute(page: SearchRoute.page, path: '/search', guards: [AuthGuard()]),
    CustomRoute(
      page: PlayerRoute.page,
      path: '/player',
      guards: [AuthGuard()],
      transitionsBuilder: buildPlayerRouteTransition,
      duration: const Duration(milliseconds: 300),
      reverseDuration: const Duration(milliseconds: 240),
      opaque: true,
      barrierDismissible: false,
    ),
    AutoRoute(
      page: RecentlyPlayedRoute.page,
      path: '/recent',
      guards: [AuthGuard()],
    ),
    AutoRoute(
      page: FavoritesRoute.page,
      path: '/favorites',
      guards: [AuthGuard()],
    ),
    AutoRoute(
      page: PlaylistDetailRoute.page,
      path: '/playlist/:id',
      guards: [AuthGuard()],
    ),
    AutoRoute(
      page: ArtistDetailRoute.page,
      path: '/artist/:id',
      guards: [AuthGuard()],
    ),
    AutoRoute(
      page: AlbumDetailRoute.page,
      path: '/album/:id',
      guards: [AuthGuard()],
    ),
  ];
}

class AuthGuard extends AutoRouteGuard {
  @override
  void onNavigation(NavigationResolver resolver, StackRouter router) async {
    final tokens = await ApiClient.tokenStore.readTokens();

    if (tokens != null && tokens.accessToken.isNotEmpty) {
      resolver.next(true);
    } else {
      resolver.next(false);
      (router.root as AppRouter).showLogin();
    }
  }
}

// ============ Responsive Main Shell ============

@RoutePage()
class MainShellPage extends ConsumerStatefulWidget {
  const MainShellPage({super.key});

  @override
  ConsumerState<MainShellPage> createState() => _MainShellPageState();
}

class _MainShellPageState extends ConsumerState<MainShellPage> {
  @override
  Widget build(BuildContext context) {
    final width = MediaQuery.of(context).size.width;
    final isDesktop = usesDesktopNavigation(width);

    return AutoTabsRouter(
      // Fading a tab in would show its glass panels half transparent.
      duration: Duration.zero,
      routes: [
        for (final destination in mobileNavigationDestinations)
          _routeForDestination(destination),
      ],
      builder: (context, child) {
        final tabsRouter = AutoTabsRouter.of(context);
        if (isDesktop) {
          return _DesktopShell(tabsRouter: tabsRouter, child: child);
        }
        return _MobileShell(tabsRouter: tabsRouter, child: child);
      },
    );
  }
}

/// Hides the soft keyboard from nested scaffolds, which would otherwise
/// subtract its full height even though the shell already ends above it.
class _IgnoreKeyboardInsets extends StatelessWidget {
  const _IgnoreKeyboardInsets({required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) => MediaQuery.removeViewInsets(
    context: context,
    removeBottom: true,
    child: child,
  );
}

// ============ Mobile Layout (Bottom Navigation) ============

class _MobileShell extends StatelessWidget {
  const _MobileShell({required this.tabsRouter, required this.child});

  final TabsRouter tabsRouter;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);

    return Scaffold(
      // Text fields live in dialogs or on their own routes. Ignoring the
      // keyboard here keeps the shell still while a route above it closes.
      resizeToAvoidBottomInset: false,
      // The pages scroll behind the curved corners of the dock.
      extendBody: true,
      body: _IgnoreKeyboardInsets(child: child),
      bottomNavigationBar: SafeArea(
        top: false,
        // The dock reaches the screen edge and pads its own content.
        bottom: false,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const OfflineBanner(floating: true),
            OrbitDock(
              selectedIndex: tabsRouter.activeIndex,
              onSelected: tabsRouter.setActiveIndex,
              items: [
                for (final destination in mobileNavigationDestinations)
                  OrbitDockItem(
                    icon: _dockIconForDestination(destination),
                    label: _labelForDestination(destination, l10n),
                  ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

// ============ Desktop Layout (Sidebar Navigation) ============

class _DesktopShell extends ConsumerWidget {
  const _DesktopShell({required this.tabsRouter, required this.child});

  final TabsRouter tabsRouter;
  final Widget child;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    final theme = Theme.of(context);
    final tokens = context.followTokens;
    final currentTrack = ref.watch(currentTrackProvider);
    final width = MediaQuery.of(context).size.width;
    final isExpanded = width >= 1200;

    return Scaffold(
      resizeToAvoidBottomInset: false,
      body: Row(
        children: [
          // Sidebar
          NavigationRail(
            extended: isExpanded,
            minWidth: tokens.minimumTapTarget + tokens.spacing[4],
            minExtendedWidth: 200,
            selectedIndex: tabsRouter.activeIndex,
            onDestinationSelected: (index) {
              // Hide lyrics overlay when navigating
              ref.read(lyricsOverlayVisibleProvider.notifier).hide();
              tabsRouter.setActiveIndex(index);
            },
            leading: Padding(
              padding: const EdgeInsets.symmetric(vertical: 16),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(
                    Icons.music_note,
                    color: theme.colorScheme.primary,
                    size: 32,
                  ),
                  if (isExpanded) ...[
                    const SizedBox(width: 8),
                    Text(
                      'Follow',
                      style: theme.textTheme.titleLarge?.copyWith(
                        fontWeight: FontWeight.bold,
                      ),
                    ),
                  ],
                ],
              ),
            ),
            destinations: [
              for (final destination in mobileNavigationDestinations)
                NavigationRailDestination(
                  icon: Icon(_iconForDestination(destination)),
                  selectedIcon: Icon(_selectedIconForDestination(destination)),
                  label: Text(_labelForDestination(destination, l10n)),
                ),
            ],
          ),
          // Vertical divider
          VerticalDivider(
            width: 1,
            thickness: 1,
            color: theme.colorScheme.outlineVariant,
          ),
          // Main content
          Expanded(
            child: Stack(
              children: [
                Column(
                  children: [
                    Expanded(child: _IgnoreKeyboardInsets(child: child)),
                    const OfflineBanner(),
                    // Bottom player bar for desktop
                    if (currentTrack != null)
                      DesktopPlayerBar(currentTrack: currentTrack),
                  ],
                ),
                // Lyrics overlay
                Consumer(
                  builder: (context, ref, _) {
                    final showOverlay = ref.watch(lyricsOverlayVisibleProvider);
                    if (!showOverlay) return const SizedBox.shrink();
                    return LyricsOverlay(
                      onClose: () {
                        ref.read(lyricsOverlayVisibleProvider.notifier).hide();
                      },
                    );
                  },
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

PageRouteInfo<void> _routeForDestination(
  MobileNavigationDestination destination,
) {
  return switch (destination) {
    MobileNavigationDestination.home => const HomeRoute(),
    MobileNavigationDestination.library => const LibraryRoute(),
    MobileNavigationDestination.downloads => const DownloadsRoute(),
    MobileNavigationDestination.settings => const SettingsRoute(),
  };
}

OrbitDockIcon _dockIconForDestination(MobileNavigationDestination destination) {
  return switch (destination) {
    MobileNavigationDestination.home => OrbitDockIcon.home,
    MobileNavigationDestination.library => OrbitDockIcon.library,
    MobileNavigationDestination.downloads => OrbitDockIcon.downloads,
    MobileNavigationDestination.settings => OrbitDockIcon.settings,
  };
}

IconData _iconForDestination(MobileNavigationDestination destination) {
  return switch (destination) {
    MobileNavigationDestination.home => Icons.home_outlined,
    MobileNavigationDestination.library => Icons.library_music_outlined,
    MobileNavigationDestination.downloads => Icons.download_outlined,
    MobileNavigationDestination.settings => Icons.settings_outlined,
  };
}

IconData _selectedIconForDestination(MobileNavigationDestination destination) {
  return switch (destination) {
    MobileNavigationDestination.home => Icons.home,
    MobileNavigationDestination.library => Icons.library_music,
    MobileNavigationDestination.downloads => Icons.download,
    MobileNavigationDestination.settings => Icons.settings,
  };
}

String _labelForDestination(
  MobileNavigationDestination destination,
  AppLocalizations l10n,
) {
  return switch (destination) {
    MobileNavigationDestination.home => l10n.home,
    MobileNavigationDestination.library => l10n.library,
    MobileNavigationDestination.downloads => l10n.downloads,
    MobileNavigationDestination.settings => l10n.settings,
  };
}

// ============ Detail Pages ============

@RoutePage()
class PlaylistDetailPage extends StatelessWidget {
  const PlaylistDetailPage({@PathParam('id') required this.id, super.key});
  final String id;

  @override
  Widget build(BuildContext context) {
    void leave() {
      if (context.mounted) context.router.maybePop();
    }

    return usesDesktopNavigation(MediaQuery.sizeOf(context).width)
        ? _DesktopPlaylist(id: id, onDeleted: leave)
        : PlaylistShelfPage(id: id, onDeleted: leave);
  }
}

class _DesktopPlaylist extends ConsumerWidget {
  const _DesktopPlaylist({required this.id, required this.onDeleted});
  final String id;
  final VoidCallback onDeleted;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    final playlistName = ref.watch(
      playlistDetailProvider(id).select((value) => value.value?.name),
    );
    final currentTrack = ref.watch(currentTrackProvider);
    final showDesktopLyrics = ref.watch(lyricsOverlayVisibleProvider);

    return Scaffold(
      resizeToAvoidBottomInset: false,
      appBar: AppBar(title: Text(playlistName ?? l10n.playlists)),
      bottomNavigationBar: currentTrack == null
          ? null
          : DesktopPlayerBar(currentTrack: currentTrack),
      body: Stack(
        children: [
          PlaylistView(playlistId: id, onDeleted: onDeleted),
          if (showDesktopLyrics)
            LyricsOverlay(
              onClose: () =>
                  ref.read(lyricsOverlayVisibleProvider.notifier).hide(),
            ),
        ],
      ),
    );
  }
}
