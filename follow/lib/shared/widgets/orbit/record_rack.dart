import 'dart:ui' show lerpDouble;

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:follow/core/l10n/l10n.dart';
import 'package:follow/core/theme/follow_theme_tokens.dart';
import 'package:follow/core/theme/spine_colors.dart';
import 'package:follow/data/models/track.dart';
import 'package:follow/data/providers/download_provider.dart';
import 'package:follow/shared/widgets/orbit/record_shelf.dart';
import 'package:follow/shared/widgets/orbit/sleeve.dart';
import 'package:follow/shared/widgets/orbit/vertical_title.dart';
import 'package:follow/shared/widgets/track_cover_image.dart';

const recordRackHeight = 130.0;

/// How big the records of a rack are.
enum RecordRackSize {
  /// One of several racks on a page.
  small(
    height: recordRackHeight,
    cover: 118,
    spine: 38,
    shortestSpine: 106,
    fontSize: 13,
  ),

  /// The only rack, at the top of its page.
  large(height: 160, cover: 140, spine: 40, shortestSpine: 124, fontSize: 14);

  const RecordRackSize({
    required this.height,
    required this.cover,
    required this.spine,
    required this.shortestSpine,
    required this.fontSize,
  });

  final double height;
  final double cover;
  final double spine;
  final double shortestSpine;
  final double fontSize;
}

const _gap = 4.0;
const _openMargin = 6.0;

typedef RecordCallback = void Function(int index);

/// Records standing side by side, showing their spines. Tapping a spine pulls
/// that record out so its cover shows; tapping the cover plays it.
class RecordRack extends StatefulWidget {
  const RecordRack({
    super.key,
    required this.tracks,
    required this.onPlay,
    required this.onOptions,
    this.initialOpenIndex = 0,
    this.size = RecordRackSize.small,
    this.leading,
    this.leadingExtent = 0,
    this.onOpenChanged,
  });

  final List<Track> tracks;
  final RecordCallback onPlay;
  final RecordCallback onOptions;
  final int initialOpenIndex;
  final RecordRackSize size;

  /// Stands before the first record and scrolls with them, [leadingExtent] wide.
  final Widget? leading;
  final double leadingExtent;

  /// Called when another record is pulled out, or the open one moves.
  final RecordCallback? onOpenChanged;

  @override
  State<RecordRack> createState() => _RecordRackState();
}

