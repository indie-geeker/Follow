import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/semantics.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:follow/core/l10n/l10n.dart';
import 'package:follow/core/theme/follow_theme_tokens.dart';
import 'package:follow/core/theme/spine_colors.dart';
import 'package:follow/core/utils/duration_utils.dart';
import 'package:follow/data/models/track.dart';
import 'package:follow/data/providers/audio_provider.dart';
import 'package:follow/data/providers/download_provider.dart';
import 'package:follow/shared/widgets/orbit/record_shelf.dart';
import 'package:follow/shared/widgets/orbit/sleeve.dart';
import 'package:follow/shared/widgets/surfaces/app_sheet.dart';
import 'package:follow/shared/widgets/track_options_sheet.dart';

const _coverSize = 46.0;

/// Opens what can be done with [track]. With [onRemove] it can also be taken
/// out of the list it is shown in, a playlist unless [removeLabel] says so.
void showSongOptions(
  BuildContext context,
  Track track, {
  VoidCallback? onRemove,
  String? removeLabel,
}) => showAppSheet<void>(
  context,
  builder: (_) => TrackOptionsSheet(
    track: track,
    onRemove: onRemove,
    removeLabel: removeLabel,
  ),
);

TextStyle? _titleStyle(BuildContext context, {required bool playing}) {
  final tokens = context.followTokens;
  return Theme.of(context).textTheme.titleMedium?.copyWith(
    fontSize: 18,
    height: 22 / 18,
    fontWeight: FontWeight.w500,
    color: playing ? tokens.brandPrimary : tokens.textPrimary,
  );
}

TextStyle? _detailStyle(BuildContext context) =>
    Theme.of(context).textTheme.bodyMedium?.copyWith(
      fontSize: 15,
      height: 22 / 15,
      color: context.followTokens.textSecondary,
      fontFeatures: const [FontFeature.tabularFigures()],
    );

/// The title and the line below it.
double _textHeight(BuildContext context) {
  final scaler = MediaQuery.textScalerOf(context);
  return (scaler.scale(18) * 22 / 18 + scaler.scale(15) * 22 / 15)
      .ceilToDouble();
}

/// The part of a row that plays its song, with a long press for the options.
class _PlayableSong extends ConsumerWidget {
  const _PlayableSong({
    required this.track,
    required this.detail,
    required this.leading,
    required this.gap,
    required this.onPlay,
    required this.onOptions,
    this.playing,
    this.showFavorite = false,
    this.showDownloaded = true,
    this.showLength = true,
  });

  final Track track;

  /// The line below the title, if any. A missing file always says so.
  final String? detail;
  final Widget leading;
  final double gap;
  final VoidCallback onPlay;
  final VoidCallback onOptions;

  /// Whether this is the current song. Left out, the song itself decides.
  final bool? playing;
  final bool showFavorite;
  final bool showDownloaded;
  final bool showLength;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    final tokens = context.followTokens;
    final playing =
        this.playing ??
        ref.watch<bool>(
          currentTrackProvider.select((current) => current?.id == track.id),
        );
    final downloaded =
        track.isDownloaded ||
        (ref.watch(isTrackDownloadedProvider(track.id)).value ?? false);
    final favorite =
        showFavorite &&
        (ref.watch(isFavoriteProvider(track.id)).value ?? false);
    // A file that is gone from the server plays only from a download.
    final playable = track.missingSince == null || downloaded;
    final detail = playable ? this.detail : l10n.get('missingTrackSource');
    final duration = formatDurationFromSeconds(track.durationSeconds);

