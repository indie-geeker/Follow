import 'package:follow/shared/widgets/player/audio_quality_menu.dart';
import 'dart:async';
import 'dart:math' as math;
import 'dart:ui';

import 'package:auto_route/auto_route.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter/services.dart';
import 'package:follow/data/providers/audio_provider.dart';
import 'package:follow/data/providers/lyrics_provider.dart';
import 'package:follow/data/providers/playlist_provider.dart';
import 'package:follow/data/models/lyric_line.dart';
import 'package:follow/data/models/track.dart';
import 'package:follow/core/l10n/l10n.dart';
import 'package:follow/core/theme/follow_theme_tokens.dart';
import 'package:follow/core/theme/player_palette.dart';
import 'package:follow/core/theme/player_palette_provider.dart';
import 'package:follow/core/utils/duration_utils.dart';
import 'package:follow/core/utils/snackbar_helper.dart';
import 'package:follow/features/player/player_track_intent.dart';
import 'package:follow/shared/gestures/drag_commit.dart';
import 'package:follow/shared/widgets/lyrics/interactive_lyrics_view.dart';
import 'package:follow/shared/widgets/marquee_text.dart';
import 'package:follow/shared/widgets/mini_player.dart';
import 'package:follow/shared/widgets/play_queue_sheet.dart';
import 'package:follow/shared/widgets/player/folded_track_queue.dart';
import 'package:follow/shared/widgets/player/player_cover_art.dart';
import 'package:follow/shared/widgets/player/player_aurora_background.dart';
import 'package:follow/shared/widgets/player/player_main_controls.dart';
import 'package:follow/shared/widgets/player/player_volume_control.dart';
import 'package:follow/shared/widgets/player/playlist_gallery_drawer.dart';
import 'package:follow/shared/widgets/player_progress_bar.dart';
import 'package:follow/shared/widgets/states/app_state_kind.dart';
import 'package:follow/shared/widgets/states/app_state_view.dart';
import 'package:follow/shared/widgets/surfaces/app_sheet.dart';
import 'package:follow/shared/widgets/surfaces/aurora_background.dart';
import 'package:follow/shared/widgets/surfaces/glass_panel.dart';
import 'package:follow/shared/widgets/track_options_sheet.dart';
import 'package:follow/router/app_router.dart';

const playerPlaylistPullHandleKey = ValueKey('player-playlist-pull-handle');
const playerPlaylistGalleryKey = ValueKey('player-playlist-gallery');
const playerPlaylistGalleryOpacityKey = ValueKey(
  'player-playlist-gallery-opacity',
);
const playerPlaylistGalleryPointerKey = ValueKey(
  'player-playlist-gallery-pointer',
);
const playerPlaylistGallerySemanticsKey = ValueKey(
  'player-playlist-gallery-semantics',
);
const playerPlaylistGuidanceOpacityKey = ValueKey(
  'player-playlist-guidance-opacity',
);
const playerPlaylistCloseSurfaceKey = ValueKey('player-playlist-close-surface');
const playerTopChromeSurfaceKey = ValueKey('player-top-chrome-surface');
const playerLyricsSurfaceKey = ValueKey('player-lyrics-surface');
const playerQueueSurfaceKey = ValueKey('player-queue-surface');
const playerPageDismissGestureKey = ValueKey('player-page-dismiss-gesture');
const playerPageTransformKey = ValueKey('player-page-transform');
const playerPageOpaqueUnderlayKey = ValueKey('player-page-opaque-underlay');

enum _PlayerVisualMode { record, lyrics }

typedef _QueueOccurrence = ({String trackId, int queueIndex});

@RoutePage()
class PlayerPage extends ConsumerStatefulWidget {
  const PlayerPage({super.key});

  @override
  ConsumerState<PlayerPage> createState() => _PlayerPageState();
}

class _PlayerPageState extends ConsumerState<PlayerPage> {
  static const _playlistOpenThreshold = 88.0;
  static const _playlistCloseThreshold = 64.0;
  static const _pageDismissFraction = 0.16;
  static const _foldedQueueIdleDuration = Duration(seconds: 2);
  static const _trackCommitIdleDuration = Duration(milliseconds: 120);

  _PlayerVisualMode _visualMode = _PlayerVisualMode.record;
  double _playlistPullDistance = 0;
  double _lyricsHorizontalDrag = 0;
  Offset _recordVisualOffset = Offset.zero;
  double _queueRevealProgress = 0;
  bool _playlistGalleryOpen = false;
  bool _playlistDragActive = false;
  double _playlistDragOrigin = 0;
  bool _queueOpen = false;
  bool _recordGestureActive = false;
  bool _lyricsGestureActive = false;
  PlayerTrackIntent? _trackIntent;
  Timer? _trackCommitTimer;
  int _trackCommitGeneration = 0;
  bool _trackVisualSettling = false;
  final Map<int, _QueueOccurrence> _submittedOccurrences = {};
  bool _foldedQueueInteractionActive = false;
  bool _pageDismissDragActive = false;
  bool _pageDismissInProgress = false;
  double _pageDismissOffset = 0;
  int? _pageDismissPointer;
  Offset? _pageDismissDragOrigin;
  VelocityTracker? _pageDismissVelocityTracker;
  final _topChromeDismissExclusionKey = GlobalKey();
  final _pullStripDismissExclusionKey = GlobalKey();
  final _recordDismissExclusionKey = GlobalKey();
  final _controlDeckDismissExclusionKey = GlobalKey();
  Timer? _foldedQueueAutoCloseTimer;

  bool get _hasTransientLayer =>
      _playlistGalleryOpen ||
      _queueOpen ||
      _visualMode != _PlayerVisualMode.record;

  Color _foregroundColor(BuildContext context, {double alpha = 1.0}) {
    final baseColor = context.followTokens.textPrimary;
    return alpha < 1.0 ? baseColor.withValues(alpha: alpha) : baseColor;
  }

  @override
  void dispose() {
    _cancelTrackCommitTimer();
    _foldedQueueAutoCloseTimer?.cancel();
    super.dispose();
  }

  void _cancelFoldedQueueAutoClose() {
    _foldedQueueAutoCloseTimer?.cancel();
    _foldedQueueAutoCloseTimer = null;
  }

  void _scheduleFoldedQueueAutoClose() {
    _cancelFoldedQueueAutoClose();
    if (!_queueOpen || _foldedQueueInteractionActive) return;
    _foldedQueueAutoCloseTimer = Timer(_foldedQueueIdleDuration, () {
      if (!mounted || !_queueOpen || _foldedQueueInteractionActive) return;
      _closeQueue();
    });
  }

  void _handleFoldedQueueInteractionStart() {
    _foldedQueueInteractionActive = true;
    _cancelFoldedQueueAutoClose();
  }

  void _handleFoldedQueueInteractionSettled() {
    _foldedQueueInteractionActive = false;
  }

  void _handleFoldedQueueScrollSettled() {
    _foldedQueueInteractionActive = false;
    _scheduleFoldedQueueAutoClose();
  }

  void _dismissFoldedQueueForExternalInteraction() {
    if (_queueOpen || _queueRevealProgress > 0) _closeQueue();
  }

  bool _consumeRecordInteractionIfQueueOpen() {
    if (!_queueOpen && _queueRevealProgress <= 0) return false;
    _closeQueue();
    return true;
  }

  void _showMoreMenu(BuildContext context, Track track) {
    _dismissFoldedQueueForExternalInteraction();
    showAppSheet<void>(
      context,
      builder: (_) => TrackOptionsSheet(track: track),
    );
  }

  void _showRecord() {
    setState(() {
      _visualMode = _PlayerVisualMode.record;
      _queueOpen = false;
      _queueRevealProgress = 0;
      _recordVisualOffset = Offset.zero;
      _lyricsHorizontalDrag = 0;
    });
  }

