import 'package:auto_route/auto_route.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:follow/core/l10n/l10n.dart';
import 'package:follow/core/theme/follow_theme_tokens.dart';
import 'package:follow/data/models/track.dart';
import 'package:follow/data/providers/audio_provider.dart';
import 'package:follow/data/providers/auth_provider.dart';
import 'package:follow/data/providers/history_provider.dart';
import 'package:follow/data/providers/playlist_provider.dart';
import 'package:follow/data/providers/track_provider.dart';
import 'package:follow/features/home/home_page.dart';
import 'package:follow/router/app_router.dart';
import 'package:follow/router/player_navigation.dart';
import 'package:follow/shared/widgets/create_playlist_dialog.dart';
import 'package:follow/shared/widgets/orbit/orbit_header_actions.dart';
import 'package:follow/shared/widgets/orbit/record_rack.dart';
import 'package:follow/shared/widgets/orbit/record_shelf.dart';
import 'package:follow/shared/widgets/surfaces/app_sheet.dart';
import 'package:follow/shared/widgets/track_options_sheet.dart';

const _recentRowHeight = 126.0;
const _recentCoverSize = 122.0;

/// The greeting key for an hour of the day.
String greetingKeyForHour(int hour) => switch (hour) {
  >= 5 && < 12 => 'goodMorning',
  >= 12 && < 18 => 'goodAfternoon',
  _ => 'goodEvening',
};

/// Home on phones: shelves of records for the history, favorites and playlists.
class HomeRacks extends ConsumerWidget {
  const HomeRacks({super.key});

