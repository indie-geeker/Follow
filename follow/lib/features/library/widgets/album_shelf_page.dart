import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:follow/core/l10n/l10n.dart';
import 'package:follow/core/theme/spine_colors.dart';
import 'package:follow/data/providers/album_provider.dart';
import 'package:follow/data/providers/audio_provider.dart';
import 'package:follow/data/providers/track_provider.dart';
import 'package:follow/router/player_navigation.dart';
import 'package:follow/shared/widgets/orbit/album_stage.dart';
import 'package:follow/shared/widgets/orbit/shelf_page.dart';
import 'package:follow/shared/widgets/orbit/song_row.dart';
import 'package:follow/shared/widgets/states/app_state_kind.dart';
import 'package:follow/shared/widgets/states/app_state_view.dart';

/// An album on phones: its sleeve and record on a shelf, its songs below.
class AlbumShelfPage extends ConsumerWidget {
  const AlbumShelfPage({super.key, required this.id});

  final String id;

  Future<void> _refresh(WidgetRef ref) async {
    ref
      ..invalidate(albumProvider(id))
      ..invalidate(albumTracksProvider(id));
    try {
      await Future.wait([
        ref.read(albumProvider(id).future),
        ref.read(albumTracksProvider(id).future),
      ]);
    } catch (_) {
      // The page shows the failure itself.
    }
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    final songs = ref.watch(albumTracksProvider(id));
    final tracks = songs.value;
    // The songs know their album too, if only its own details fail to load.
    final album =
        ref.watch(albumProvider(id)).value ?? tracks?.firstOrNull?.album;
    final current = ref.watch(
      currentTrackProvider.select(
        (track) =>
            track != null &&
            (track.album?.id == id ||
                (tracks?.any((song) => song.id == track.id) ?? false)),
      ),
    );
    final coverUrl = album?.coverUrl;

    Future<void> play(int index) => playTrackAndOpenPlayer(
      context,
      play: () => ref
          .read(audioPlayerServiceProvider)
          .playAll(tracks!, startIndex: index),
    );

    return ShelfPage(
      onRefresh: () => _refresh(ref),
      stage: AlbumStage(
        title: album?.title ?? '',
        coverUrl: coverUrl,
        colors:
            ref.watch(spineColorsProvider(coverUrl)).value ??
            fallbackColorsFor(id),
        current: current,
        spinning: current && (ref.watch(isPlayingProvider).value ?? false),
      ),
      heading: ShelfHeading(
        title: album?.title ?? '',
        subtitle: album?.artist?.name,
        songCount: tracks?.length,
        onPlayAll: tracks == null || tracks.isEmpty ? null : () => play(0),
      ),
      loading: tracks == null,
      message: switch (songs) {
        AsyncValue(value: null, hasError: true) => AppStateView(
          kind: AppStateKind.failure,
          title: l10n.get('albumTracksLoadFailed'),
          description: l10n.get('albumTracksLoadFailedDesc'),
          actionLabel: l10n.get('retry'),
          onAction: () => _refresh(ref),
          illustrationSize: 120,
        ),
        AsyncValue(value: []) => AppStateView(
          kind: AppStateKind.emptyLibrary,
          title: l10n.get('noTracks'),
          description: l10n.get('albumNoTracksDesc'),
          illustrationSize: 120,
        ),
        _ => null,
      },
      slivers: [
        if (tracks != null)
          SliverFixedExtentList.builder(
            itemExtent: CollectionSongRow.heightOf(context, numbered: true),
            itemCount: tracks.length,
            itemBuilder: (context, index) {
              final track = tracks[index];
              final artist = track.artist;
              return CollectionSongRow(
                key: ValueKey(track.id),
                track: track,
                number: index + 1,
                // Only guests need naming: the album's artist is above.
                detail: artist == null || artist.id == album?.artist?.id
                    ? null
                    : artist.name,
                onPlay: () => play(index),
              );
            },
          ),
      ],
    );
  }
}