  void _showQueue(double revealDistance) {
    _restoreTrackIntentToCurrent();
    setState(() {
      _playlistGalleryOpen = false;
      _playlistPullDistance = 0;
      _visualMode = _PlayerVisualMode.record;
      _queueOpen = true;
      _queueRevealProgress = 1;
      _recordVisualOffset = Offset(revealDistance, 0);
    });
  }

  void _showLyrics(double pageWidth) {
    _flushTrackIntent();
    setState(() {
      _playlistGalleryOpen = false;
      _playlistPullDistance = 0;
      _queueOpen = false;
      _queueRevealProgress = 0;
      _visualMode = _PlayerVisualMode.lyrics;
      _recordVisualOffset = Offset(-pageWidth, 0);
      _lyricsHorizontalDrag = 0;
    });
  }

  void _closeQueue() {
    _cancelFoldedQueueAutoClose();
    _foldedQueueInteractionActive = false;
    setState(() {
      _queueOpen = false;
      _queueRevealProgress = 0;
      _recordVisualOffset = Offset.zero;
    });
  }

  void _showPlayQueue(BuildContext context, PlayerPalette palette) {
    _flushTrackIntent();
    _dismissFoldedQueueForExternalInteraction();
    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      showDragHandle: false,
      backgroundColor: Colors.transparent,
      builder: (_) => PlayQueueSheet(palette: palette),
    );
  }

  void _handleRecordVisualOffset(
    Offset offset, {
    required double pageWidth,
    required double revealDistance,
  }) {
    if (_visualMode == _PlayerVisualMode.lyrics) return;
    setState(() {
      if (offset.dy != 0) {
        _recordVisualOffset = Offset(_queueOpen ? revealDistance : 0, 0);
        _queueRevealProgress = _queueOpen ? 1 : 0;
        return;
      }

      if (_queueOpen || offset.dx >= 0) {
        final x = offset.dx.clamp(0.0, revealDistance);
        _recordVisualOffset = Offset(x, 0);
        _queueRevealProgress = revealDistance == 0
            ? 0
            : (x / revealDistance).clamp(0.0, 1.0);
        return;
      }

      _recordVisualOffset = Offset(offset.dx.clamp(-pageWidth, 0.0), 0);
      _queueRevealProgress = 0;
    });
  }

  int? _resolveTrackQueueIndex(List<Track> queue, String trackId, {int? hint}) {
    if (hint != null &&
        hint >= 0 &&
        hint < queue.length &&
        queue[hint].id == trackId) {
      return hint;
    }

    int? uniqueMatch;
    for (var index = 0; index < queue.length; index++) {
      if (queue[index].id != trackId) continue;
      if (uniqueMatch != null) return null;
      uniqueMatch = index;
    }
    return uniqueMatch;
  }

  PlayerTrackIntent _initialTrackIntent(
    Track track,
    List<Track> queue, {
    int? currentIndex,
  }) {
    return PlayerTrackIntent.initial(
      track.id,
      queueIndex: _resolveTrackQueueIndex(queue, track.id, hint: currentIndex),
    );
  }

  _QueueOccurrence? _currentQueueOccurrence() {
    final track = ref.read(currentTrackProvider);
    final queue = ref.read(playQueueProvider);
    final index = ref.read(currentIndexProvider);
    if (track == null ||
        index < 0 ||
        index >= queue.length ||
        queue[index].id != track.id) {
      return null;
    }
    return (trackId: track.id, queueIndex: index);
  }

  void _cancelTrackCommitTimer() {
    _trackCommitTimer?.cancel();
    _trackCommitTimer = null;
    _trackCommitGeneration++;
  }

  void _restoreTrackIntentToCurrent({bool clearSubmissions = true}) {
    _cancelTrackCommitTimer();
    if (clearSubmissions) _submittedOccurrences.clear();
    final currentTrack = ref.read(currentTrackProvider);
    final queue = ref.read(playQueueProvider);
    final currentIndex = ref.read(currentIndexProvider);
    if (!mounted) return;
    setState(() {
      _trackIntent = currentTrack == null
          ? null
          : _initialTrackIntent(
              currentTrack,
              queue,
              currentIndex: currentIndex,
            );
      _trackVisualSettling = false;
    });
  }

  void _scheduleTrackCommit() {
    _trackCommitTimer?.cancel();
    _trackCommitTimer = null;
    final intent = _trackIntent;
    final desiredQueueIndex = intent?.desiredQueueIndex;
    if (!mounted ||
        _trackVisualSettling ||
        intent == null ||
        !intent.needsCommit ||
        desiredQueueIndex == null) {
      return;
    }
    final target = (
      trackId: intent.desiredTrackId,
      queueIndex: desiredQueueIndex,
    );
    if (_submittedOccurrences[intent.generation] == target) return;

    final token = ++_trackCommitGeneration;
    final expectedGeneration = intent.generation;
    final expectedTrackId = intent.desiredTrackId;
    final expectedQueueIndex = desiredQueueIndex;
    _trackCommitTimer = Timer(_trackCommitIdleDuration, () {
      _trackCommitTimer = null;
      if (!mounted || token != _trackCommitGeneration) return;
      _commitTrackIntent(
        expectedGeneration: expectedGeneration,
        expectedTrackId: expectedTrackId,
        expectedQueueIndex: expectedQueueIndex,
      );
    });
  }

  void _commitTrackIntent({
    required int expectedGeneration,
    required String expectedTrackId,
    required int expectedQueueIndex,
  }) {
    final intent = _trackIntent;
    if (intent == null ||
        intent.generation != expectedGeneration ||
        intent.desiredTrackId != expectedTrackId ||
        intent.desiredQueueIndex != expectedQueueIndex) {
      return;
    }
    _cancelTrackCommitTimer();
    if (!intent.needsCommit) return;

    final queue = ref.read(playQueueProvider);
    final desiredIndex = intent.resolveDesiredQueueIndex(queue);
    if (desiredIndex == null) {
      _restoreTrackIntentToCurrent();
      return;
    }
    if (desiredIndex != expectedQueueIndex) {
      _handleQueueChanged(null, queue);
      return;
    }

    final target = (trackId: expectedTrackId, queueIndex: desiredIndex);
    if (_currentQueueOccurrence() == target) {
      final committed = intent.commit(
        expectedGeneration: expectedGeneration,
        expectedTrackId: expectedTrackId,
        expectedQueueIndex: expectedQueueIndex,
        queue: queue,
      );
      _submittedOccurrences.remove(expectedGeneration);
      if (mounted && !identical(committed, intent)) {
        setState(() => _trackIntent = committed);
      }
      return;
    }

    if (_submittedOccurrences[expectedGeneration] == target) return;
    _submittedOccurrences[expectedGeneration] = target;
    final selection = ref
        .read(audioPlayerServiceProvider)
        .playQueueItemAt(desiredIndex);
    unawaited(
      selection.then<void>(
        (_) {},
        onError: (Object _, StackTrace __) {
          if (_submittedOccurrences[expectedGeneration] == target) {
            _submittedOccurrences.remove(expectedGeneration);
          }
        },
      ),
    );
  }

  void _flushTrackIntent() {
    _cancelTrackCommitTimer();
    final intent = _trackIntent;
    if (intent == null) return;
    _trackVisualSettling = false;
    final expectedQueueIndex = intent.desiredQueueIndex;
    if (expectedQueueIndex == null) {
      _restoreTrackIntentToCurrent();
      return;
    }
    _commitTrackIntent(
      expectedGeneration: intent.generation,
      expectedTrackId: intent.desiredTrackId,
      expectedQueueIndex: expectedQueueIndex,
    );
  }

  void _handleTrackInteractionStart() {
    _cancelTrackCommitTimer();
  }

  void _handleTrackInteractionEnd() {
    if (!mounted || _trackVisualSettling) return;
    _scheduleTrackCommit();
  }

  void _handleVerticalTrackIntent(int direction) {
    _cancelTrackCommitTimer();
    _dismissFoldedQueueForExternalInteraction();
    final currentTrack = ref.read(currentTrackProvider);
    if (currentTrack == null) return;
    final queue = ref.read(playQueueProvider);
    final baseIntent =
        _trackIntent ??
        _initialTrackIntent(
          currentTrack,
          queue,
          currentIndex: ref.read(currentIndexProvider),
        );
    final nextIntent = baseIntent.advance(
      queue: queue,
      mode: ref.read(playerModeProvider),
      shuffledIndices: ref.read(shuffledIndicesProvider),
      delta: direction < 0 ? 1 : -1,
    );
    final targetChanged =
        nextIntent.desiredTrackId != baseIntent.desiredTrackId ||
        nextIntent.desiredQueueIndex != baseIntent.desiredQueueIndex;
    if (!targetChanged) return;

    final reduceMotion = MediaQuery.disableAnimationsOf(context);
    final waitsForVisualSettle =
        !reduceMotion && nextIntent.desiredTrackId != baseIntent.desiredTrackId;
    setState(() {
      _trackIntent = waitsForVisualSettle ? nextIntent : nextIntent.display();
      _trackVisualSettling = waitsForVisualSettle;
    });
    if (!waitsForVisualSettle) _scheduleTrackCommit();
  }

  void _handleVerticalSettleChanged(bool settling) {
    if (settling) {
      _cancelTrackCommitTimer();
      _trackVisualSettling = true;
      return;
    }

    if (!_trackVisualSettling) return;
    final intent = _trackIntent;
    if (!mounted) return;
    setState(() {
      _trackVisualSettling = false;
      if (intent != null) _trackIntent = intent.display();
    });
    _scheduleTrackCommit();
  }

  void _handleCurrentTrackChanged(Track? previous, Track? next) {
    if (!mounted) return;
    if (next == null) {
      _cancelTrackCommitTimer();
      _submittedOccurrences.clear();
      setState(() {
        _trackIntent = null;
        _trackVisualSettling = false;
      });
      return;
    }
    _reconcileCommittedOccurrence();
  }

  void _handleCurrentIndexChanged(int? previous, int next) {
    if (!mounted || previous == next) return;
    _reconcileCommittedOccurrence();
  }

  void _reconcileCommittedOccurrence() {
    final occurrence = _currentQueueOccurrence();
    if (!mounted || occurrence == null) return;
    _cancelTrackCommitTimer();
    final queue = ref.read(playQueueProvider);
    int? submittedGeneration;
    for (final entry in _submittedOccurrences.entries) {
      if (entry.value == occurrence &&
          (submittedGeneration == null || entry.key > submittedGeneration)) {
        submittedGeneration = entry.key;
      }
    }

    final intent = _trackIntent;
    if (intent != null &&
        submittedGeneration == intent.generation &&
        occurrence.trackId == intent.desiredTrackId &&
        occurrence.queueIndex == intent.desiredQueueIndex) {
      final committed = intent.commit(
        expectedGeneration: intent.generation,
        expectedTrackId: intent.desiredTrackId,
        expectedQueueIndex: occurrence.queueIndex,
        queue: queue,
      );
      _submittedOccurrences.removeWhere(
        (generation, _) => generation <= submittedGeneration!,
      );
      setState(() {
        _trackIntent =
            committed.committedTrackId == occurrence.trackId &&
                committed.committedQueueIndex == occurrence.queueIndex
            ? committed
            : PlayerTrackIntent.initial(
                occurrence.trackId,
                queueIndex: occurrence.queueIndex,
              );
        _trackVisualSettling = false;
      });
      return;
    }

    if (intent != null &&
        submittedGeneration != null &&
        submittedGeneration < intent.generation) {
      _submittedOccurrences.removeWhere(
        (generation, _) => generation <= submittedGeneration!,
      );
      setState(() {
        _trackIntent = intent.copyWith(
          committedTrackId: occurrence.trackId,
          committedQueueIndex: occurrence.queueIndex,
        );
      });
      if (!_trackVisualSettling) _scheduleTrackCommit();
      return;
    }

    _submittedOccurrences.clear();
    setState(() {
      _trackIntent = PlayerTrackIntent.initial(
        occurrence.trackId,
        queueIndex: occurrence.queueIndex,
      );
      _trackVisualSettling = false;
    });
  }

  void _handleQueueChanged(List<Track>? previous, List<Track> next) {
    final intent = _trackIntent;
    if (intent == null || !mounted) return;
    _cancelTrackCommitTimer();
    final desiredIndex = intent.resolveDesiredQueueIndex(next);
    if (desiredIndex == null) {
      _restoreTrackIntentToCurrent();
      return;
    }

    final committedIndex = _resolveTrackQueueIndex(
      next,
      intent.committedTrackId,
      hint: intent.committedQueueIndex,
    );
    final displayedIndex = _resolveTrackQueueIndex(
      next,
      intent.displayedTrackId,
      hint: intent.displayedQueueIndex,
    );
    final desiredOccurrenceRebased = desiredIndex != intent.desiredQueueIndex;
    final rebased = intent.copyWith(
      generation: desiredOccurrenceRebased
          ? intent.generation + 1
          : intent.generation,
      committedQueueIndex: committedIndex,
      displayedQueueIndex: displayedIndex,
      desiredQueueIndex: desiredIndex,
      clearCommittedQueueIndex: committedIndex == null,
      clearDisplayedQueueIndex: displayedIndex == null,
    );
    setState(() => _trackIntent = rebased);
    if (!_trackVisualSettling) _scheduleTrackCommit();
  }

  void _runCommittedAudioAction(Future<void> Function() action) {
    _restoreTrackIntentToCurrent();
    unawaited(action());
  }

  void _selectCommittedQueueItem(int index) {
    _restoreTrackIntentToCurrent();
    unawaited(ref.read(audioPlayerServiceProvider).playQueueItemAt(index));
  }

  void _handlePlaylistPullStart() {
    _restoreTrackIntentToCurrent();
    _dismissFoldedQueueForExternalInteraction();
    setState(() {
      _playlistDragActive = true;
      _playlistDragOrigin = _playlistPullDistance;
    });
  }

  void _handlePlaylistPullUpdate(
    DragUpdateDetails details,
    double galleryHeight,
  ) {
    setState(() {
      _playlistPullDistance = (_playlistPullDistance + details.delta.dy).clamp(
        0.0,
        galleryHeight,
      );
    });
  }

  void _handlePlaylistPullEnd(DragEndDetails details, double galleryHeight) {
    // Judge the drag from where it started, so closing an open gallery takes
    // the same small push as opening it.
    final wasOpen = _playlistGalleryOpen;
    final distance = _playlistPullDistance - _playlistDragOrigin;
    final committed =
        (wasOpen ? distance < 0 : distance > 0) &&
        shouldCommitDrag(
          distance: distance,
          velocity: details.velocity.pixelsPerSecond.dy,
          threshold: wasOpen ? _playlistCloseThreshold : _playlistOpenThreshold,
          minimumDistance: 24,
        );
    final shouldOpen = wasOpen != committed;
    setState(() {
      _playlistGalleryOpen = shouldOpen;
      _playlistDragActive = false;
      _playlistPullDistance = shouldOpen ? galleryHeight : 0;
      if (shouldOpen) {
        _visualMode = _PlayerVisualMode.record;
        _queueOpen = false;
        _queueRevealProgress = 0;
        _recordVisualOffset = Offset.zero;
        _lyricsHorizontalDrag = 0;
      }
    });
    if (committed) HapticFeedback.selectionClick();
  }

  void _cancelPlaylistPull(double galleryHeight) {
    setState(() {
      _playlistDragActive = false;
      _playlistPullDistance = _playlistGalleryOpen ? galleryHeight : 0;
    });
  }

  bool _containsGlobalPoint(GlobalKey key, Offset point) {
    final renderObject = key.currentContext?.findRenderObject();
    if (renderObject is! RenderBox || !renderObject.hasSize) return false;
    final localPoint = renderObject.globalToLocal(point);
    return (Offset.zero & renderObject.size).contains(localPoint);
  }

  bool _isPageDismissExcluded(Offset point) {
    return _containsGlobalPoint(_topChromeDismissExclusionKey, point) ||
        _containsGlobalPoint(_pullStripDismissExclusionKey, point) ||
        _containsGlobalPoint(_recordDismissExclusionKey, point) ||
        _containsGlobalPoint(_controlDeckDismissExclusionKey, point);
  }

  void _handlePagePointerDown(PointerDownEvent event) {
    if (_hasTransientLayer ||
        _pageDismissInProgress ||
        _pageDismissPointer != null ||
        _isPageDismissExcluded(event.position)) {
      return;
    }
    _pageDismissPointer = event.pointer;
    _pageDismissDragOrigin = event.position;
    _pageDismissVelocityTracker = VelocityTracker.withKind(event.kind)
      ..addPosition(event.timeStamp, event.position);
  }

  void _handlePagePointerMove(PointerMoveEvent event) {
    if (event.pointer != _pageDismissPointer) return;
    final origin = _pageDismissDragOrigin;
    if (origin == null) return;
    _pageDismissVelocityTracker?.addPosition(event.timeStamp, event.position);
    final delta = event.position - origin;
    if (!_pageDismissDragActive) {
      if (delta.distance < kTouchSlop) return;
      if (delta.dy <= 0 || delta.dy.abs() <= delta.dx.abs()) {
        _clearPageDismissTracking();
        return;
      }
    }
    setState(() {
      _pageDismissDragActive = true;
      _pageDismissOffset = math.max(0, delta.dy);
    });
  }

  void _handlePagePointerUp(PointerUpEvent event) {
    if (event.pointer != _pageDismissPointer) return;
    _pageDismissVelocityTracker?.addPosition(event.timeStamp, event.position);
    if (!_pageDismissDragActive) {
      _clearPageDismissTracking();
      return;
    }
    final velocity = _pageDismissVelocityTracker
        ?.getVelocity()
        .pixelsPerSecond
        .dy;
    final shouldDismiss = shouldCommitDrag(
      distance: _pageDismissOffset,
      velocity: velocity ?? 0,
      threshold: MediaQuery.sizeOf(context).height * _pageDismissFraction,
      minimumDistance: 48,
    );
    _clearPageDismissTracking();
    if (shouldDismiss) {
      setState(() {
        _pageDismissDragActive = false;
        _pageDismissInProgress = true;
      });
      unawaited(_dismissPlayerPage());
      return;
    }
    _cancelPageDismiss();
  }

  void _handlePagePointerCancel(PointerCancelEvent event) {
    if (event.pointer != _pageDismissPointer) return;
    if (_pageDismissDragActive) {
      _cancelPageDismiss();
    } else {
      _clearPageDismissTracking();
    }
  }

  void _clearPageDismissTracking() {
    _pageDismissPointer = null;
    _pageDismissDragOrigin = null;
    _pageDismissVelocityTracker = null;
  }

  void _cancelPageDismiss() {
    _clearPageDismissTracking();
    setState(() {
      _pageDismissDragActive = false;
      _pageDismissOffset = 0;
    });
  }

  Future<void> _dismissPlayerPage() async {
    _cancelTrackCommitTimer();
    _submittedOccurrences.clear();
    final didPop = await Navigator.of(context).maybePop();
    if (!didPop && mounted) {
      setState(() {
        _pageDismissInProgress = false;
        _pageDismissOffset = 0;
      });
    }
  }

  /// Leaves the player from any layer. System back steps through the layers
  /// instead, so this deliberately bypasses the [PopScope].
  void _closePlayer() {
    _cancelTrackCommitTimer();
    _submittedOccurrences.clear();
    final navigator = Navigator.of(context);
    if (navigator.canPop()) {
      navigator.pop();
    } else {
      context.router.maybePop();
    }
  }

  void _closeTopLayer() {
    if (_playlistGalleryOpen) {
      setState(() {
        _playlistGalleryOpen = false;
        _playlistPullDistance = 0;
      });
      return;
    }
    if (_queueOpen) {
      _closeQueue();
      return;
    }
    if (_visualMode != _PlayerVisualMode.record) _showRecord();
  }

  Future<void> _selectPlaylist(
    String playlistId,
    AudioPlayerService audioService,
  ) async {
    _restoreTrackIntentToCurrent();
    try {
      final playlist = await ref.read(
        playlistDetailProvider(playlistId).future,
      );
      if (playlist.tracks.isEmpty) {
        if (mounted) {
          final l10n = AppLocalizations.of(context);
          ScaffoldMessenger.of(
            context,
          ).showSnackBar(SnackBar(content: Text(l10n.get('playlistNoTracks'))));
        }
        return;
      }
      await audioService.playPlaylist(playlistId, playlist.tracks);
      if (mounted) {
        setState(() {
          _playlistGalleryOpen = false;
          _playlistPullDistance = 0;
          _visualMode = _PlayerVisualMode.record;
          _queueOpen = false;
          _queueRevealProgress = 0;
          _recordVisualOffset = Offset.zero;
        });
      }
    } catch (_) {
      if (mounted) {
        final l10n = AppLocalizations.of(context);
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(l10n.get('playlistLoadFailedRetry'))),
        );
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final theme = Theme.of(context);
    final isDark = theme.brightness == Brightness.dark;
    final compactHeight = MediaQuery.sizeOf(context).height < 600;
    final currentTrack = ref.watch(currentTrackProvider);
    final isPlayingAsync = ref.watch(isPlayingProvider);
    final audioService = ref.watch(audioPlayerServiceProvider);

    // Lyrics providers
    final lyricsAsync = ref.watch(currentTrackLyricsProvider);
    final queue = ref.watch(playQueueProvider);
    final currentIndex = ref.watch(currentIndexProvider);
    final playerMode = ref.watch(playerModeProvider);
    final shuffledIndices = ref.watch(shuffledIndicesProvider);
    final playlists = ref.watch(playlistsProvider);
    final currentPlaylistId = ref.watch(currentPlaylistIdProvider);
    ref.listen<Track?>(currentTrackProvider, _handleCurrentTrackChanged);
    ref.listen<int>(currentIndexProvider, _handleCurrentIndexChanged);
    ref.listen<List<Track>>(playQueueProvider, _handleQueueChanged);

    if (currentTrack == null) {
      return Scaffold(
        extendBodyBehindAppBar: true,
        appBar: AppBar(
          backgroundColor: Colors.transparent,
          leading: IconButton(
            tooltip: l10n.get('close'),
            icon: const Icon(Icons.keyboard_arrow_down),
            onPressed: () => context.router.maybePop(),
          ),
        ),
        body: AuroraBackground(
          child: AppStateView(
            kind: AppStateKind.nothingPlaying,
            title: l10n.get('nothingPlaying'),
            description: l10n.get('nothingPlayingDesc'),
            actionLabel: l10n.get('openLibrary'),
            onAction: () => context.router.root.navigate(
              const MainShellRoute(children: [LibraryRoute()]),
            ),
          ),
        ),
      );
    }

    final intent = _trackIntent;
    final visualQueueIndex = intent == null
        ? _resolveTrackQueueIndex(queue, currentTrack.id, hint: currentIndex)
        : intent.resolveDesiredQueueIndex(queue);
    final visualTrack = visualQueueIndex == null
        ? currentTrack
        : queue[visualQueueIndex];
    final tokens = context.followTokens;
    final paletteRequest = PlayerPaletteRequest.fromTrack(
      visualTrack,
      theme.brightness,
    );
    final paletteAsync = ref.watch(playerPaletteProvider(paletteRequest));
    final palette =
        paletteAsync.value ??
        PlayerPalette.fallback(brightness: theme.brightness, tokens: tokens);

    final isPlaying = isPlayingAsync.when(
      data: (v) => v,
      loading: () => false,
      error: (_, __) => false,
    );
    final isBuffering = ref.watch(isBufferingProvider).value ?? false;
    final playbackFailure = ref.watch(playbackFailureProvider);
    final isFavorite =
        ref.watch(isFavoriteProvider(currentTrack.id)).value ?? false;
    final previousIndex = visualQueueIndex == null
        ? null
        : resolveAdjacentQueueIndex(
            queueLength: queue.length,
            currentIndex: visualQueueIndex,
            mode: playerMode,
            shuffledIndices: shuffledIndices,
            delta: -1,
          );
    final nextIndex = visualQueueIndex == null
        ? null
        : resolveAdjacentQueueIndex(
            queueLength: queue.length,
            currentIndex: visualQueueIndex,
            mode: playerMode,
            shuffledIndices: shuffledIndices,
            delta: 1,
          );
    Track? queueTrackAt(int? index) {
      if (index == null || index < 0 || index >= queue.length) return null;
      return queue[index];
    }

    final previousTrack = queueTrackAt(previousIndex);
    final nextTrack = queueTrackAt(nextIndex);

    final galleryHeight =
        MediaQuery.sizeOf(context).height * (compactHeight ? 0.9 : 0.42);
    final playlistRevealProgress = (_playlistPullDistance / galleryHeight)
        .clamp(0.0, 1.0);
    final topChromeAlpha = 0.22 * (1 - playlistRevealProgress);
    final topChromeBlur = 18.0 * (1 - playlistRevealProgress);
    final reduceMotion = MediaQuery.disableAnimationsOf(context);
    final showingLyrics = _visualMode == _PlayerVisualMode.lyrics;
    final trackInfoHeight = compactHeight ? 64.0 : 104.0;
    final playerScaffold = Scaffold(
      backgroundColor: Colors.transparent,
      extendBodyBehindAppBar: true,
      // The whole top chrome pulls the gallery, not just the visible handle.
      appBar: PreferredSize(
        preferredSize: const Size.fromHeight(kToolbarHeight + 48),
        child: _buildPlaylistPullDetector(
          galleryHeight: galleryHeight,
          child: AppBar(
            key: _topChromeDismissExclusionKey,
            backgroundColor: Colors.transparent,
            elevation: 0,
            flexibleSpace: ClipRect(
              child: BackdropFilter.grouped(
                key: ValueKey('player-top-chrome'),
                filter: ImageFilter.blur(
                  sigmaX: topChromeBlur,
                  sigmaY: topChromeBlur,
                ),
                child: ColoredBox(
                  key: playerTopChromeSurfaceKey,
                  color: palette.scrim.withValues(alpha: topChromeAlpha),
                ),
              ),
            ),
            leading: IconButton(
              tooltip: l10n.get('close'),
              icon: Icon(
                Icons.keyboard_arrow_down,
                color: _foregroundColor(context),
              ),
              onPressed: _closePlayer,
            ),
            title: MarqueeText(
              showingLyrics ? currentTrack.title : '',
              style: TextStyle(color: _foregroundColor(context), fontSize: 16),
            ),
            centerTitle: true,
            actions: [
              IconButton(
                key: const ValueKey('player-visual-mode-toggle'),
                tooltip: _visualMode == _PlayerVisualMode.lyrics
                    ? l10n.get('recordView')
                    : l10n.get('lyricsView'),
                icon: Icon(
                  _visualMode == _PlayerVisualMode.lyrics
                      ? Icons.album_rounded
                      : Icons.lyrics_outlined,
                  color: _visualMode == _PlayerVisualMode.lyrics
                      ? palette.primaryControl
                      : _foregroundColor(context),
                ),
                onPressed: () {
                  if (_visualMode == _PlayerVisualMode.lyrics) {
                    _showRecord();
                  } else {
                    _showLyrics(MediaQuery.sizeOf(context).width);
                  }
                },
              ),
              IconButton(
                key: const ValueKey('player-favorite-button'),
                tooltip: isFavorite
                    ? l10n.get('unfavorite')
                    : l10n.get('favorite'),
                icon: Icon(
                  isFavorite
                      ? Icons.favorite_rounded
                      : Icons.favorite_border_rounded,
                  color: isFavorite ? tokens.error : _foregroundColor(context),
                ),
                onPressed: () async {
                  try {
                    await ref
                        .read(isFavoriteProvider(currentTrack.id).notifier)
                        .toggle();
                  } catch (_) {
                    if (context.mounted) {
                      SnackBarHelper.showError(
                        context,
                        l10n.get('operationFailed'),
                      );
                    }
                  }
                },
              ),
              IconButton(
                icon: Icon(Icons.more_horiz, color: _foregroundColor(context)),
                onPressed: () => _showMoreMenu(context, currentTrack),
              ),
              const SizedBox(width: 4),
            ],
            bottom: PreferredSize(
              preferredSize: const Size.fromHeight(48),
              child: _buildPlaylistPullHandle(galleryHeight: galleryHeight),
            ),
          ),
        ),
      ),
      body: PlayerAuroraBackground(
        track: visualTrack,
        palette: palette,
        paletteReady: paletteAsync.hasValue,
        child: SafeArea(
          child: Column(
            children: [
              const SizedBox(height: 8),

              // Stable visual region shared by record, lyrics and folded queue.
              Expanded(
                child: Column(
                  children: [
                    Expanded(
                      child: _buildVisualSurface(
                        currentTrack: currentTrack,
                        currentIndex: currentIndex,
                        visualTrack: visualTrack,
                        previousTrack: previousTrack,
                        nextTrack: nextTrack,
                        queue: queue,
                        lyricsAsync: lyricsAsync,
                        audioService: audioService,
                        recordSize: compactHeight ? 150 : 280,
                        galleryHeight: galleryHeight,
                        isPlaying: isPlaying,
                        palette: palette,
                      ),
                    ),
                    _LyricsLayoutTransition(
                      collapsed: showingLyrics,
                      builder: (context, progress) => SizedBox(
                        key: const ValueKey('player-track-info-slot'),
                        height: trackInfoHeight * (1 - progress),
                        child: showingLyrics
                            ? null
                            : ClipRect(
                                child: OverflowBox(
                                  minHeight: trackInfoHeight,
                                  maxHeight: trackInfoHeight,
                                  child: _buildTrackInfo(
                                    visualTrack,
                                    isDark,
                                    compact: compactHeight,
                                  ),
                                ),
                              ),
                      ),
                    ),
                  ],
                ),
              ),
              if (playbackFailure != null)
                Padding(
                  padding: EdgeInsets.fromLTRB(
                    compactHeight ? 12 : 20,
                    0,
                    compactHeight ? 12 : 20,
                    compactHeight ? 4 : 8,
                  ),
                  child: GlassPanel(
                    key: const ValueKey('player-failure-banner'),
                    tier: GlassTier.light,
                    padding: const EdgeInsets.symmetric(
                      horizontal: 12,
                      vertical: 8,
                    ),
                    child: Row(
                      children: [
                        Icon(
                          Icons.wifi_off_rounded,
                          size: 18,
                          color: tokens.error,
                        ),
                        const SizedBox(width: 8),
                        Expanded(
                          child: Text(
                            playbackFailure,
                            style: theme.textTheme.bodySmall?.copyWith(
                              color: _foregroundColor(context),
                            ),
                            maxLines: 2,
                            overflow: TextOverflow.ellipsis,
                          ),
                        ),
                        TextButton(
                          onPressed: () => _runCommittedAudioAction(
                            () => audioService.playTrack(currentTrack),
                          ),
                          child: Text(l10n.get('retry')),
                        ),
                      ],
                    ),
                  ),
                ),
              Padding(
                padding: EdgeInsets.fromLTRB(
                  compactHeight ? 12 : 16,
                  compactHeight ? 4 : 8,
                  compactHeight ? 12 : 16,
                  compactHeight ? 8 : 16,
                ),
                child: KeyedSubtree(
                  key: _controlDeckDismissExclusionKey,
                  child: GlassPanel(
                    key: const ValueKey('player-control-deck'),
                    tier: GlassTier.standard,
                    // Lyrics keep only the mini bar; the full deck folds down
                    // into it and the lyrics take over the freed space.
                    child: _CollapsingDeck(
                      collapsed: showingLyrics,
                      mini: MiniPlayer(embedded: true, onTap: _showRecord),
                      full: Padding(
                        padding: EdgeInsets.symmetric(
                          horizontal: compactHeight ? 8 : 12,
                          vertical: compactHeight ? 4 : 12,
                        ),
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            _PlayerTimeline(
                              trackDurationSeconds:
                                  currentTrack.durationSeconds,
                              palette: palette,
                              foregroundColor: _foregroundColor(context),
                              audioService: audioService,
                            ),
                            SizedBox(height: compactHeight ? 0 : 4),
                            Listener(
                              onPointerDown: (_) {
                                _cancelTrackCommitTimer();
                                _dismissFoldedQueueForExternalInteraction();
                              },
                              child: PlayerMainControls(
                                palette: palette,
                                compact: compactHeight,
                                isPlaying: isPlaying,
                                isBuffering: isBuffering,
                                onPlayPause: () {
                                  if (isPlaying || isBuffering) {
                                    _runCommittedAudioAction(
                                      audioService.pause,
                                    );
                                  } else {
                                    _runCommittedAudioAction(audioService.play);
                                  }
                                },
                                onPrevious: () => _runCommittedAudioAction(
                                  audioService.playPrevious,
                                ),
                                onNext: () => _runCommittedAudioAction(
                                  audioService.playNext,
                                ),
                              ),
                            ),
                            if (!compactHeight) ...[
                              const SizedBox(height: 4),
                              PlayerVolumeControl(
                                palette: palette,
                                onInteractionStart:
                                    _dismissFoldedQueueForExternalInteraction,
                              ),
                            ],
                            Listener(
                              onPointerDown: (_) {
                                _cancelTrackCommitTimer();
                                _dismissFoldedQueueForExternalInteraction();
                              },
                              child: PlayerSecondaryControls(
                                onShowQueue: () =>
                                    _showPlayQueue(context, palette),
                                child: AudioQualityMenu(
                                  track: currentTrack,
                                  showLabel: true,
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );

    return PopScope(
      canPop: !_hasTransientLayer,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop && _hasTransientLayer) _closeTopLayer();
      },
      child: Stack(
        fit: StackFit.expand,
        children: [
          ColoredBox(
            key: playerPageOpaqueUnderlayKey,
            color: palette.scrim.withValues(alpha: 1),
          ),
          Listener(
            key: playerPageDismissGestureKey,
            behavior: HitTestBehavior.translucent,
            onPointerDown: _handlePagePointerDown,
            onPointerMove: _handlePagePointerMove,
            onPointerUp: _handlePagePointerUp,
            onPointerCancel: _handlePagePointerCancel,
            child: AnimatedContainer(
              key: playerPageTransformKey,
              duration: reduceMotion || _pageDismissDragActive
                  ? Duration.zero
                  : const Duration(milliseconds: 240),
              curve: Curves.easeOutCubic,
              transform: Matrix4.translationValues(0, _pageDismissOffset, 0),
              child: BackdropGroup(
                key: const ValueKey('player-backdrop-group'),
                child: Stack(
                  fit: StackFit.expand,
                  children: [
                    Positioned(
                      key: playerPlaylistGalleryKey,
                      top: 0,
                      left: 0,
                      right: 0,
                      height: galleryHeight,
                      child: Opacity(
                        key: playerPlaylistGalleryOpacityKey,
                        opacity: playlistRevealProgress,
                        child: IgnorePointer(
                          key: playerPlaylistGalleryPointerKey,
                          ignoring: !_playlistGalleryOpen,
                          child: ExcludeSemantics(
                            key: playerPlaylistGallerySemanticsKey,
                            excluding: !_playlistGalleryOpen,
                            child: PlaylistGalleryDrawer(
                              palette: palette,
                              playlists: playlists,
                              currentPlaylistId: currentPlaylistId,
                              onSelect: (playlist) =>
                                  _selectPlaylist(playlist.id, audioService),
                              onClose: () {
                                setState(() {
                                  _playlistGalleryOpen = false;
                                  _playlistPullDistance = 0;
                                });
                              },
                              onRetry: () => ref.invalidate(playlistsProvider),
                            ),
                          ),
                        ),
                      ),
                    ),
                    AnimatedContainer(
                      duration: reduceMotion || _playlistDragActive
                          ? Duration.zero
                          : const Duration(milliseconds: 280),
                      curve: Curves.easeOutCubic,
                      transform: Matrix4.translationValues(
                        0,
                        _playlistPullDistance,
                        0,
                      ),
                      child: Stack(
                        fit: StackFit.expand,
                        children: [
                          Listener(
                            onPointerDown: (_) {
                              if (!_foldedQueueInteractionActive) {
                                _dismissFoldedQueueForExternalInteraction();
                              }
                            },
                            child: playerScaffold,
                          ),
                          // While the gallery is open the displaced player is
                          // one large target: tap or push it up to close.
                          if (_playlistGalleryOpen)
                            Semantics(
                              button: true,
                              label: l10n.get('pushUpClosePlaylists'),
                              child: _buildPlaylistPullDetector(
                                key: playerPlaylistCloseSurfaceKey,
                                galleryHeight: galleryHeight,
                                onTap: _closeTopLayer,
                                child: const SizedBox.expand(),
                              ),
                            ),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildPlaylistPullDetector({
    Key? key,
    required double galleryHeight,
    VoidCallback? onTap,
    required Widget child,
  }) {
    return GestureDetector(
      key: key,
      behavior: HitTestBehavior.opaque,
      onTap: onTap,
      onVerticalDragStart: (_) => _handlePlaylistPullStart(),
      onVerticalDragUpdate: (details) =>
          _handlePlaylistPullUpdate(details, galleryHeight),
      onVerticalDragEnd: (details) =>
          _handlePlaylistPullEnd(details, galleryHeight),
      onVerticalDragCancel: () => _cancelPlaylistPull(galleryHeight),
      child: child,
    );
  }

  Widget _buildPlaylistPullHandle({required double galleryHeight}) {
    final reduceMotion = MediaQuery.disableAnimationsOf(context);
    final progress = (_playlistPullDistance / galleryHeight).clamp(0.0, 1.0);
    final guidanceProgress = (_playlistPullDistance / _playlistOpenThreshold)
        .clamp(0.0, 1.0);
    final l10n = AppLocalizations.of(context);
    final hint = _playlistGalleryOpen
        ? l10n.get('pushUpClosePlaylists')
        : _playlistPullDistance >= _playlistOpenThreshold
        ? l10n.get('releaseOpenPlaylists')
        : null;
    return SizedBox(
      key: playerPlaylistPullHandleKey,
      height: 48,
      child: Opacity(
        key: playerPlaylistGuidanceOpacityKey,
        opacity: math.max(0.7, guidanceProgress),
        // Left of center: the tonearm base sits on the center line.
        child: Align(
          alignment: const Alignment(-0.72, 0),
          child: Semantics(
            label: hint ?? l10n.get('pullDownSwitchPlaylists'),
            excludeSemantics: true,
            // The hint hangs below the bar, so the bar never moves for it.
            child: Stack(
              clipBehavior: Clip.none,
              alignment: Alignment.center,
              children: [
                AnimatedContainer(
                  duration: reduceMotion
                      ? Duration.zero
                      : const Duration(milliseconds: 120),
                  width: 42 + progress * 14,
                  height: 4,
                  decoration: BoxDecoration(
                    color: _foregroundColor(
                      context,
                      alpha: 0.24 + progress * 0.3,
                    ),
                    borderRadius: BorderRadius.circular(2),
                  ),
                ),
                if (hint != null)
                  Positioned(
                    top: 8,
                    child: Text(
                      hint,
                      style: TextStyle(
                        fontSize: 11,
                        color: _foregroundColor(context, alpha: 0.5),
                      ),
                    ),
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildVisualSurface({
    required Track currentTrack,
    required int currentIndex,
    required Track visualTrack,
    required Track? previousTrack,
    required Track? nextTrack,
    required List<Track> queue,
    required AsyncValue<List<LyricLine>> lyricsAsync,
    required AudioPlayerService audioService,
    required double recordSize,
    required double galleryHeight,
    required bool isPlaying,
    required PlayerPalette palette,
  }) {
    return LayoutBuilder(
      builder: (context, constraints) {
        final pageWidth = constraints.maxWidth;
        final revealDistance = recordSize * 0.52;
        final maxVerticalVisualOffset = math.min(
          48.0,
          math.max(0.0, (constraints.maxHeight - recordSize) / 2 - 16),
        );
        final reduceMotion = MediaQuery.disableAnimationsOf(context);
        final transitionDuration =
            reduceMotion || _recordGestureActive || _lyricsGestureActive
            ? Duration.zero
            : const Duration(milliseconds: 260);
        final lyricsOffset = pageWidth + _recordVisualOffset.dx;

        return Stack(
          key: playerQueueSurfaceKey,
          clipBehavior: Clip.hardEdge,
          children: [
            // The gap between the handle and the record belongs to the pull
            // gesture too, otherwise a slightly low pull closes the player.
            Positioned(
              key: _pullStripDismissExclusionKey,
              left: 0,
              right: 0,
              top: 0,
              height: math.max(0, (constraints.maxHeight - recordSize) / 2),
              child: _buildPlaylistPullDetector(
                galleryHeight: galleryHeight,
                child: const SizedBox.expand(),
              ),
            ),
            Positioned(
              left: 18,
              top: math.max(0, (constraints.maxHeight - recordSize) / 2),
              width: math.min(196, pageWidth * 0.52),
              height: math.min(recordSize, constraints.maxHeight),
              child: Opacity(
                opacity: _queueRevealProgress.clamp(0.0, 1.0),
                child: FoldedTrackQueue(
                  palette: palette,
                  tracks: queue,
                  currentTrackId: currentTrack.id,
                  currentIndex: currentIndex,
                  revealProgress: _queueRevealProgress,
                  onSelect: _selectCommittedQueueItem,
                  onInteractionStart: _handleFoldedQueueInteractionStart,
                  onInteractionSettled: _handleFoldedQueueInteractionSettled,
                  onScrollSettled: _handleFoldedQueueScrollSettled,
                ),
              ),
            ),
            AnimatedContainer(
              duration: transitionDuration,
              curve: Curves.easeOutCubic,
              transform: Matrix4.translationValues(
                _recordVisualOffset.dx,
                _recordVisualOffset.dy,
                0,
              ),
              child: Center(
                child: IgnorePointer(
                  ignoring: _visualMode == _PlayerVisualMode.lyrics,
                  child: PlayerCoverArt(
                    key: _recordDismissExclusionKey,
                    palette: palette,
                    track: currentTrack,
                    visualTrack: visualTrack,
                    previousTrack: previousTrack,
                    nextTrack: nextTrack,
                    size: recordSize,
                    maxVerticalVisualOffset: maxVerticalVisualOffset,
                    isPlaying: isPlaying,
                    applyVisualOffset: false,
                    restingOffset: Offset(_queueOpen ? revealDistance : 0, 0),
                    onDragStateChanged: (active) {
                      if (mounted) {
                        setState(() => _recordGestureActive = active);
                      }
                    },
                    onInteractionAttempt: _consumeRecordInteractionIfQueueOpen,
                    onInteractionStart: _handleTrackInteractionStart,
                    onInteractionEnd: _handleTrackInteractionEnd,
                    onTap: () {
                      if (isPlaying) {
                        _runCommittedAudioAction(audioService.pause);
                      } else {
                        _runCommittedAudioAction(audioService.play);
                      }
                    },
                    onVisualOffsetChanged: (offset) =>
                        _handleRecordVisualOffset(
                          offset,
                          pageWidth: pageWidth,
                          revealDistance: revealDistance,
                        ),
                    onVerticalSwipeIntent: _handleVerticalTrackIntent,
                    onVerticalSettleChanged: _handleVerticalSettleChanged,
                    onSwipeLeft: () {
                      if (_queueOpen) {
                        _closeQueue();
                      } else {
                        _showLyrics(pageWidth);
                      }
                    },
                    onSwipeRight: () => _showQueue(revealDistance),
                  ),
                ),
              ),
            ),
            AnimatedContainer(
              duration: transitionDuration,
              curve: Curves.easeOutCubic,
              transform: Matrix4.translationValues(lyricsOffset, 0, 0),
              child: IgnorePointer(
                ignoring: _visualMode != _PlayerVisualMode.lyrics,
                child: ExcludeSemantics(
                  excluding: _visualMode != _PlayerVisualMode.lyrics,
                  child: _buildLyricsSurface(
                    palette: palette,
                    pageWidth: pageWidth,
                    trackId: currentTrack.id,
                    lyricsAsync: lyricsAsync,
                    audioService: audioService,
                  ),
                ),
              ),
            ),
          ],
        );
      },
    );
  }

  Widget _buildLyricsSurface({
    required PlayerPalette palette,
    required double pageWidth,
    required String trackId,
    required AsyncValue<List<LyricLine>> lyricsAsync,
    required AudioPlayerService audioService,
  }) {
    return GestureDetector(
      key: playerLyricsSurfaceKey,
      behavior: HitTestBehavior.opaque,
      onHorizontalDragStart: (_) {
        setState(() {
          _lyricsHorizontalDrag = 0;
          _lyricsGestureActive = true;
        });
      },
      onHorizontalDragUpdate: (details) {
        setState(() {
          _lyricsHorizontalDrag = (_lyricsHorizontalDrag + details.delta.dx)
              .clamp(0.0, pageWidth);
          _recordVisualOffset = Offset(-pageWidth + _lyricsHorizontalDrag, 0);
        });
      },
      onHorizontalDragEnd: (details) {
        final velocity = details.velocity.pixelsPerSecond.dx;
        final shouldReturn = shouldCommitDrag(
          distance: _lyricsHorizontalDrag,
          velocity: velocity,
          threshold: 56,
        );
        setState(() => _lyricsGestureActive = false);
        if (shouldReturn) {
          _showRecord();
        } else {
          setState(() {
            _recordVisualOffset = Offset(-pageWidth, 0);
            _lyricsHorizontalDrag = 0;
          });
        }
      },
      onHorizontalDragCancel: () {
        setState(() {
          _lyricsGestureActive = false;
          _recordVisualOffset = Offset(-pageWidth, 0);
          _lyricsHorizontalDrag = 0;
        });
      },
      child: _buildLyricsPage(
        trackId: trackId,
        lyricsAsync: lyricsAsync,
        isActive: _visualMode == _PlayerVisualMode.lyrics,
        audioService: audioService,
      ),
    );
  }

  Widget _buildTrackInfo(
    Track currentTrack,
    bool isDark, {
    required bool compact,
  }) {
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 40),
      child: Column(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          Text(
            currentTrack.title,
            style: TextStyle(
              fontSize: compact ? 18 : 24,
              fontWeight: FontWeight.bold,
              color: _foregroundColor(context),
              shadows: isDark
                  ? const [Shadow(color: Colors.black26, blurRadius: 10)]
                  : const [],
            ),
            textAlign: TextAlign.center,
            maxLines: compact ? 1 : 2,
            overflow: TextOverflow.ellipsis,
          ),
          SizedBox(height: compact ? 2 : 8),
          Text(
            currentTrack.artist?.name ??
                AppLocalizations.of(context).get('unknownArtist'),
            style: TextStyle(
              fontSize: compact ? 13 : 16,
              color: _foregroundColor(context, alpha: 0.7),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildLyricsPage({
    required String trackId,
    required AsyncValue<List<LyricLine>> lyricsAsync,
    required bool isActive,
    required AudioPlayerService audioService,
  }) {
    return Consumer(
      builder: (context, ref, _) {
        final positionAsync = isActive
            ? ref.watch(playerPositionProvider)
            : ref.read(playerPositionProvider);
        final currentLyricIndex = isActive
            ? ref.watch(currentLyricIndexProvider)
            : ref.read(currentLyricIndexProvider);
        return InteractiveLyricsView(
          key: ValueKey('mobile-lyrics-$trackId'),
          lyrics: lyricsAsync,
          currentIndex: currentLyricIndex,
          playbackPosition: positionAsync.value ?? Duration.zero,
          foregroundColor: _foregroundColor(context),
          onSeek: audioService.seek,
          onRefresh: () => ref.invalidate(currentTrackLyricsProvider),
        );
      },
    );
  }
}

/// Animates between the record layout (0) and the lyrics layout (1). Only the
/// mode change animates, so rotating the device still lays out at once.
class _LyricsLayoutTransition extends StatelessWidget {
  const _LyricsLayoutTransition({
    required this.collapsed,
    required this.builder,
  });

  final bool collapsed;
  final Widget Function(BuildContext context, double progress) builder;

  @override
  Widget build(BuildContext context) => TweenAnimationBuilder<double>(
    tween: Tween(end: collapsed ? 1 : 0),
    duration: MediaQuery.disableAnimationsOf(context)
        ? Duration.zero
        : const Duration(milliseconds: 280),
    curve: Curves.easeOutCubic,
    builder: (context, progress, _) => builder(context, progress),
  );
}

/// Folds the full control deck down into the mini bar: the deck's top edge
/// travels down while the bar unfolds at the bottom.
class _CollapsingDeck extends StatelessWidget {
  const _CollapsingDeck({
    required this.collapsed,
    required this.full,
    required this.mini,
  });

  final bool collapsed;
  final Widget full;
  final Widget mini;

  @override
  Widget build(BuildContext context) {
    Widget reveal(double factor, bool active, Widget child) => ClipRect(
      child: Align(
        alignment: Alignment.topCenter,
        heightFactor: factor,
        child: Opacity(
          opacity: factor,
          child: IgnorePointer(
            ignoring: !active,
            child: ExcludeSemantics(excluding: !active, child: child),
          ),
        ),
      ),
    );
    return _LyricsLayoutTransition(
      collapsed: collapsed,
      builder: (context, progress) => Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (progress < 1) reveal(1 - progress, !collapsed, full),
          if (progress > 0) reveal(progress, collapsed, mini),
        ],
      ),
    );
  }
}

class _PlayerTimeline extends ConsumerStatefulWidget {
  const _PlayerTimeline({
    required this.trackDurationSeconds,
    required this.palette,
    required this.foregroundColor,
    required this.audioService,
  });

  final int trackDurationSeconds;
  final PlayerPalette palette;
  final Color foregroundColor;
  final AudioPlayerService audioService;

  @override
  ConsumerState<_PlayerTimeline> createState() => _PlayerTimelineState();
}

class _PlayerTimelineState extends ConsumerState<_PlayerTimeline> {
  double? _dragValueMs;

  @override
  Widget build(BuildContext context) {
    final position = ref.watch(playerPositionProvider).value ?? Duration.zero;
    final buffered =
        ref.watch(playerBufferedPositionProvider).value ?? Duration.zero;
    final streamDuration = ref.watch(playerDurationProvider).value;
    final trackDuration = Duration(seconds: widget.trackDurationSeconds);
    final fallbackDuration = trackDuration.inSeconds > 0
        ? trackDuration
        : const Duration(seconds: 1);
    final duration = streamDuration == null || streamDuration.inSeconds <= 1
        ? fallbackDuration
        : streamDuration;
    final maxMs = duration.inMilliseconds.toDouble();
    final effectiveMs = (_dragValueMs ?? position.inMilliseconds.toDouble())
        .clamp(0.0, maxMs);
    final displayPosition = Duration(milliseconds: effectiveMs.toInt());

    return RepaintBoundary(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          SliderTheme(
            data: SliderThemeData(
              trackHeight: 4,
              thumbShape: const RoundSliderThumbShape(enabledThumbRadius: 6),
              overlayShape: const RoundSliderOverlayShape(overlayRadius: 16),
              activeTrackColor: widget.palette.progress,
              inactiveTrackColor: widget.foregroundColor.withValues(alpha: 0.2),
              secondaryActiveTrackColor: widget.foregroundColor.withValues(
                alpha: bufferedTrackAlpha,
              ),
              thumbColor: widget.palette.progress,
              overlayColor: widget.palette.progress.withValues(alpha: 0.14),
              trackShape: const RoundedRectSliderTrackShape(),
            ),
            child: Slider(
              value: effectiveMs,
              secondaryTrackValue: buffered.inMilliseconds.toDouble().clamp(
                0.0,
                maxMs,
              ),
              min: 0,
              max: maxMs,
              onChangeStart: (value) {
                setState(() => _dragValueMs = value);
              },
              onChanged: (value) {
                setState(() => _dragValueMs = value);
              },
              onChangeEnd: (value) async {
                setState(() => _dragValueMs = null);
                try {
                  await widget.audioService.seek(
                    Duration(milliseconds: value.toInt()),
                  );
                } catch (_) {
                  if (context.mounted) {
                    SnackBarHelper.showError(
                      context,
                      AppLocalizations.of(context).get('cannotSeekPlayback'),
                    );
                  }
                }
              },
            ),
          ),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 20),
            child: Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                Text(
                  formatDuration(displayPosition),
                  style: TextStyle(
                    fontSize: 12,
                    color: widget.foregroundColor.withValues(alpha: 0.6),
                  ),
                ),
                Text(
                  formatDuration(duration),
                  style: TextStyle(
                    fontSize: 12,
                    color: widget.foregroundColor.withValues(alpha: 0.6),
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}