  Future<void> _refresh(WidgetRef ref) async {
    ref.invalidate(playlistDetailProvider);
    // Each shelf shows its own failure, so none may end the others here.
    await Future.wait([
      ref.refresh(historyProvider.future).then<void>((_) {}, onError: (_) {}),
      ref.refresh(favoritesProvider.future).then<void>((_) {}, onError: (_) {}),
      ref.refresh(playlistsProvider.future).then<void>((_) {}, onError: (_) {}),
    ]);
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    final tokens = context.followTokens;
    final user = ref.watch(currentUserProvider);
    final playlistsAsync = ref.watch(playlistsProvider);
    final playlists = playlistsAsync.value ?? const <Playlist>[];

    return Scaffold(
      backgroundColor: tokens.background,
      body: HomeScrollSafeArea(
        child: RefreshIndicator(
          edgeOffset: MediaQuery.paddingOf(context).top + 56,
          onRefresh: () => _refresh(ref),
          child: CustomScrollView(
            physics: const AlwaysScrollableScrollPhysics(),
            slivers: [
              // Stays in place, because the ring is the way to the player.
              SliverAppBar(
                pinned: true,
                automaticallyImplyLeading: false,
                toolbarHeight: 56,
                titleSpacing: recordShelfPadding,
                backgroundColor: tokens.background,
                surfaceTintColor: Colors.transparent,
                title: Semantics(
                  header: true,
                  child: Text(
                    user == null
                        ? l10n.get('welcome')
                        : l10n.format(greetingKeyForHour(DateTime.now().hour), {
                            'name': user.username,
                          }),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: Theme.of(context).textTheme.headlineMedium?.copyWith(
                      fontSize: 26,
                      fontWeight: FontWeight.w500,
                    ),
                  ),
                ),
                actions: const [OrbitHeaderActions()],
              ),
              SliverToBoxAdapter(
                child: _TrackShelf(
                  title: l10n.get('recentlyPlayed'),
                  onOpen: () =>
                      context.router.push(const RecentlyPlayedRoute()),
                  tracks: ref.watch(historyProvider),
                  height: _recentRowHeight,
                  emptyText: l10n.get('noPlayHistoryDesc'),
                  emptyAction: l10n.get('browseLibrary'),
                  onEmptyAction: () =>
                      AutoTabsRouter.of(context).navigate(const LibraryRoute()),
                  errorText: l10n.get('historyLoadFailed'),
                  onRetry: () => ref.invalidate(historyProvider),
                  builder: (tracks) => _RecentRow(tracks: tracks),
                ),
              ),
              SliverToBoxAdapter(
                child: _TrackShelf(
                  title: l10n.get('favorites'),
                  onOpen: () => context.router.push(const FavoritesRoute()),
                  tracks: ref.watch(favoritesProvider),
                  emptyText: l10n.get('noFavoritesDesc'),
                  errorText: l10n.get('favoritesLoadFailed'),
                  onRetry: () => ref.invalidate(favoritesProvider),
                  builder: (tracks) => _PlayableRack(
                    tracks: tracks,
                    initialOpenIndex: 2,
                    play: (index) => ref
                        .read(audioPlayerServiceProvider)
                        .playAll(tracks, startIndex: index),
                  ),
                ),
              ),
              SliverList.builder(
                itemCount: playlists.length,
                itemBuilder: (context, index) => _PlaylistShelf(
                  key: ValueKey(playlists[index].id),
                  playlist: playlists[index],
                ),
              ),
              SliverToBoxAdapter(
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(
                    recordShelfPadding,
                    12,
                    recordShelfPadding,
                    24,
                  ),
                  child: _HomeFooter(playlists: playlistsAsync),
                ),
              ),
              // The dock covers the bottom of the page.
              SliverPadding(
                padding: EdgeInsets.only(
                  bottom: MediaQuery.paddingOf(context).bottom,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _HomeFooter extends ConsumerWidget {
  const _HomeFooter({required this.playlists});

  final AsyncValue<List<Playlist>> playlists;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    final tokens = context.followTokens;
    final style = OutlinedButton.styleFrom(
      foregroundColor: tokens.textPrimary,
      side: BorderSide(color: tokens.plankEdge, width: 1.5),
      minimumSize: Size(0, tokens.minimumTapTarget),
    );
    return Wrap(
      spacing: 12,
      runSpacing: 12,
      crossAxisAlignment: WrapCrossAlignment.center,
      children: [
        if (playlists.hasError)
          OutlinedButton.icon(
            style: style,
            onPressed: () => ref.invalidate(playlistsProvider),
            icon: const Icon(Icons.refresh_rounded),
            label: Text(l10n.get('playlistsLoadFailedRetry')),
          ),
        OutlinedButton.icon(
          style: style,
          onPressed: () => showCreatePlaylistDialog(
            context,
            onCreate: (name) =>
                ref.read(playlistsProvider.notifier).create(name),
          ),
          icon: const Icon(Icons.add_rounded),
          label: Text(l10n.get('createPlaylist')),
        ),
      ],
    );
  }
}

class _PlaylistShelf extends ConsumerWidget {
  const _PlaylistShelf({super.key, required this.playlist});

  final Playlist playlist;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    final detail = ref.watch(playlistDetailProvider(playlist.id));
    return _TrackShelf(
      title: playlist.name,
      onOpen: () =>
          context.router.root.push(PlaylistDetailRoute(id: playlist.id)),
      tracks: detail.whenData((value) => value.tracks),
      emptyText: l10n.get('emptyPlaylist'),
      errorText: l10n.get('playlistLoadFailed'),
      onRetry: () => ref.invalidate(playlistDetailProvider(playlist.id)),
      builder: (tracks) => _PlayableRack(
        tracks: tracks,
        play: (index) => ref
            .read(audioPlayerServiceProvider)
            .playPlaylist(playlist.id, tracks, startIndex: index),
      ),
    );
  }
}

/// One shelf with its loading, empty and failed forms, all the same height so
/// the page does not jump while the shelves fill.
class _TrackShelf extends StatelessWidget {
  const _TrackShelf({
    required this.title,
    required this.onOpen,
    required this.tracks,
    required this.emptyText,
    required this.errorText,
    required this.onRetry,
    required this.builder,
    this.height = recordRackHeight,
    this.emptyAction,
    this.onEmptyAction,
  });

  final String title;
  final VoidCallback onOpen;
  final AsyncValue<List<Track>> tracks;
  final double height;
  final String emptyText;
  final String? emptyAction;
  final VoidCallback? onEmptyAction;
  final String errorText;
  final VoidCallback onRetry;
  final Widget Function(List<Track> tracks) builder;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final value = tracks.value;
    final Widget content;
    if (value != null && value.isNotEmpty) {
      content = SizedBox(height: height, child: builder(value));
    } else if (value != null) {
      content = _ShelfNotice(
        text: emptyText,
        height: height,
        actionLabel: emptyAction,
        onAction: onEmptyAction,
      );
    } else if (tracks.hasError) {
      content = _ShelfNotice(
        text: errorText,
        height: height,
        actionLabel: l10n.get('retry'),
        onAction: onRetry,
      );
    } else {
      content = _EmptySleeves(height: height);
    }
    return RecordShelf(title: title, onOpen: onOpen, child: content);
  }
}

class _ShelfNotice extends StatelessWidget {
  const _ShelfNotice({
    required this.text,
    required this.height,
    this.actionLabel,
    this.onAction,
  });

  final String text;
  final double height;
  final String? actionLabel;
  final VoidCallback? onAction;

  @override
  Widget build(BuildContext context) => ConstrainedBox(
    constraints: BoxConstraints(minHeight: height, minWidth: double.infinity),
    child: Padding(
      padding: const EdgeInsets.symmetric(horizontal: recordShelfPadding),
      child: Column(
        mainAxisAlignment: MainAxisAlignment.center,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(text, style: Theme.of(context).textTheme.bodyMedium),
          if (actionLabel != null)
            TextButton(
              style: TextButton.styleFrom(
                minimumSize: Size(0, context.followTokens.minimumTapTarget),
                padding: const EdgeInsets.only(right: 16),
              ),
              onPressed: onAction,
              child: Text(actionLabel!),
            ),
        ],
      ),
    ),
  );
}

class _EmptySleeves extends StatelessWidget {
  const _EmptySleeves({required this.height});

  final double height;

  @override
  Widget build(BuildContext context) => SizedBox(
    height: height,
    child: ListView.separated(
      scrollDirection: Axis.horizontal,
      physics: const NeverScrollableScrollPhysics(),
      padding: const EdgeInsets.symmetric(horizontal: recordShelfPadding),
      itemCount: 12,
      separatorBuilder: (_, _) => const SizedBox(width: 4),
      itemBuilder: (context, index) => Align(
        alignment: Alignment.bottomCenter,
        child: Container(
          width: 38,
          height: 106.0 + index * 7 % 12 * 1.5,
          decoration: BoxDecoration(
            color: context.followTokens.surface,
            borderRadius: const BorderRadius.vertical(top: Radius.circular(3)),
          ),
        ),
      ),
    ),
  );
}

void _showOptions(BuildContext context, Track track) {
  showAppSheet<void>(
    context,
    builder: (context) => TrackOptionsSheet(track: track),
  );
}

class _RecentRow extends ConsumerWidget {
  const _RecentRow({required this.tracks});

  final List<Track> tracks;

  @override
  Widget build(BuildContext context, WidgetRef ref) => ListView.separated(
    scrollDirection: Axis.horizontal,
    padding: const EdgeInsets.fromLTRB(
      recordShelfPadding,
      _recentRowHeight - _recentCoverSize,
      recordShelfPadding,
      0,
    ),
    itemCount: tracks.length,
    separatorBuilder: (_, _) => const SizedBox(width: 12),
    itemBuilder: (context, index) => RecordCover(
      track: tracks[index],
      size: _recentCoverSize,
      onPlay: () => playTrackAndOpenPlayer(
        context,
        play: () => ref
            .read(audioPlayerServiceProvider)
            .playAll(tracks, startIndex: index),
      ),
      onOptions: () => _showOptions(context, tracks[index]),
    ),
  );
}

class _PlayableRack extends StatelessWidget {
  const _PlayableRack({
    required this.tracks,
    required this.play,
    this.initialOpenIndex = 0,
  });

  final List<Track> tracks;
  final Future<void> Function(int index) play;
  final int initialOpenIndex;

  @override
  Widget build(BuildContext context) => RecordRack(
    tracks: tracks,
    initialOpenIndex: initialOpenIndex,
    onPlay: (index) => playTrackAndOpenPlayer(context, play: () => play(index)),
    onOptions: (index) => _showOptions(context, tracks[index]),
  );
}
