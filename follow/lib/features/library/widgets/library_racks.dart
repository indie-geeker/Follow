import 'dart:math' as math;

import 'package:auto_route/auto_route.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:follow/core/l10n/l10n.dart';
import 'package:follow/core/theme/follow_theme_tokens.dart';
import 'package:follow/core/theme/spine_colors.dart';
import 'package:follow/data/models/track.dart';
import 'package:follow/data/providers/album_provider.dart';
import 'package:follow/data/providers/artist_provider.dart';
import 'package:follow/data/providers/audio_provider.dart';
import 'package:follow/features/library/library_page.dart';
import 'package:follow/features/library/widgets/track_filter_bar.dart';
import 'package:follow/router/app_router.dart';
import 'package:follow/router/player_navigation.dart';
import 'package:follow/shared/widgets/orbit/orbit_tab_page.dart';
import 'package:follow/shared/widgets/orbit/record_shelf.dart';
import 'package:follow/shared/widgets/orbit/sleeve.dart';
import 'package:follow/shared/widgets/orbit/song_row.dart';
import 'package:follow/shared/widgets/states/app_state_kind.dart';
import 'package:follow/shared/widgets/states/app_state_view.dart';

const _coverSize = 118.0;
const _minimumColumnWidth = 172.0;
const _plankHeight = 10.0;

/// The library on phones: albums and artists on shelves, tracks in a list.
class LibraryRacks extends StatelessWidget {
  const LibraryRacks({super.key});

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    return OrbitTabPage(
      title: l10n.library,
      tabs: [
        (label: l10n.albums, child: const _AlbumShelves()),
        (label: l10n.artists, child: const _ArtistShelves()),
        (label: l10n.tracks, child: const _TrackList()),
      ],
    );
  }
}

class _AlbumShelves extends ConsumerWidget {
  const _AlbumShelves();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    final playingId = ref.watch(
      currentTrackProvider.select((track) => track?.album?.id),
    );
    return _Shelves<Album>(
      items: ref.watch(albumsProvider),
      onRefresh: () => ref.read(albumsProvider.notifier).refresh(),
      emptyTitle: l10n.get('noAlbums'),
      emptyDescription: l10n.get('noAlbumsDesc'),
      errorTitle: l10n.get('albumsLoadFailed'),
      errorDescription: l10n.get('albumsLoadFailedDesc'),
      itemBuilder: (context, album) {
        final playing = album.id == playingId;
        return _ShelfItem(
          title: album.title,
          subtitle: album.artist?.name ?? l10n.get('unknownArtist'),
          playing: playing,
          onOpen: () => context.pushRoute(AlbumDetailRoute(id: album.id)),
          // Only the record's label needs the cover's colour.
          picture: Consumer(
            builder: (context, ref, _) => AlbumSleeve(
              title: album.title,
              coverUrl: album.coverUrl,
              colors:
                  ref.watch(spineColorsProvider(album.coverUrl)).value ??
                  fallbackColorsFor(album.id),
              size: _coverSize,
              playing: playing,
            ),
          ),
        );
      },
    );
  }
}

class _ArtistShelves extends ConsumerWidget {
  const _ArtistShelves();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    final playingId = ref.watch(
      currentTrackProvider.select((track) => track?.artist?.id),
    );
    final albumsByArtist = <String, List<Album>>{};
    for (final album in ref.watch(albumsProvider).value ?? const <Album>[]) {
      final artistId = album.artist?.id;
      if (artistId != null) (albumsByArtist[artistId] ??= []).add(album);
    }
    return _Shelves<Artist>(
      centered: true,
      items: ref.watch(artistsProvider),
      onRefresh: () => ref.read(artistsProvider.notifier).refresh(),
      emptyTitle: l10n.get('noArtists'),
      emptyDescription: l10n.get('noArtistsDesc'),
      errorTitle: l10n.get('artistsLoadFailed'),
      errorDescription: l10n.get('artistsLoadFailedDesc'),
      itemBuilder: (context, artist) {
        final albums = albumsByArtist[artist.id] ?? const <Album>[];
        final playing = artist.id == playingId;
        return _ShelfItem(
          title: artist.name,
          subtitle: albums.isEmpty
              ? artist.bio ?? ''
              : albums.map((album) => album.title).join(', '),
          playing: playing,
          centered: true,
          onOpen: () => context.pushRoute(ArtistDetailRoute(id: artist.id)),
          picture: ArtistDisc(
            name: artist.name,
            // Many artists have no picture of their own.
            coverUrl: [artist.coverUrl, ...albums.map((a) => a.coverUrl)]
                .firstWhere(
                  (url) => url?.trim().isNotEmpty ?? false,
                  orElse: () => null,
                ),
            colors: fallbackColorsFor(artist.id),
            size: _coverSize,
            playing: playing,
          ),
        );
      },
    );
  }
}

class _TrackList extends ConsumerWidget {
  const _TrackList();

  @override
  Widget build(BuildContext context, WidgetRef ref) => Column(
    children: [
      const TrackFilterBar(inset: recordShelfPadding),
      Expanded(
        child: LibraryTracks(
          padding: EdgeInsets.only(
            bottom: MediaQuery.paddingOf(context).bottom + 24,
          ),
          itemBuilder: (tracks, index) => SongRow(
            key: ValueKey(tracks[index].id),
            track: tracks[index],
            onPlay: () => playTrackAndOpenPlayer(
              context,
              play: () => ref
                  .read(audioPlayerServiceProvider)
                  .playAll(tracks, startIndex: index),
            ),
          ),
        ),
      ),
    ],
  );
}