    return Semantics(
      container: true,
      button: true,
      enabled: playable,
      selected: playing,
      label: [
        l10n.format(playing ? 'nowPlayingNamed' : 'playNamed', {
          'title': track.title,
        }),
        ?detail,
        if (showLength) duration,
        if (favorite) l10n.get('favorite'),
        if (downloaded) l10n.get('downloaded'),
      ].join(', '),
      excludeSemantics: true,
      onTap: playable ? onPlay : null,
      onLongPress: onOptions,
      child: InkWell(
        onTap: playable ? onPlay : null,
        onLongPress: onOptions,
        child: Opacity(
          opacity: playable ? 1 : 0.5,
          child: Row(
            children: [
              leading,
              SizedBox(width: gap),
              Expanded(
                child: Column(
                  mainAxisAlignment: MainAxisAlignment.center,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      track.title,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: _titleStyle(context, playing: playing),
                    ),
                    if (detail != null)
                      Text(
                        detail,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: _detailStyle(context),
                      ),
                  ],
                ),
              ),
              const SizedBox(width: 12),
              if (favorite) ...[
                Icon(
                  Icons.favorite_rounded,
                  size: 16,
                  color: playing ? tokens.brandPrimary : tokens.textPrimary,
                ),
                const SizedBox(width: 8),
              ],
              if (downloaded && showDownloaded) ...[
                Icon(
                  Icons.download_done_rounded,
                  size: 18,
                  color: tokens.textSecondary,
                ),
                if (showLength) const SizedBox(width: 8),
              ],
              if (showLength) Text(duration, style: _detailStyle(context)),
            ],
          ),
        ),
      ),
    );
  }
}

class _SongCover extends StatelessWidget {
  const _SongCover(
    this.track, {
    this.size = _coverSize,
    this.radius = sleeveRadius,
  });

  final Track track;
  final double size;
  final BorderRadius radius;

  @override
  Widget build(BuildContext context) => ClipRRect(
    borderRadius: radius,
    child: SizedBox.square(
      dimension: size,
      child: SleeveImage(
        coverUrl: track.coverUrl,
        size: size,
        placeholder: ColoredBox(
          color: fallbackSpineColors(track).background,
          child: Icon(
            Icons.music_note_rounded,
            size: 22,
            color: fallbackSpineColors(track).foreground,
          ),
        ),
      ),
    ),
  );
}

/// One song in a plain list. A tap plays it, a long press opens its options.
class SongRow extends StatelessWidget {
  const SongRow({
    super.key,
    required this.track,
    required this.onPlay,
    this.onRemove,
    this.removeLabel,
  });

  final Track track;
  final VoidCallback onPlay;

  /// Takes the song out of the list, named [removeLabel] in its options.
  final VoidCallback? onRemove;
  final String? removeLabel;

  @override
  Widget build(BuildContext context) => Container(
    constraints: const BoxConstraints(minHeight: 70),
    margin: const EdgeInsets.symmetric(horizontal: recordShelfPadding),
    decoration: BoxDecoration(
      border: Border(
        top: BorderSide(color: context.followTokens.outline, width: 1.5),
      ),
    ),
    padding: const EdgeInsets.symmetric(vertical: 10),
    child: _PlayableSong(
      track: track,
      detail:
          track.artist?.name ??
          AppLocalizations.of(context).get('unknownArtist'),
      leading: _SongCover(track),
      gap: 16,
      onPlay: onPlay,
      onOptions: () => showSongOptions(
        context,
        track,
        onRemove: onRemove,
        removeLabel: removeLabel,
      ),
    ),
  );
}

/// One song of the play queue, its cover round like a record.
class QueueSongRow extends StatelessWidget {
  const QueueSongRow({
    super.key,
    required this.track,
    required this.current,
    required this.onPlay,
    required this.onRemove,
  });

  final Track track;
  final bool current;
  final VoidCallback onPlay;
  final VoidCallback onRemove;

  static double heightOf(BuildContext context) =>
      math.max(59, _textHeight(context) + 15);

  @override
  Widget build(BuildContext context) {
    final tokens = context.followTokens;
    final l10n = AppLocalizations.of(context);
    return Material(
      type: MaterialType.transparency,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: recordShelfPadding),
        child: _PlayableSong(
          track: track,
          playing: current,
          detail: track.artist?.name ?? l10n.get('unknownArtist'),
          leading: Container(
            padding: const EdgeInsets.all(3),
            decoration: BoxDecoration(
              shape: BoxShape.circle,
              border: Border.all(
                color: current ? tokens.brandPrimary : tokens.outline,
                width: 2,
              ),
            ),
            child: _SongCover(
              track,
              size: 40,
              radius: BorderRadius.circular(20),
            ),
          ),
          gap: 14,
          onPlay: onPlay,
          onOptions: () => showSongOptions(
            context,
            track,
            onRemove: onRemove,
            removeLabel: l10n.get('removeFromQueue'),
          ),
        ),
      ),
    );
  }
}

