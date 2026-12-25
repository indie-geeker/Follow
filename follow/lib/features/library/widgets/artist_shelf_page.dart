import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:follow/core/l10n/l10n.dart';
import 'package:follow/core/theme/spine_colors.dart';
import 'package:follow/data/providers/artist_provider.dart';
import 'package:follow/data/providers/audio_provider.dart';
import 'package:follow/data/providers/track_provider.dart';
import 'package:follow/router/player_navigation.dart';
import 'package:follow/shared/widgets/orbit/collection_rack.dart';
import 'package:follow/shared/widgets/orbit/shelf_page.dart';
import 'package:follow/shared/widgets/orbit/sleeve.dart';
import 'package:follow/shared/widgets/orbit/song_row.dart';
import 'package:follow/shared/widgets/states/app_state_kind.dart';
import 'package:follow/shared/widgets/states/app_state_view.dart';

const _portraitSize = 152.0;

/// An artist on phones: the portrait and a rack of songs on a shelf, and the
/// same songs in a list below.
class ArtistShelfPage extends ConsumerStatefulWidget {
  const ArtistShelfPage({super.key, required this.id});

  final String id;

  @override
  ConsumerState<ArtistShelfPage> createState() => _ArtistShelfPageState();
}

class _ArtistShelfPageState extends ConsumerState<ArtistShelfPage> {
  final _page = GlobalKey<ShelfBodyState>();
  int _open = 0;

  Future<void> _refresh() async {
    ref
      ..invalidate(artistProvider(widget.id))
      ..invalidate(artistTracksProvider(widget.id));
    try {
      await Future.wait([
        ref.read(artistProvider(widget.id).future),
        ref.read(artistTracksProvider(widget.id).future),
      ]);
    } catch (_) {
      // The page shows the failure itself.
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final songs = ref.watch(artistTracksProvider(widget.id));
    final tracks = songs.value;
    // The songs know their artist too, if only the details fail to load.
    final artist =
        ref.watch(artistProvider(widget.id)).value ??
        tracks?.firstOrNull?.artist;
    final name = artist?.name ?? '';
    final playing = ref.watch(
      currentTrackProvider.select((track) => track?.artist?.id == widget.id),
    );
    final rowHeight = CollectionSongRow.heightOf(context);

    Future<void> play(int index) => playTrackAndOpenPlayer(
      context,
      play: () => ref
          .read(audioPlayerServiceProvider)
          .playAll(tracks!, startIndex: index),
    );

    return ShelfPage(
      bodyKey: _page,
      onRefresh: _refresh,
      stage: CollectionRack(
        tracks: tracks ?? const [],
        openIndex: _open,
        onOpenChanged: (index) {
          setState(() => _open = index);
          _page.currentState?.showSongsAt(index * rowHeight);
        },
        onPlay: play,
        onOptions: (index) => showSongOptions(context, tracks![index]),
        leadingExtent: _portraitSize + 14,
        leading: ArtistDisc(
          name: name,
          // Many artists have no picture of their own.
          coverUrl:
              [
                artist?.coverUrl,
                ...?tracks?.map((track) => track.coverUrl),
              ].firstWhere(
                (url) => url?.trim().isNotEmpty ?? false,
                orElse: () => null,
              ),
          colors: fallbackColorsFor(widget.id),
          size: _portraitSize,
          playing: playing,
        ),
      ),
      heading: ShelfHeading(
        title: name,
        subtitle: artist?.bio,
        subtitleLines: 2,
        songCount: tracks?.length,
        onPlayAll: tracks == null || tracks.isEmpty ? null : () => play(0),
      ),
      loading: tracks == null,
      message: switch (songs) {
        AsyncValue(value: null, hasError: true) => AppStateView(
          kind: AppStateKind.failure,
          title: l10n.get('artistTracksLoadFailed'),
          description: l10n.get('artistTracksLoadFailedDesc'),
          actionLabel: l10n.get('retry'),
          onAction: _refresh,
          illustrationSize: 120,
        ),
        AsyncValue(value: []) => AppStateView(
          kind: AppStateKind.emptyLibrary,
          title: l10n.get('noTracks'),
          description: l10n.get('artistNoTracksDesc'),
          illustrationSize: 120,
        ),
        _ => null,
      },
      slivers: [
        if (tracks != null)
          SliverFixedExtentList.builder(
            itemExtent: rowHeight,
            itemCount: tracks.length,
            itemBuilder: (context, index) => CollectionSongRow(
              key: ValueKey(tracks[index].id),
              track: tracks[index],
              detail: tracks[index].album?.title,
              highlighted: index == _open,
              onPlay: () => play(index),
            ),
          ),
      ],
    );
  }
}
