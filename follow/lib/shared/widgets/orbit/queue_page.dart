import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:follow/core/l10n/l10n.dart';
import 'package:follow/core/theme/follow_theme_tokens.dart';
import 'package:follow/data/models/track.dart';
import 'package:follow/data/providers/audio_provider.dart';
import 'package:follow/router/mobile_navigation.dart';
import 'package:follow/shared/gestures/drag_commit.dart';
import 'package:follow/shared/widgets/orbit/pill_buttons.dart';
import 'package:follow/shared/widgets/orbit/record_shelf.dart';
import 'package:follow/shared/widgets/orbit/song_row.dart';
import 'package:follow/shared/widgets/orbit/spinning.dart';
import 'package:follow/shared/widgets/play_queue_sheet.dart';
import 'package:follow/shared/widgets/player/arc_track_switcher.dart';
import 'package:follow/shared/widgets/player/player_mode_control.dart';
import 'package:follow/shared/widgets/player/record_disc.dart';
import 'package:follow/shared/widgets/player/tonearm.dart';
import 'package:follow/shared/widgets/states/app_state_kind.dart';
import 'package:follow/shared/widgets/states/app_state_view.dart';

const queueRecordKey = ValueKey('queue-record');

const _headerHeight = 48.0;
const _recordSize = 236.0;
const _recordTop = 36.0;

/// How large the record is in the queue.
const queueRecordRadius = _recordSize / 2;

/// From the header to the top of the sheet, with the record showing.
const _recordSpace = 152.0;

/// The record of the page that opens the queue. It glides to its place above
/// the songs, and back when the queue closes.
class QueueRecordOrigin {
  const QueueRecordOrigin({
    required this.rect,
    required this.turns,
    required this.progress,
    required this.onStage,
    required this.stage,
  });

  /// Where the record is on the screen while the queue is closed.
  final Rect? Function() rect;
  final Animation<double> turns;

  /// Told how far the queue is open, from 0 to 1. The page hides its own
  /// record as soon as this leaves 0.
  final ValueNotifier<double> progress;

  /// Whether it lies on the record stage, which brings its own rings.
  final bool onStage;

  /// Where the record lies on the stage, now or when it was last shown. The
  /// tonearm keeps its place beside it.
  final Rect? Function() stage;
}

/// Where the queue shows the record, or null on screens without room for it.
Rect? queueRecordRect(BuildContext context) {
  final size = MediaQuery.sizeOf(context);
  final top = MediaQuery.paddingOf(context).top;
  if (usesDesktopNavigation(size.width) ||
      size.height - top < 560 ||
      MediaQuery.textScalerOf(context).scale(18) > 18 * 1.6) {
    return null;
  }
  return Rect.fromLTWH(
    (size.width - _recordSize) / 2,
    top + _headerHeight + _recordTop,
    _recordSize,
    _recordSize,
  );
}

/// Opens the play queue over the page and completes once it has gone again.
/// On phones the record of the page, its [origin], moves along.
Future<void> showPlayQueue(BuildContext context, {QueueRecordOrigin? origin}) {
  if (usesDesktopNavigation(MediaQuery.sizeOf(context).width)) {
    return showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      showDragHandle: false,
      backgroundColor: Colors.transparent,
      sheetAnimationStyle: MediaQuery.disableAnimationsOf(context)
          ? AnimationStyle.noAnimation
          : null,
      builder: (_) => const PlayQueueSheet(),
    );
  }
  final route = _QueueRoute(
    origin: origin,
    animated: !MediaQuery.disableAnimationsOf(context),
  );
  unawaited(Navigator.of(context).push(route));
  return route.completed;
}

class _QueueRoute extends PopupRoute<void> {
  _QueueRoute({required this.origin, required this.animated});

  final QueueRecordOrigin? origin;
  final bool animated;