class _RecordRackState extends State<RecordRack>
    with SingleTickerProviderStateMixin, AutomaticKeepAliveClientMixin {
  late final AnimationController _pull = AnimationController(
    vsync: this,
    value: 1,
  );
  late final CurvedAnimation _curve = CurvedAnimation(
    parent: _pull,
    curve: Curves.easeOutCubic,
  );
  final _scroll = ScrollController();
  late int _open = _clampIndex(widget.initialOpenIndex);
  int? _closing;

  /// What the records look like, kept while they move: the rack is laid out
  /// again on every frame then, but only two of its records change.
  final _faces = <int, ({Widget spine, Widget cover})>{};

  /// A rack keeps its place while it is scrolled off the page.
  @override
  bool get wantKeepAlive => true;

  int _clampIndex(int index) =>
      widget.tracks.isEmpty ? 0 : index.clamp(0, widget.tracks.length - 1);

  @override
  void didUpdateWidget(RecordRack oldWidget) {
    super.didUpdateWidget(oldWidget);
    _faces.clear();
    if (listEquals(oldWidget.tracks, widget.tracks)) return;
    // Follow the open record to its new place after the list changes.
    final openId = _open < oldWidget.tracks.length
        ? oldWidget.tracks[_open].id
        : null;
    _closing = null;
    if (_open < widget.tracks.length && widget.tracks[_open].id == openId) {
      return;
    }
    final moved = widget.tracks.indexWhere((track) => track.id == openId);
    final open = _clampIndex(moved >= 0 ? moved : widget.initialOpenIndex);
    if (open == _open) return;
    _open = open;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) widget.onOpenChanged?.call(_open);
    });
  }

  @override
  void dispose() {
    _curve.dispose();
    _pull.dispose();
    _scroll.dispose();
    super.dispose();
  }

  void _pullOut(int index) {
    if (index == _open) return;
    final tokens = context.followTokens;
    final reduceMotion = MediaQuery.disableAnimationsOf(context);
    setState(() {
      _closing = _open;
      _open = index;
    });
    if (reduceMotion) {
      _pull.value = 1;
    } else {
      _pull
        ..duration = tokens.motionStandard
        ..forward(from: 0);
    }
    _showOpenRecord(reduceMotion ? Duration.zero : tokens.motionStandard);
    widget.onOpenChanged?.call(index);
  }

  void _showOpenRecord(Duration duration) {
    if (!_scroll.hasClients) return;
    final position = _scroll.position;
    final left =
        recordShelfPadding +
        widget.leadingExtent +
        _open * (widget.size.spine + _gap) +
        (_open > 0 ? _openMargin : 0);
    final right = left + widget.size.cover;
    final total =
        recordShelfPadding * 2 +
        widget.leadingExtent +
        (widget.tracks.length - 1) * (widget.size.spine + _gap) +
        widget.size.cover +
        _openMargin * (_open > 0 ? 2 : 1) +
        _gap;
    var target = position.pixels;
    if (right + recordShelfPadding > target + position.viewportDimension) {
      target = right + recordShelfPadding - position.viewportDimension;
    } else if (left - recordShelfPadding < target) {
      target = left - recordShelfPadding;
    }
    final maximum = total - position.viewportDimension;
    target = target.clamp(0.0, maximum < 0 ? 0.0 : maximum);
    if ((target - position.pixels).abs() < 1) return;
    if (duration == Duration.zero) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && _scroll.hasClients) _scroll.jumpTo(target);
      });
    } else {
      _scroll.animateTo(target, duration: duration, curve: Curves.easeOutCubic);
    }
  }

  /// 1 for the record that is out, 0 for one in the row.
  double _openness(int index) {
    if (index == _open) return _curve.value;
    if (index == _closing) return 1 - _curve.value;
    return 0;
  }

  ({Widget spine, Widget cover}) _facesOf(int index) => _faces[index] ??= (
    spine: _Spine(
      track: widget.tracks[index],
      fontSize: widget.size.fontSize,
      onTap: () => _pullOut(index),
      onLongPress: () => widget.onOptions(index),
    ),
    cover: RecordCover(
      track: widget.tracks[index],
      size: widget.size.cover,
      onPlay: () => widget.onPlay(index),
      onOptions: () => widget.onOptions(index),
    ),
  );

  double _extent(int index) {
    final openness = _openness(index);
    final margins = index > 0 ? _openMargin * 2 : _openMargin;
    return lerpDouble(
          widget.size.spine,
          widget.size.cover + margins,
          openness,
        )! +
        _gap;
  }

  @override
  Widget build(BuildContext context) {
    super.build(context);
    final leading = widget.leading;
    final before = leading == null ? 0 : 1;
    return SizedBox(
      height: widget.size.height,
      child: AnimatedBuilder(
        animation: _curve,
        builder: (context, _) => ListView.builder(
          controller: _scroll,
          scrollDirection: Axis.horizontal,
          padding: const EdgeInsets.symmetric(horizontal: recordShelfPadding),
          itemCount: widget.tracks.length + before,
          itemExtentBuilder: (position, _) {
            if (position < before) return widget.leadingExtent;
            final index = position - before;
            return index < widget.tracks.length ? _extent(index) : null;
          },
          itemBuilder: (context, position) {
            if (position < before) {
              return Align(
                alignment: AlignmentDirectional.bottomStart,
                child: leading,
              );
            }
            final index = position - before;
            final openness = _openness(index);
            final faces = _facesOf(index);
            return Padding(
              padding: EdgeInsets.only(
                left: index > 0 ? _openMargin * openness : 0,
                right: _gap + _openMargin * openness,
              ),
              child: Align(
                alignment: Alignment.bottomCenter,
                child: _Record(
                  track: widget.tracks[index],
                  size: widget.size,
                  openness: openness,
                  isOpen: index == _open,
                  spine: faces.spine,
                  cover: faces.cover,
                ),
              ),
            );
          },
        ),
      ),
    );
  }
}

class _Record extends StatelessWidget {
  const _Record({
    required this.track,
    required this.size,
    required this.openness,
    required this.isOpen,
    required this.spine,
    required this.cover,
  });

