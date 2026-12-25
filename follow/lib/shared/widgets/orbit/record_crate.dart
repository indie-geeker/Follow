import 'dart:math' as math;
import 'dart:ui' show lerpDouble;

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:follow/core/l10n/l10n.dart';
import 'package:follow/core/theme/follow_theme_tokens.dart';
import 'package:follow/core/theme/spine_colors.dart';
import 'package:follow/data/models/track.dart';
import 'package:follow/shared/widgets/orbit/vertical_title.dart';

const _crateHeight = 170.0;
const _spineWidth = 39.25;
const _slotWidth = _spineWidth + 4;
const _sidePadding = 12.0;

/// How far down a record goes that nobody is looking for.
const _sunkTop = 122.0;
const _riseDuration = Duration(milliseconds: 380);
const _sinkDuration = Duration(milliseconds: 130);

/// A crate of records seen from the front. The [tracks] stand up; when they
/// change, the old ones sink back in and the new ones rise one after another.
class RecordCrate extends StatefulWidget {
  const RecordCrate({
    super.key,
    required this.tracks,
    required this.onPull,
    required this.onOptions,
    required this.onNearEnd,
    this.sunk = const [],
    this.selectedId,
  });

  final List<Track> tracks;

  /// Records that stay down and fill the room behind the others.
  final List<Track> sunk;
  final String? selectedId;
  final ValueChanged<Track> onPull;
  final ValueChanged<Track> onOptions;

  /// Called while the last of the [tracks] are close, to load more of them.
  final VoidCallback onNearEnd;

  @override
  State<RecordCrate> createState() => _RecordCrateState();
}

class _RecordCrateState extends State<RecordCrate> {
  final _scroll = ScrollController();

  int _selectedIndex(RecordCrate crate) => crate.selectedId == null
      ? -1
      : crate.tracks.indexWhere((track) => track.id == crate.selectedId);

  @override
  void initState() {
    super.initState();
    _scroll.addListener(_checkEnd);
    _showSelected();
  }

  @override
  void didUpdateWidget(RecordCrate oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.selectedId != widget.selectedId ||
        _selectedIndex(oldWidget) != _selectedIndex(widget)) {
      _showSelected();
    }
  }

  @override
  void dispose() {
    _scroll.dispose();
    super.dispose();
  }

  void _checkEnd() {
    final position = _scroll.position;
    final shown = position.pixels + position.viewportDimension;
    if (shown > widget.tracks.length * _slotWidth - 400) widget.onNearEnd();
  }

  void _showSelected() => WidgetsBinding.instance.addPostFrameCallback((_) {
    if (!mounted || !_scroll.hasClients) return;
    final position = _scroll.position;
    final index = _selectedIndex(widget);
    var target = position.pixels;
    if (index < 0) {
      // Nothing is out: start over at the front of the crate.
      target = 0;
    } else {
      const margin = 24.0;
      final left = _sidePadding + index * _slotWidth;
      final right = left + _spineWidth;
      if (right + margin > target + position.viewportDimension) {
        target = right + margin - position.viewportDimension;
      } else if (left - margin < target) {
        target = left - margin;
      }
    }
    target = target.clamp(0.0, position.maxScrollExtent);
    if ((target - position.pixels).abs() < 1) return;
    if (MediaQuery.disableAnimationsOf(context)) {
      _scroll.jumpTo(target);
    } else {
      _scroll.animateTo(
        target,
        duration: context.followTokens.motionStandard,
        curve: Curves.easeOutCubic,
      );
    }
  });

  @override
  Widget build(BuildContext context) => SizedBox(
    height: _crateHeight,
    child: ClipRect(
      child: Stack(
        fit: StackFit.expand,
        children: [
          Positioned(
            left: 0,
            right: 0,
            top: 112,
            bottom: 0,
            child: ColoredBox(color: context.followTokens.vinyl),
          ),
          LayoutBuilder(
            builder: (context, constraints) {
              final room =
                  ((constraints.maxWidth - _sidePadding * 2) / _slotWidth)
                      .ceil();
              final up = widget.tracks.length;
              return ListView.builder(
                controller: _scroll,
                scrollDirection: Axis.horizontal,
                keyboardDismissBehavior:
                    ScrollViewKeyboardDismissBehavior.onDrag,
                padding: const EdgeInsets.symmetric(horizontal: _sidePadding),
                itemExtent: _slotWidth,
                itemCount: math.max(
                  up,
                  math.min(room, up + widget.sunk.length),
                ),
                itemBuilder: (context, index) {
                  final track = index < up
                      ? widget.tracks[index]
                      : widget.sunk[index - up];
                  return _Slot(
                    track: track,
                    up: index < up,
                    selected: index < up && track.id == widget.selectedId,
                    delay: Duration(milliseconds: 45 * math.min(index, 8)),
                    onPull: () => widget.onPull(track),
                    onOptions: () => widget.onOptions(track),
                  );
                },
              );
            },
          ),
        ],
      ),
    ),
  );
}

