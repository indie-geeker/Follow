import 'package:auto_route/auto_route.dart';
import 'package:flutter/material.dart';
import 'package:follow/core/l10n/l10n.dart';
import 'package:follow/core/theme/follow_theme_tokens.dart';
import 'package:follow/router/app_router.dart';
import 'package:follow/shared/widgets/orbit/now_playing_ring.dart';

/// The way to the player and to search, at the end of a tab's header.
class OrbitHeaderActions extends StatelessWidget {
  const OrbitHeaderActions({super.key});

  @override
  Widget build(BuildContext context) => Row(
    mainAxisSize: MainAxisSize.min,
    children: [
      const PlayerRingButton(),
      const SizedBox(width: 6),
      IconButton(
        tooltip: AppLocalizations.of(context).search,
        color: context.followTokens.textPrimary,
        icon: const Icon(Icons.search_rounded, size: 28),
        onPressed: () => context.router.root.push(const SearchRoute()),
      ),
      const SizedBox(width: 12),
    ],
  );
}

/// The ring in a header that opens the player.
class PlayerRingButton extends StatelessWidget {
  const PlayerRingButton({super.key});

  @override
  Widget build(BuildContext context) => Semantics(
    // Its own node, so it is not read together with the page title.
    container: true,
    child: NowPlayingRing(
      onTap: () => context.router.push(const PlayerRoute()),
    ),
  );
}