  @override
  Color? get barrierColor => null;
  @override
  bool get barrierDismissible => false;
  @override
  String? get barrierLabel => null;
  @override
  Duration get transitionDuration =>
      animated ? const Duration(milliseconds: 460) : Duration.zero;

  @override
  Widget buildPage(
    BuildContext context,
    Animation<double> animation,
    Animation<double> secondaryAnimation,
  ) => QueuePage(controller: controller!, origin: origin);
}

/// The queue on phones: a sheet with the songs in the order they will play,
/// rising in front of the lower half of the record. Pulling it down, or a tap
/// beside the record, closes it.
class QueuePage extends ConsumerStatefulWidget {
  const QueuePage({super.key, required this.controller, this.origin});

  /// Opens and closes the page.
  final AnimationController controller;
  final QueueRecordOrigin? origin;

  @override
  ConsumerState<QueuePage> createState() => _QueuePageState();
}

class _QueuePageState extends ConsumerState<QueuePage> {
  static const _curve = Cubic(0.3, 0.75, 0.2, 1);

  late Rect? _from = widget.origin?.rect();
  late Rect? _stage = widget.origin?.stage();
  bool _dragging = false;

  /// The controller, and how far the page was open, when it last set off.
  double _startValue = 0;
  double _startOpen = 0;
  double _open = 0;

  ScrollController? _scroll;

  /// Gives the rows new keys once one was swiped away, as the same song can be
  /// in the queue twice.
  int _removals = 0;

  /// Without a queue, the playing song stands alone.
  bool get _standsAlone => ref.read(playQueueProvider).isEmpty;

  List<int> _order() => playOrderOf(
    queueLength: ref.read(playQueueProvider).length,
    mode: ref.read(playerModeProvider),
    shuffledIndices: ref.read(shuffledIndicesProvider),
  );

  /// Where the list has to be for the current song to be the second in view.
  double _currentOffset() {
    final place = _order().indexOf(ref.read(currentIndexProvider));
    return math.max(0, place - 1) * QueueSongRow.heightOf(context);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _scroll ??= ScrollController(initialScrollOffset: _currentOffset());
  }