  final Track track;
  final RecordRackSize size;
  final double openness;
  final bool isOpen;
  final Widget spine;
  final Widget cover;

  @override
  Widget build(BuildContext context) {
    // Sleeves differ a little in height, always the same for one song.
    final spineHeight = size.shortestSpine + stableHash(track.id) % 12 * 2;
    return SizedBox(
      height: lerpDouble(spineHeight, size.cover, openness),
      width: double.infinity,
      child: Stack(
        fit: StackFit.expand,
        children: [
          if (openness > 0)
            ClipRRect(
              borderRadius: sleeveRadius,
              child: OverflowBox(
                alignment: Alignment.topLeft,
                minWidth: size.cover,
                maxWidth: size.cover,
                minHeight: size.cover,
                maxHeight: size.cover,
                child: ExcludeSemantics(excluding: !isOpen, child: cover),
              ),
            ),
          if (openness < 1)
            IgnorePointer(
              ignoring: isOpen,
              child: ExcludeSemantics(
                excluding: isOpen,
                child: Opacity(opacity: 1 - openness, child: spine),
              ),
            ),
        ],
      ),
    );
  }
}

class _Spine extends ConsumerWidget {
  const _Spine({
    required this.track,
    required this.fontSize,
    required this.onTap,
    required this.onLongPress,
  });

  final Track track;
  final double fontSize;
  final VoidCallback onTap;
  final VoidCallback onLongPress;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final colors =
        ref.watch(spineColorsProvider(track.coverUrl)).value ??
        fallbackSpineColors(track);
    const radius = BorderRadius.vertical(top: Radius.circular(3));
    return Semantics(
      container: true,
      button: true,
      label: AppLocalizations.of(
        context,
      ).format('pullOutNamed', {'title': track.title}),
      excludeSemantics: true,
      onTap: onTap,
      onLongPress: onLongPress,
      child: Material(
        color: colors.background,
        borderRadius: radius,
        child: InkWell(
          onTap: onTap,
          onLongPress: onLongPress,
          borderRadius: radius,
          child: Padding(
            padding: const EdgeInsets.fromLTRB(4, 8, 4, 5),
            child: MediaQuery.withClampedTextScaling(
              maxScaleFactor: 1.4,
              child: VerticalTitle(
                track.title,
                style: Theme.of(context).textTheme.labelLarge!.copyWith(
                  color: colors.foreground,
                  fontSize: fontSize,
                  fontWeight: FontWeight.w500,
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// A square cover that plays its track. A long press opens the song options.
class RecordCover extends ConsumerWidget {
  const RecordCover({
    super.key,
    required this.track,
    required this.size,
    required this.onPlay,
    required this.onOptions,
  });

  final Track track;
  final double size;
  final VoidCallback onPlay;
  final VoidCallback onOptions;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final tokens = context.followTokens;
    // A file that is gone from the server plays only from a download.
    final playable =
        track.missingSince == null ||
        track.isDownloaded ||
        (ref.watch(isTrackDownloadedProvider(track.id)).value ?? false);
    final hasCover = track.coverUrl?.trim().isNotEmpty ?? false;
    return Semantics(
      container: true,
      button: true,
      enabled: playable,
      label: AppLocalizations.of(
        context,
      ).format('playNamed', {'title': track.title}),
      excludeSemantics: true,
      onTap: playable ? onPlay : null,
      onLongPress: onOptions,
      child: Opacity(
        opacity: playable ? 1 : 0.45,
        child: SizedBox.square(
          dimension: size,
          child: Stack(
            fit: StackFit.expand,
            children: [
              if (hasCover)
                TrackCoverImage(
                  track: track,
                  size: size,
                  borderRadius: sleeveRadius,
                  memCacheWidth: (size * MediaQuery.devicePixelRatioOf(context))
                      .round(),
                )
              else
                PlainSleeve(
                  title: track.title,
                  colors: fallbackSpineColors(track),
                ),
              Material(
                type: MaterialType.transparency,
                shape: RoundedRectangleBorder(
                  borderRadius: sleeveRadius,
                  side: BorderSide(color: tokens.outline, width: 1.5),
                ),
                clipBehavior: Clip.antiAlias,
                child: InkWell(
                  onTap: playable ? onPlay : null,
                  onLongPress: onOptions,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
