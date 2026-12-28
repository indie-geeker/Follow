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
import 'package:follow/features/home/widgets/listening_shelf.dart';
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
    void browseLibrary() =>
        AutoTabsRouter.of(context).navigate(const LibraryRoute());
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
                title: _Greeting(name: user?.username),
                actions: const [OrbitHeaderActions()],
              ),
              SliverToBoxAdapter(
                child: _TrackShelf(
                  look: 0,
                  title: l10n.get('recentlyPlayed'),
                  onOpen: () =>
                      context.router.push(const RecentlyPlayedRoute()),
                  tracks: ref.watch(historyProvider),
                  height: _recentRowHeight,
                  emptyText: l10n.get('noPlayHistoryDesc'),
                  emptyAction: l10n.get('browseLibrary'),
                  onEmptyAction: browseLibrary,
                  emphasized: true,
                  errorText: l10n.get('historyLoadFailed'),
                  onRetry: () => ref.invalidate(historyProvider),
                  builder: (tracks) => _RecentRow(tracks: tracks),
                ),
              ),
              SliverToBoxAdapter(
                child: _TrackShelf(
                  look: 1,
                  title: l10n.get('favorites'),
                  onOpen: () => context.router.push(const FavoritesRoute()),
                  tracks: ref.watch(favoritesProvider),
                  emptyText: l10n.get('noFavoritesDesc'),
                  emptyAction: l10n.get('searchSongs'),
                  onEmptyAction: () =>
                      context.router.root.push(const SearchRoute()),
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
              if (playlists.isEmpty)
                SliverToBoxAdapter(
                  child: _PlaylistsShelf(playlists: playlistsAsync),
                )
              else
                SliverList.builder(
                  itemCount: playlists.length,
                  itemBuilder: (context, index) => _PlaylistShelf(
                    key: ValueKey(playlists[index].id),
                    // The shelves above use the first two looks.
                    look: index + 2,
                    playlist: playlists[index],
                    onBrowseLibrary: browseLibrary,
                  ),
                ),
              // Without playlists, their own shelf has the button.
              if (playlists.isNotEmpty || playlistsAsync.hasError)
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

/// The greeting on one line, or on two when the name is too long for that.
class _Greeting extends StatelessWidget {
  const _Greeting({required this.name});

  final String? name;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final name = this.name;
    final key = greetingKeyForHour(DateTime.now().hour);
    final greeting = name == null
        ? l10n.get('welcome')
        : l10n.format(key, {'name': name});
    final textTheme = Theme.of(context).textTheme;
    final style = textTheme.headlineMedium?.copyWith(
      fontSize: 26,
      fontWeight: FontWeight.w500,
    );
    return Semantics(
      header: true,
      label: greeting,
      excludeSemantics: true,
      child: LayoutBuilder(
        builder: (context, constraints) {
          final painter = TextPainter(
            text: TextSpan(
              text: greeting,
              style: DefaultTextStyle.of(context).style.merge(style),
            ),
            textDirection: Directionality.of(context),
            textScaler: MediaQuery.textScalerOf(context),
            maxLines: 1,
          )..layout();
          final fits = painter.width <= constraints.maxWidth;
          painter.dispose();
          if (fits || name == null) {
            return Text(
              greeting,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: style,
            );
          }
          return FittedBox(
            fit: BoxFit.scaleDown,
            alignment: AlignmentDirectional.centerStart,
            child: ConstrainedBox(
              constraints: BoxConstraints(maxWidth: constraints.maxWidth),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    l10n.get('${key}Short'),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: textTheme.bodyMedium?.copyWith(
                      fontSize: 15,
                      height: 18 / 15,
                    ),
                  ),
                  Text(
                    name,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: style?.copyWith(fontSize: 24, height: 29 / 24),
                  ),
                ],
              ),
            ),
          );
        },
      ),
    );
  }
}

void _createPlaylist(BuildContext context, WidgetRef ref) =>
    showCreatePlaylistDialog(
      context,
      onCreate: (name) => ref.read(playlistsProvider.notifier).create(name),
    );

/// Stands in for the playlists until there is one.
class _PlaylistsShelf extends ConsumerWidget {
  const _PlaylistsShelf({required this.playlists});

  final AsyncValue<List<Playlist>> playlists;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    return _TrackShelf(
      look: 2,
      title: l10n.playlists,
      tracks: playlists.whenData((_) => const []),
      emptyText: l10n.get('noPlaylistsShelfDesc'),
      emptyAction: l10n.get('createPlaylist'),
      onEmptyAction: () => _createPlaylist(context, ref),
      errorText: l10n.get('playlistsLoadFailedShort'),
      onRetry: () => ref.invalidate(playlistsProvider),
      builder: (_) => const SizedBox.shrink(),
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
        if (playlists.hasError && (playlists.value?.isNotEmpty ?? false))
          OutlinedButton.icon(
            style: style,
            onPressed: () => ref.invalidate(playlistsProvider),
            icon: const Icon(Icons.refresh_rounded),
            label: Text(l10n.get('playlistsLoadFailedRetry')),
          ),
        OutlinedButton.icon(
          style: style,
          onPressed: () => _createPlaylist(context, ref),
          icon: const Icon(Icons.add_rounded),
          label: Text(l10n.get('createPlaylist')),
        ),
      ],
    );
  }
}

class _PlaylistShelf extends ConsumerWidget {
  const _PlaylistShelf({
    super.key,
    required this.look,
    required this.playlist,
    required this.onBrowseLibrary,
  });

  final int look;
  final Playlist playlist;
  final VoidCallback onBrowseLibrary;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    final detail = ref.watch(playlistDetailProvider(playlist.id));
    return _TrackShelf(
      look: look,
      title: playlist.name,
      onOpen: () =>
          context.router.root.push(PlaylistDetailRoute(id: playlist.id)),
      tracks: detail.whenData((value) => value.tracks),
      emptyText: playlist.canEdit
          ? l10n.get('emptyPlaylistEditableDesc')
          : l10n.format('emptyPlaylistReadOnlyDesc', {
              'owner': playlist.ownerName ?? l10n.get('otherFamilyMember'),
            }),
      emptyAction: playlist.canEdit ? l10n.get('browseLibrary') : null,
      onEmptyAction: onBrowseLibrary,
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
    required this.look,
    required this.title,
    this.onOpen,
    required this.tracks,
    required this.emptyText,
    required this.errorText,
    required this.onRetry,
    required this.builder,
    this.height = recordRackHeight,
    this.emptyAction,
    this.onEmptyAction,
    this.emphasized = false,
  });

  /// See [ListeningShelf.look].
  final int look;
  final String title;

  /// Opens the full list, once there is something in it.
  final VoidCallback? onOpen;
  final AsyncValue<List<Track>> tracks;
  final double height;
  final String emptyText;
  final String? emptyAction;
  final VoidCallback? onEmptyAction;

  /// Makes the empty shelf's action the main one of the page.
  final bool emphasized;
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
      content = ListeningShelf(
        look: look,
        height: height,
        text: emptyText,
        actionLabel: emptyAction,
        onAction: onEmptyAction,
        emphasized: emphasized,
      );
    } else if (tracks.hasError) {
      content = ListeningShelf(
        look: look,
        height: height,
        text: errorText,
        actionLabel: l10n.get('retry'),
        onAction: onRetry,
      );
    } else {
      content = _EmptySleeves(height: height);
    }
    return RecordShelf(
      title: title,
      onOpen: value != null && value.isEmpty ? null : onOpen,
      child: content,
    );
  }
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