/// One place in the crate. When another record takes it, the one that stands
/// there sinks first.
class _Slot extends StatefulWidget {
  const _Slot({
    required this.track,
    required this.up,
    required this.selected,
    required this.delay,
    required this.onPull,
    required this.onOptions,
  });

  final Track track;
  final bool up;
  final bool selected;
  final Duration delay;
  final VoidCallback onPull;
  final VoidCallback onOptions;

  double get top => !up
      ? _sunkTop
      : selected
      ? 4
      // Records stand a little unevenly, always the same for one song.
      : 20.0 - stableHash(track.id) % 5 * 2;

  @override
  State<_Slot> createState() => _SlotState();
}

class _SlotState extends State<_Slot> with SingleTickerProviderStateMixin {
  late final _move = AnimationController(vsync: this)
    ..addStatusListener((status) {
      // The old record is down now.
      if (status == AnimationStatus.completed && _shown.id != widget.track.id) {
        setState(_swap);
      }
    });
  late Track _shown = widget.track;
  late double _from = widget.top;
  late double _to = widget.top;
  Curve _curve = Curves.linear;

  double get _top => lerpDouble(_from, _to, _curve.transform(_move.value))!;

  @override
  void didUpdateWidget(_Slot oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (MediaQuery.disableAnimationsOf(context)) {
      _move.stop();
      _shown = widget.track;
      _from = _to = widget.top;
    } else if (_shown.id == widget.track.id) {
      _shown = widget.track;
      if (_to != widget.top) {
        final rises = _to == _sunkTop;
        _go(widget.top, _riseDuration, rises ? widget.delay : Duration.zero);
      }
    } else if (_to != _sunkTop) {
      _go(_sunkTop, _sinkDuration);
    } else if (!_move.isAnimating) {
      _swap();
    }
  }

  void _swap() {
    _shown = widget.track;
    _from = _to = _sunkTop;
    if (widget.up) _go(widget.top, _riseDuration, widget.delay);
  }

  void _go(double to, Duration duration, [Duration delay = Duration.zero]) {
    _from = _top;
    _to = to;
    final total = duration + delay;
    _curve = Interval(
      delay.inMilliseconds / total.inMilliseconds,
      1,
      curve: to == _sunkTop ? Curves.easeIn : const Cubic(0.2, 0.9, 0.3, 1.15),
    );
    _move
      ..duration = total
      ..forward(from: 0);
  }

  @override
  void dispose() {
    _move.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final ready = widget.up && _shown.id == widget.track.id;
    // Built here rather than on every frame of the move below.
    Widget spine({required bool showTitle}) => _Spine(
      track: _shown,
      selected: ready && widget.selected,
      showTitle: showTitle,
      onTap: widget.onPull,
      onLongPress: widget.onOptions,
    );
    final titled = spine(showTitle: true);
    final blank = spine(showTitle: false);
    return Padding(
      padding: const EdgeInsets.only(right: _slotWidth - _spineWidth),
      child: IgnorePointer(
        ignoring: !ready,
        child: ExcludeSemantics(
          excluding: !widget.up,
          child: AnimatedBuilder(
            animation: _move,
            builder: (context, _) {
              final top = _top;
              final sunk = ((top - 20) / (_sunkTop - 20)).clamp(0.0, 1.0);
              return Stack(
                clipBehavior: Clip.none,
                children: [
                  Positioned(
                    left: 0,
                    right: 0,
                    top: top,
                    height: 200,
                    child: Opacity(
                      opacity: 1 - 0.6 * sunk,
                      child: sunk < 0.6 ? titled : blank,
                    ),
                  ),
                ],
              );
            },
          ),
        ),
      ),
    );
  }
}

class _Spine extends ConsumerWidget {
  const _Spine({
    required this.track,
    required this.selected,
    required this.showTitle,
    required this.onTap,
    required this.onLongPress,
  });

  final Track track;
  final bool selected;
  final bool showTitle;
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
      selected: selected,
      label: AppLocalizations.of(
        context,
      ).format('pullOutNamed', {'title': track.title}),
      excludeSemantics: true,
      onTap: onTap,
      onLongPress: onLongPress,
      child: Material(
        color: colors.background,
        borderRadius: radius,
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: onTap,
          onLongPress: onLongPress,
          child: Stack(
            children: [
              if (selected)
                Container(height: 5, color: context.followTokens.brandPrimary),
              if (showTitle)
                Container(
                  height: 150,
                  padding: const EdgeInsets.fromLTRB(4, 12, 4, 0),
                  alignment: Alignment.topCenter,
                  child: MediaQuery.withClampedTextScaling(
                    maxScaleFactor: 1.4,
                    child: VerticalTitle(
                      track.title,
                      style: Theme.of(context).textTheme.labelLarge!.copyWith(
                        color: colors.foreground,
                        fontSize: 14,
                        fontWeight: FontWeight.w500,
                      ),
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