/// Records side by side on as many shelves as they need.
class _Shelves<T> extends StatelessWidget {
  const _Shelves({
    required this.items,
    required this.onRefresh,
    required this.emptyTitle,
    required this.emptyDescription,
    required this.errorTitle,
    required this.errorDescription,
    required this.itemBuilder,
    this.centered = false,
  });

  final AsyncValue<List<T>> items;
  final Future<void> Function() onRefresh;
  final String emptyTitle;
  final String emptyDescription;
  final String errorTitle;
  final String errorDescription;
  final Widget Function(BuildContext context, T item) itemBuilder;

  /// Whether everything stands in the middle of its column.
  final bool centered;

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, constraints) {
      final contentWidth = constraints.maxWidth - recordShelfPadding;
      final columns = math.max(2, contentWidth ~/ _minimumColumnWidth);
      // Centered columns leave the same room at both sides of the shelf.
      final columnWidth =
          (centered
              ? constraints.maxWidth - 2 * _Shelf.centeredInset
              : contentWidth - 6) /
          columns;
      final padding = EdgeInsets.only(
        top: 12,
        bottom: MediaQuery.paddingOf(context).bottom + 24,
      );
      return items.when(
        loading: () => ListView.builder(
          padding: padding,
          physics: const NeverScrollableScrollPhysics(),
          itemCount: 4,
          itemBuilder: (_, _) => _Shelf(
            columnWidth: columnWidth,
            centered: centered,
            children: [
              for (var i = 0; i < columns; i++)
                _EmptySleeve(centered: centered),
            ],
          ),
        ),
        error: (_, _) => SafeArea(
          top: false,
          child: AppStateView(
            kind: AppStateKind.failure,
            title: errorTitle,
            description: errorDescription,
            actionLabel: AppLocalizations.of(context).get('retry'),
            onAction: onRefresh,
          ),
        ),
        data: (items) => items.isEmpty
            ? RefreshableState(
                onRefresh: onRefresh,
                child: AppStateView(
                  kind: AppStateKind.emptyLibrary,
                  title: emptyTitle,
                  description: emptyDescription,
                ),
              )
            : RefreshIndicator(
                onRefresh: onRefresh,
                child: ListView.builder(
                  padding: padding,
                  physics: const AlwaysScrollableScrollPhysics(),
                  itemCount: (items.length / columns).ceil(),
                  itemBuilder: (context, row) => _Shelf(
                    columnWidth: columnWidth,
                    centered: centered,
                    children: [
                      for (
                        var i = row * columns;
                        i < math.min((row + 1) * columns, items.length);
                        i++
                      )
                        itemBuilder(context, items[i]),
                    ],
                  ),
                ),
              ),
      );
    },
  );
}

/// One board with the records standing on it and their names below.
class _Shelf extends StatelessWidget {
  const _Shelf({
    required this.columnWidth,
    required this.centered,
    required this.children,
  });

  static const _centeredGap = 6.0;
  static const centeredInset = recordShelfPadding - _centeredGap;

  final double columnWidth;
  final bool centered;
  final List<Widget> children;

  @override
  Widget build(BuildContext context) => Stack(
    children: [
      const Positioned(left: 0, right: 0, top: _coverSize, child: ShelfPlank()),
      Padding(
        // The names stay closer to their own records than to the next shelf.
        padding: EdgeInsets.only(
          left: centered ? centeredInset : recordShelfPadding,
          bottom: 22,
        ),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            for (final child in children)
              Container(
                width: columnWidth,
                padding: centered
                    ? const EdgeInsets.symmetric(horizontal: _centeredGap)
                    : const EdgeInsets.only(right: 14),
                child: child,
              ),
          ],
        ),
      ),
    ],
  );
}

class _ShelfItem extends StatelessWidget {
  const _ShelfItem({
    required this.title,
    required this.subtitle,
    required this.picture,
    required this.playing,
    required this.onOpen,
    this.centered = false,
  });

  final String title;
  final String subtitle;
  final Widget picture;
  final bool playing;
  final VoidCallback onOpen;
  final bool centered;

  @override
  Widget build(BuildContext context) {
    final tokens = context.followTokens;
    final textTheme = Theme.of(context).textTheme;
    return Semantics(
      container: true,
      button: true,
      label: subtitle.isEmpty ? title : '$title, $subtitle',
      excludeSemantics: true,
      onTap: onOpen,
      child: InkWell(
        onTap: onOpen,
        borderRadius: sleeveRadius,
        child: Column(
          crossAxisAlignment: centered
              ? CrossAxisAlignment.center
              : CrossAxisAlignment.start,
          children: [
            SizedBox(
              height: _coverSize,
              width: double.infinity,
              child: Align(
                alignment: centered ? Alignment.topCenter : Alignment.topLeft,
                child: picture,
              ),
            ),
            const SizedBox(height: _plankHeight + 8),
            Text(
              title,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: textTheme.titleMedium?.copyWith(
                fontSize: 18,
                height: 21 / 18,
                fontWeight: FontWeight.w500,
                color: playing ? tokens.brandPrimary : tokens.textPrimary,
              ),
            ),
            Text(
              subtitle,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: textTheme.bodyMedium?.copyWith(
                fontSize: 15,
                height: 21 / 15,
                color: tokens.textSecondary,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _EmptySleeve extends StatelessWidget {
  const _EmptySleeve({required this.centered});

  final bool centered;

  @override
  Widget build(BuildContext context) => Container(
    width: _coverSize,
    height: _coverSize,
    margin: const EdgeInsets.only(bottom: _plankHeight + 8 + 42),
    alignment: centered ? Alignment.topCenter : Alignment.topLeft,
    child: Container(
      width: _coverSize,
      decoration: BoxDecoration(
        color: context.followTokens.surface,
        borderRadius: sleeveRadius,
      ),
    ),
  );
}