  @override
  void initState() {
    super.initState();
    widget.controller
      ..addListener(_updateOpen)
      ..addStatusListener(_updateDirection);
    // Without an animation, it was open before anyone could listen.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _updateOpen();
    });
  }

  @override
  void dispose() {
    widget.controller
      ..removeListener(_updateOpen)
      ..removeStatusListener(_updateDirection);
    _scroll?.dispose();
    super.dispose();
  }

  void _updateOpen() {
    _open = _openAt(widget.controller.value);
    widget.origin?.progress.value = _open;
  }

  /// Eases out of wherever the page was, in either direction; a finger moves
  /// it evenly.
  double _openAt(double value) {
    if (_dragging) return value;
    switch (widget.controller.status) {
      case AnimationStatus.forward || AnimationStatus.completed:
        if (_startValue >= 1) return 1;
        final part = (value - _startValue) / (1 - _startValue);
        return _startOpen +
            (1 - _startOpen) * _curve.transform(part.clamp(0, 1));
      case AnimationStatus.reverse || AnimationStatus.dismissed:
        if (_startValue <= 0) return 0;
        final part = 1 - value / _startValue;
        return _startOpen * (1 - _curve.transform(part.clamp(0, 1)));
    }
  }

  void _updateDirection(AnimationStatus status) {
    if (_dragging || !status.isAnimating) return;
    _startValue = widget.controller.value;
    _startOpen = _open;
    // The page below may have been laid out anew since.
    _from = widget.origin?.rect() ?? _from;
    _stage = widget.origin?.stage() ?? _stage;
  }

  void _close() => Navigator.pop(context);

  void _dragStart(DragStartDetails details) {
    _dragging = true;
    widget.controller.value = _open;
  }

  void _dragUpdate(DragUpdateDetails details, double travel) {
    if (!_dragging) return;
    // It is gone only once it was let go.
    widget.controller.value =
        (widget.controller.value - details.delta.dy / travel).clamp(0.01, 1);
  }

  void _dragEnd(double velocity, double travel) {
    if (!_dragging) return;
    _dragging = false;
    _startValue = _startOpen = _open;
    final close = shouldCommitDrag(
      distance: (1 - _open) * travel,
      velocity: velocity,
      threshold: 88,
    );
    if (close) {
      _close();
    } else {
      widget.controller.forward();
    }
  }

  /// Playback failures reach the player's banner on their own.
  void _run(Future<void> action) =>
      unawaited(action.then<void>((_) {}, onError: (_, _) {}));

  void _play(int index, {required bool current}) {
    final service = ref.read(audioPlayerServiceProvider);
    if (!current) {
      _run(service.playQueueItemAt(index));
    } else if (!(ref.read(isPlayingProvider).value ?? false)) {
      _run(service.play());
    }
  }

  void _remove(int index) {
    final service = ref.read(audioPlayerServiceProvider);
    _run(
      _standsAlone ? service.clearQueue() : service.removeQueueItemAt(index),
    );
    setState(() => _removals++);
  }

  Future<void> _clear() async {
    final l10n = AppLocalizations.of(context);
    final confirmed = await confirmInSheet(
      context,
      title: l10n.get('clearQueueTitle'),
      text: l10n.get('clearQueueConfirm'),
      confirmLabel: l10n.get('clear'),
    );
    if (!confirmed || !mounted) return;
    _run(ref.read(audioPlayerServiceProvider).clearQueue());
    Navigator.pop(context);
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final tokens = context.followTokens;
    final queue = ref.watch(playQueueProvider);
    final current = ref.watch(currentTrackProvider);
    final currentIndex = ref.watch(currentIndexProvider);
    final mode = ref.watch(playerModeProvider);
    ref.watch(shuffledIndicesProvider);
    ref.listen(playerModeProvider, (_, _) {
      // Another mode is another order, so find the current song again.
      WidgetsBinding.instance.addPostFrameCallback((_) {
        final scroll = _scroll;
        if (!mounted || scroll == null || !scroll.hasClients) return;
        scroll.jumpTo(
          math.min(_currentOffset(), scroll.position.maxScrollExtent),
        );
      });
    });

    final alone = queue.isEmpty && current != null;
    final tracks = alone ? [current] : queue;
    final order = alone ? const [0] : _order();
    final size = MediaQuery.sizeOf(context);
    final header = MediaQuery.paddingOf(context).top + _headerHeight;
    final recordRect = current == null ? null : queueRecordRect(context);
    final sheetTop = header + (recordRect == null ? 4 : _recordSpace);
    final travel = size.height - sheetTop + 2;
    final onStage = recordRect != null && (widget.origin?.onStage ?? false);
    final stage = _stage;
    final playing = ref.watch(isPlayingProvider).value ?? false;

    return Scaffold(
      backgroundColor: Colors.transparent,
      resizeToAvoidBottomInset: false,
      body: GestureDetector(
        behavior: HitTestBehavior.opaque,
        excludeFromSemantics: true,
        onTap: _close,
        onVerticalDragStart: _dragStart,
        onVerticalDragUpdate: (details) => _dragUpdate(details, travel),
        onVerticalDragEnd: (details) =>
            _dragEnd(details.velocity.pixelsPerSecond.dy, travel),
        onVerticalDragCancel: () => _dragEnd(0, travel),
        child: Stack(
          children: [
            if (!onStage)
              Positioned.fill(
                child: AnimatedBuilder(
                  animation: widget.controller,
                  builder: (context, _) => CustomPaint(
                    painter: _BackdropPainter(
                      record: recordRect == null ? null : _recordAt(recordRect),
                      pivot: stage == null
                          ? null
                          : Tonearm.pivotFor(stage.center, stage.width / 2),
                      open: _open,
                      tokens: tokens,
                    ),
                  ),
                ),
              ),
            if (current != null && recordRect != null)
              Positioned.fromRect(
                rect: recordRect,
                child: AnimatedBuilder(
                  animation: widget.controller,
                  builder: (context, _) {
                    final now = _recordAt(recordRect);
                    final shift = now.center - recordRect.center;
                    return Transform.translate(
                      offset: shift,
                      child: Transform.scale(
                        scale: now.width / recordRect.width,
                        child: _Record(
                          track: current,
                          open: _open,
                          turns: widget.origin?.turns,
                        ),
                      ),
                    );
                  },
                ),
              ),
            if (current != null && recordRect != null && stage != null)
              Positioned.fromRect(
                rect: Tonearm.rectFor(stage.center, stage.width / 2),
                child: AnimatedBuilder(
                  animation: widget.controller,
                  builder: (context, _) => Opacity(
                    opacity: onStage ? 1 : _open,
                    child: Tonearm(
                      onRecord: playing,
                      inQueue: Tonearm.turnsInQueue(
                        stage: stage,
                        record: recordRect,
                      ),
                      open: _open,
                    ),
                  ),
                ),
              ),
            Positioned(
              top: header - _headerHeight,
              left: 0,
              child: SafeArea(
                top: false,
                bottom: false,
                child: Padding(
                  padding: const EdgeInsets.only(left: 12),
                  child: AnimatedBuilder(
                    animation: widget.controller,
                    builder: (context, child) => Opacity(
                      // The player has the same button in the same place.
                      opacity: onStage ? 1 : _open,
                      child: child,
                    ),
                    child: IconButton(
                      tooltip: l10n.get('close'),
                      color: tokens.textPrimary,
                      icon: const Icon(
                        Icons.keyboard_arrow_down_rounded,
                        size: 30,
                      ),
                      onPressed: _close,
                    ),
                  ),
                ),
              ),
            ),
            Positioned.fill(
              top: sheetTop,
              child: AnimatedBuilder(
                animation: widget.controller,
                builder: (context, child) => Transform.translate(
                  offset: Offset(0, (1 - _open) * travel),
                  child: child,
                ),
                child: _buildSheet(
                  context,
                  tracks: tracks,
                  order: order,
                  alone: alone,
                  currentIndex: currentIndex,
                  mode: mode,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  /// The record on its way between the page below and its place up here.
  Rect _recordAt(Rect place) => Rect.lerp(_from ?? place, place, _open)!;

  Widget _buildSheet(
    BuildContext context, {
    required List<Track> tracks,
    required List<int> order,
    required bool alone,
    required int currentIndex,
    required PlayMode mode,
  }) {
    final l10n = AppLocalizations.of(context);
    final tokens = context.followTokens;
    return GestureDetector(
      // A tap on the sheet itself is not one beside it.
      onTap: () {},
      excludeFromSemantics: true,
      // Read on its own, not mixed with the record it overlaps.
      child: Semantics(
        container: true,
        explicitChildNodes: true,
        child: RepaintBoundary(
          child: CustomPaint(
            painter: _PanelPainter(tokens),
            child: SafeArea(
              top: false,
              bottom: false,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  SizedBox(
                    height: 40,
                    child: Align(
                      alignment: const Alignment(0, 0.15),
                      child: Container(
                        width: 40,
                        height: 5,
                        decoration: BoxDecoration(
                          color: Color.lerp(
                            tokens.outline,
                            tokens.plankEdge,
                            0.42,
                          ),
                          borderRadius: BorderRadius.circular(2.5),
                        ),
                      ),
                    ),
                  ),
                  _Heading(
                    count: tracks.length,
                    mode: mode,
                    onClear: tracks.isEmpty ? null : _clear,
                  ),
                  const SizedBox(height: 8),
                  Expanded(
                    child: tracks.isEmpty
                        ? SafeArea(
                            top: false,
                            child: AppStateView(
                              kind: AppStateKind.nothingPlaying,
                              title: l10n.get('emptyQueue'),
                              description: l10n.get('emptyQueueDesc'),
                            ),
                          )
                        : ListView.builder(
                            controller: _scroll,
                            padding: EdgeInsets.only(
                              bottom: MediaQuery.paddingOf(context).bottom + 12,
                            ),
                            itemExtent: QueueSongRow.heightOf(context),
                            itemCount: order.length,
                            itemBuilder: (context, place) {
                              final index = order[place];
                              final track = tracks[index];
                              final isCurrent = alone || index == currentIndex;
                              return Dismissible(
                                key: ValueKey((track.id, index, _removals)),
                                direction: DismissDirection.endToStart,
                                resizeDuration: null,
                                onDismissed: (_) => _remove(index),
                                background: ColoredBox(
                                  color: tokens.surfaceElevated,
                                  child: Align(
                                    alignment: Alignment.centerRight,
                                    child: Padding(
                                      padding: const EdgeInsets.only(
                                        right: recordShelfPadding,
                                      ),
                                      child: Icon(
                                        Icons.playlist_remove_rounded,
                                        color: tokens.textPrimary,
                                      ),
                                    ),
                                  ),
                                ),
                                child: QueueSongRow(
                                  track: track,
                                  current: isCurrent,
                                  onPlay: () =>
                                      _play(index, current: isCurrent),
                                  onRemove: () => _remove(index),
                                ),
                              );
                            },
                          ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// How many songs there are, the switch for the play mode, and the way to
/// clear them all.
class _Heading extends ConsumerWidget {
  const _Heading({
    required this.count,
    required this.mode,
    required this.onClear,
  });

  final int count;
  final PlayMode mode;
  final VoidCallback? onClear;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    final tokens = context.followTokens;
    final textTheme = Theme.of(context).textTheme;
    void nextMode() =>
        unawaited(ref.read(playerModeProvider.notifier).nextMode());
    ButtonStyle style(Color color) => TextButton.styleFrom(
      foregroundColor: color,
      minimumSize: const Size(48, 48),
      padding: const EdgeInsets.symmetric(horizontal: 10),
      textStyle: textTheme.titleMedium?.copyWith(
        fontSize: 17,
        fontWeight: FontWeight.w500,
      ),
    );
    // The number of songs matters more than the name of the mode.
    final named =
        MediaQuery.sizeOf(context).width >=
        MediaQuery.textScalerOf(context).scale(350);
    return Padding(
      padding: const EdgeInsets.only(left: recordShelfPadding, right: 12),
      child: Row(
        children: [
          Expanded(
            child: Semantics(
              container: true,
              header: true,
              child: Text.rich(
                TextSpan(
                  text: l10n.get('queue'),
                  children: [
                    TextSpan(
                      text: ' $count',
                      style: TextStyle(color: tokens.textSecondary),
                    ),
                  ],
                ),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: textTheme.headlineSmall?.copyWith(
                  fontSize: 24,
                  fontWeight: FontWeight.w500,
                ),
              ),
            ),
          ),
          Semantics(
            container: true,
            button: true,
            label: mode.tooltip(l10n),
            excludeSemantics: true,
            onTap: nextMode,
            child: named
                ? TextButton.icon(
                    style: style(tokens.brandPrimary),
                    icon: Icon(mode.icon, size: 22),
                    label: Text(mode.label(l10n)),
                    onPressed: nextMode,
                  )
                : IconButton(
                    color: tokens.brandPrimary,
                    icon: Icon(mode.icon, size: 22),
                    onPressed: nextMode,
                  ),
          ),
          if (onClear != null)
            TextButton(
              style: style(tokens.textPrimary),
              onPressed: onClear,
              child: Text(l10n.get('clear')),
            ),
        ],
      ),
    );
  }
}

/// The playing record inside its ring.
class _Record extends ConsumerWidget {
  const _Record({required this.track, required this.open, required this.turns});

  final Track track;
  final double open;

  /// Left out, the record turns on its own.
  final Animation<double>? turns;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final playing = ref.watch(isPlayingProvider).value ?? false;
    final service = ref.watch(audioPlayerServiceProvider);
    void toggle() => unawaited(
      (playing ? service.pause() : service.play()).then<void>(
        (_) {},
        onError: (_, _) {},
      ),
    );
    Widget disc(Animation<double> turns) => RecordDisc(
      key: queueRecordKey,
      track: track,
      size: _recordSize,
      turns: turns,
      isPlaying: playing,
      onTogglePlay: toggle,
    );
    final turns = this.turns;

    return Stack(
      clipBehavior: Clip.none,
      children: [
        Positioned.fill(
          child: CustomPaint(
            painter: _RecordRingPainter(
              context.followTokens.brandPrimary.withValues(
                alpha: math.max(0, open * 2 - 1),
              ),
            ),
          ),
        ),
        if (turns != null)
          disc(turns)
        else
          SpinBuilder(
            spinning: playing,
            turn: recordTurn,
            builder: (_, turns) => disc(turns),
          ),
      ],
    );
  }
}

class _RecordRingPainter extends CustomPainter {
  const _RecordRingPainter(this.color);

  final Color color;

  @override
  void paint(Canvas canvas, Size size) => canvas.drawCircle(
    size.center(Offset.zero),
    size.width / 2 * queueRecordRing / 138,
    Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 5
      ..color = color,
  );

  @override
  bool shouldRepaint(_RecordRingPainter oldDelegate) =>
      color != oldDelegate.color;
}

/// Covers the page below as the queue opens, with rings around the record.
class _BackdropPainter extends CustomPainter {
  const _BackdropPainter({
    required this.record,
    required this.pivot,
    required this.open,
    required this.tokens,
  });

  final Rect? record;

  /// Of the tonearm.
  final Offset? pivot;
  final double open;
  final FollowThemeTokens tokens;

  @override
  void paint(Canvas canvas, Size size) {
    canvas.drawRect(
      Offset.zero & size,
      Paint()..color = tokens.background.withValues(alpha: open),
    );
    final record = this.record;
    if (record == null) return;
    paintRecordRings(
      canvas,
      center: record.center,
      radii: recordRingRadii(
        center: record.center,
        scale: record.width / 276,
        pivot: pivot,
        // The tonearm fades in together with the rings, already on its own.
        open: 1,
      ),
      tokens: tokens,
      opacity: open,
    );
  }

  @override
  bool shouldRepaint(_BackdropPainter oldDelegate) =>
      record != oldDelegate.record ||
      pivot != oldDelegate.pivot ||
      open != oldDelegate.open ||
      tokens != oldDelegate.tokens;
}

/// The wide circle the songs are on. Its edge drops by the same amount at the
/// sides of any screen.
class _PanelPainter extends CustomPainter {
  const _PanelPainter(this.tokens);

  final FollowThemeTokens tokens;

  static const _drop = 38.0;

  Path _panel(Size size) {
    final half = size.width / 2;
    final radius = (half * half + _drop * _drop) / (2 * _drop);
    return Path()
      ..moveTo(0, _drop)
      ..arcToPoint(Offset(size.width, _drop), radius: Radius.circular(radius))
      ..lineTo(size.width, size.height)
      ..lineTo(0, size.height)
      ..close();
  }

  @override
  void paint(Canvas canvas, Size size) {
    final panel = _panel(size);
    canvas
      ..drawPath(panel, Paint()..color = tokens.surface)
      ..clipRect(Rect.fromLTWH(0, -2, size.width, _drop + 2))
      ..drawPath(
        panel,
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = 1.5
          ..color = tokens.outline,
      );
  }

  @override
  bool shouldRepaint(_PanelPainter oldDelegate) => tokens != oldDelegate.tokens;
}