/// One song of an album, artist or playlist, always [heightOf] tall.
class CollectionSongRow extends StatelessWidget {
  const CollectionSongRow({
    super.key,
    required this.track,
    required this.onPlay,
    this.number,
    this.detail,
    this.highlighted = false,
    this.onRemove,
    this.actions,
    this.showDownloaded = true,
    this.showLength = true,
  });

  final Track track;
  final VoidCallback onPlay;

  /// Its place on the album, shown instead of the cover.
  final int? number;
  final String? detail;

  /// Whether its record is the one pulled out of the rack.
  final bool highlighted;

  /// Takes the song out of the playlist.
  final VoidCallback? onRemove;

  /// Buttons at the end, instead of the one for the options.
  final List<Widget>? actions;
  final bool showDownloaded;
  final bool showLength;

  static double heightOf(BuildContext context, {bool numbered = false}) {
    return math.max(numbered ? 58 : 64, _textHeight(context) + 14);
  }

  @override
  Widget build(BuildContext context) {
    final tokens = context.followTokens;
    final number = this.number;
    void showOptions() => showSongOptions(context, track, onRemove: onRemove);
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: recordShelfPadding - 12),
      child: Material(
        color: !highlighted
            ? Colors.transparent
            // The light surface is too close to the page to be seen on it.
            : Theme.of(context).brightness == Brightness.dark
            ? tokens.surface
            : tokens.surfaceElevated,
        shape: Border(bottom: BorderSide(color: tokens.outline, width: 1.5)),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Expanded(
              child: Padding(
                padding: const EdgeInsets.only(left: 12),
                child: _PlayableSong(
                  track: track,
                  detail: detail,
                  leading: number == null
                      ? _SongCover(track)
                      : ConstrainedBox(
                          constraints: const BoxConstraints(minWidth: 22),
                          child: Text(
                            '$number',
                            style: _detailStyle(
                              context,
                            )?.copyWith(fontSize: 17, height: 1.3),
                          ),
                        ),
                  gap: 10,
                  showFavorite: true,
                  showDownloaded: showDownloaded,
                  showLength: showLength,
                  onPlay: onPlay,
                  onOptions: showOptions,
                ),
              ),
            ),
            ...?actions,
            if (actions == null)
              Semantics(
                container: true,
                child: IconButton(
                  tooltip: AppLocalizations.of(
                    context,
                  ).format('moreOptionsNamed', {'title': track.title}),
                  color: tokens.textSecondary,
                  icon: const Icon(Icons.more_horiz_rounded),
                  onPressed: showOptions,
                ),
              ),
          ],
        ),
      ),
    );
  }
}

/// One song while its playlist is being sorted, with a grip to drag it by.
class SortableSongRow extends StatelessWidget {
  const SortableSongRow({
    super.key,
    required this.track,
    required this.index,
    required this.count,
    required this.onMove,
  });

  final Track track;
  final int index;
  final int count;

  /// Moves the song to another place without dragging.
  final ValueChanged<int> onMove;

  @override
  Widget build(BuildContext context) {
    final tokens = context.followTokens;
    final labels = WidgetsLocalizations.of(context);
    return Semantics(
      container: true,
      label: AppLocalizations.of(
        context,
      ).format('moveNamed', {'title': track.title}),
      value: '${index + 1} / $count',
      excludeSemantics: true,
      customSemanticsActions: {
        if (index > 0)
          CustomSemanticsAction(label: labels.reorderItemUp): () =>
              onMove(index - 1),
        if (index < count - 1)
          CustomSemanticsAction(label: labels.reorderItemDown): () =>
              onMove(index + 1),
      },
      child: Padding(
        padding: const EdgeInsets.symmetric(
          horizontal: recordShelfPadding - 12,
        ),
        child: DecoratedBox(
          decoration: BoxDecoration(
            border: Border(
              bottom: BorderSide(color: tokens.outline, width: 1.5),
            ),
          ),
          child: Row(
            children: [
              const SizedBox(width: 12),
              _SongCover(track),
              const SizedBox(width: 14),
              Expanded(
                child: Text(
                  track.title,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: _titleStyle(context, playing: false),
                ),
              ),
              ReorderableDragStartListener(
                index: index,
                child: SizedBox(
                  width: 56,
                  height: double.infinity,
                  child: Icon(
                    Icons.drag_handle_rounded,
                    color: tokens.textSecondary,
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
