import 'package:auto_route/auto_route.dart';
import 'package:flutter/material.dart';
import 'package:follow/core/l10n/l10n.dart';
import 'package:follow/core/theme/follow_theme_tokens.dart';
import 'package:follow/features/home/views/favorites_view.dart';
import 'package:follow/features/home/views/recently_played_view.dart';
import 'package:follow/router/app_router.dart';
import 'package:follow/shared/widgets/orbit/form_page.dart';

/// The full listening history behind the first shelf of Home.
@RoutePage()
class RecentlyPlayedPage extends StatelessWidget {
  const RecentlyPlayedPage({super.key});

  @override
  Widget build(BuildContext context) => _HomeListScaffold(
    title: AppLocalizations.of(context).get('recentlyPlayed'),
    child: RecentlyPlayedView(
      plainRows: true,
      onBrowseLibrary: () => context.router.root.navigate(
        const MainShellRoute(children: [LibraryRoute()]),
      ),
    ),
  );
}

/// Every favorite song, behind the favorites shelf of Home.
@RoutePage()
class FavoritesPage extends StatelessWidget {
  const FavoritesPage({super.key});

  @override
  Widget build(BuildContext context) => _HomeListScaffold(
    title: AppLocalizations.of(context).get('favorites'),
    child: const FavoritesView(plainRows: true),
  );
}

class _HomeListScaffold extends StatelessWidget {
  const _HomeListScaffold({required this.title, required this.child});

  final String title;
  final Widget child;

  @override
  Widget build(BuildContext context) => Scaffold(
    backgroundColor: context.followTokens.background,
    body: SafeArea(
      // The list runs on to the bottom of the screen.
      bottom: false,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          FormPageHeader(title: title),
          Expanded(child: child),
        ],
      ),
    ),
  );
}
