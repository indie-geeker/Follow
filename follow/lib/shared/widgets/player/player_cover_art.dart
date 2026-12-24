import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:follow/core/theme/follow_theme_tokens.dart';
import 'package:follow/core/theme/player_palette.dart';
import 'package:follow/data/models/track.dart';
import 'package:follow/shared/gestures/drag_commit.dart';
import 'package:follow/shared/widgets/track_cover_image.dart';

const vinylRecordSurfaceKey = ValueKey('vinyl-record-surface');
const vinylRecordVisualKey = ValueKey('vinyl-record-visual');
const vinylRotationKey = ValueKey('vinyl-record-rotation');
const vinylRecordRasterBoundaryKey = ValueKey('vinyl-record-raster-boundary');
const vinylGroovesKey = ValueKey('vinyl-record-grooves');
const vinylSpindleKey = ValueKey('vinyl-record-spindle');
const vinylCoverLayerKey = ValueKey('vinyl-cover-layer');
const vinylEdgeAssetKey = ValueKey('vinyl-edge-asset');
const vinylTonearmKey = ValueKey('vinyl-tonearm');
const vinylTonearmRotationKey = ValueKey('vinyl-tonearm-rotation');
const vinylTonearmAssetKey = ValueKey('vinyl-tonearm-asset');
const vinylCurrentRecordPageKey = ValueKey('vinyl-record-page-current');
const vinylPreviousRecordPageKey = ValueKey('vinyl-record-page-previous');
const vinylNextRecordPageKey = ValueKey('vinyl-record-page-next');

const _vinylEdgeAssetPath = 'assets/images/music-circle.png';
const _tonearmAssetPath = 'assets/images/play-bar.png';

/// Large circular record surface for the mobile player.
class PlayerCoverArt extends StatefulWidget {
  /// The committed playback track. When [visualTrack] is supplied, this remains
  /// the audio source while [visualTrack] exclusively drives the record pager.
  final Track track;

  /// The latest visual intent supplied by the parent.
  ///
  /// A null value keeps the legacy contract where [track] is also the visual
  /// track, so there is never more than one source of visual truth.
  final Track? visualTrack;
  final Track? previousTrack;
  final Track? nextTrack;
  final double size;
  final VoidCallback? onSwipeUp;
  final VoidCallback? onSwipeDown;
  final VoidCallback? onSwipeLeft;
  final VoidCallback? onSwipeRight;
  final ValueChanged<int>? onVerticalSwipeIntent;
  final ValueChanged<bool>? onVerticalSettleChanged;
  final Offset restingOffset;
  final ValueChanged<Offset>? onVisualOffsetChanged;
  final ValueChanged<bool>? onDragStateChanged;
  final bool applyVisualOffset;
  final double maxVerticalVisualOffset;
  final bool isPlaying;

  /// Audio preparation keeps the legacy tap, horizontal swipe, vertical swipe,
  /// and rotation gates. Only [onVerticalSwipeIntent] bypasses this gate.
  final bool isBusy;
  final bool Function()? onInteractionAttempt;
  final VoidCallback? onInteractionStart;
  final VoidCallback? onInteractionEnd;
  final VoidCallback? onTap;
  final PlayerPalette? palette;

  const PlayerCoverArt({
    super.key,
    required this.track,
    this.visualTrack,
    this.previousTrack,
    this.nextTrack,
    this.size = 280,
    this.onSwipeUp,
    this.onSwipeDown,
    this.onSwipeLeft,
    this.onSwipeRight,
    this.onVerticalSwipeIntent,
    this.onVerticalSettleChanged,
    this.restingOffset = Offset.zero,
    this.onVisualOffsetChanged,
    this.onDragStateChanged,
    this.applyVisualOffset = true,
    this.maxVerticalVisualOffset = double.infinity,
    this.isPlaying = false,
    this.isBusy = false,
    this.onInteractionAttempt,
    this.onInteractionStart,
    this.onInteractionEnd,
    this.onTap,
    this.palette,
  }) : assert(maxVerticalVisualOffset >= 0);

  @override
  State<PlayerCoverArt> createState() => _PlayerCoverArtState();
}

class _PlayerCoverArtState extends State<PlayerCoverArt>
    with TickerProviderStateMixin {
  static const _axisLockThreshold = 10.0;
  static const _horizontalThreshold = 56.0;
  static const _verticalThresholdFraction = 0.3;

  /// Drag resistance when there is no adjacent record to page to.
  static const _edgeResistance = 0.35;
  static const _reboundDuration = Duration(milliseconds: 280);
  static const _pageGap = 12.0;
  static const _pageSettleDuration = Duration(milliseconds: 240);
  static const _pageFastFinishDuration = Duration(milliseconds: 80);
  static const _earlyRetargetThreshold = 0.2;
  static const _tonearmSettleDuration = Duration(milliseconds: 350);
  static const _tonearmRestingTurns = -25 / 360;
  static const _tonearmPlayingTurns = -3 / 360;
  static const _tonearmPivotFractionX = 0.11;
  static const _tonearmPivot = Alignment(_tonearmPivotFractionX * 2 - 1, -0.86);
  static const _tonearmWidthFactor = 0.50;
  static const _tonearmHeightFactor = 0.75;

  Offset _rawDragOffset = Offset.zero;
  Offset _dragOffset = Offset.zero;
  Axis? _lockedAxis;
  bool _isDragging = false;
  bool _isSettling = false;
  bool _interactionConsumed = false;
  bool _fastFinishing = false;
  bool _rebasingPageController = false;
  bool _awaitingLegacyHandoff = false;
  bool _busyVerticalProbe = false;
  bool _dragStateNotified = false;
  bool _pointerInteractionActive = false;
  int _lastVerticalDirection = -1;
  int _incomingDirection = -1;
  int _latestDirection = -1;
  late Track _baseTrack;
  Track? _incomingTrack;
  Track? _latestTarget;
  late final AnimationController _rotationController;
  late final AnimationController _pageController;

  /// Runs 1 → 0 while a cancelled vertical drag glides back to rest.
  late final AnimationController _reboundController;
  double _reboundFrom = 0;
  Timer? _legacySwipeTimer;
  int _legacySwipeToken = 0;
  int _settleNotificationToken = 0;
  bool? _disableAnimations;

  Track get _visualTrack => widget.visualTrack ?? widget.track;

  @override
  void initState() {
    super.initState();
    _baseTrack = _visualTrack;
    _rotationController = AnimationController(
      vsync: this,
      duration: const Duration(seconds: 24),
    );
    _pageController = AnimationController(
      vsync: this,
      duration: _pageSettleDuration,
    )..addStatusListener(_handlePageAnimationStatus);
    _reboundController = AnimationController(
      vsync: this,
      duration: _reboundDuration,
    );
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final disableAnimations = MediaQuery.disableAnimationsOf(context);
    final becameReduced = _disableAnimations == false && disableAnimations;
    _disableAnimations = disableAnimations;
    if (becameReduced) _promoteLatestForReducedMotion();
    _syncRotation();
  }

  @override
  void didUpdateWidget(covariant PlayerCoverArt oldWidget) {
    super.didUpdateWidget(oldWidget);
    final oldVisualTrack = oldWidget.visualTrack ?? oldWidget.track;
    final visualChanged = oldVisualTrack.id != _visualTrack.id;
    if (visualChanged) {
      _rotationController.value = 0;
      if (widget.visualTrack == null && !_awaitingLegacyHandoff) {
        _replaceBaseImmediately(_visualTrack);
      } else {
        _acceptVisualTarget(
          _visualTrack,
          direction: _directionForTarget(_visualTrack),
        );
      }
    } else {
      _refreshMatchingTrack(_visualTrack);
    }
    if (!oldWidget.isBusy && widget.isBusy && _awaitingLegacyHandoff) {
      _invalidateLegacyHandoff();
    }
    if (oldWidget.isPlaying != widget.isPlaying ||
        oldWidget.isBusy != widget.isBusy ||
        visualChanged) {
      _syncRotation();
    }
  }

  @override
  void dispose() {
    _legacySwipeTimer?.cancel();
    _legacySwipeToken++;
    _pageController
      ..removeStatusListener(_handlePageAnimationStatus)
      ..dispose();
    _reboundController.dispose();
    _rotationController.dispose();
    super.dispose();
  }

  void _syncRotation() {
    final shouldRotate =
        widget.isPlaying &&
        !widget.isBusy &&
        !_isDragging &&
        !_isSettling &&
        !MediaQuery.disableAnimationsOf(context);
    if (shouldRotate) {
      if (!_rotationController.isAnimating) {
        _rotationController.repeat();
      }
    } else {
      _rotationController.stop();
    }
  }

  void _handlePanDown(DragDownDetails _) {
    _interactionConsumed = widget.onInteractionAttempt?.call() ?? false;
    if (_interactionConsumed) return;
    _pointerInteractionActive = true;
    widget.onInteractionStart?.call();
  }

  void _handlePanCancel() {
    try {
      if (_interactionConsumed) {
        _interactionConsumed = false;
        return;
      }
      final shouldTap = !_isDragging && !_isSettling && !widget.isBusy;
      final suppressFeedback =
          widget.isBusy ||
          (_isSettling && widget.onVerticalSwipeIntent == null);
      _resetDrag(notify: !shouldTap && !suppressFeedback);
      if (shouldTap) widget.onTap?.call();
    } finally {
      _finishPointerInteraction();
    }
  }

  void _handlePanStart(DragStartDetails _) {
    if (_interactionConsumed) return;
    _reboundController.value = 0;
    if (_isSettling && widget.onVerticalSwipeIntent == null) return;
    if (widget.isBusy && widget.onVerticalSwipeIntent == null) return;
    if (widget.isBusy) {
      setState(() {
        _busyVerticalProbe = true;
        _isDragging = false;
        _rawDragOffset = Offset.zero;
        _dragOffset = Offset.zero;
        _lockedAxis = null;
      });
      return;
    }
    setState(() {
      _busyVerticalProbe = false;
      _isDragging = true;
      _dragStateNotified = true;
      _rawDragOffset = Offset.zero;
      _dragOffset = Offset.zero;
      _lockedAxis = null;
    });
    _syncRotation();
    widget.onDragStateChanged?.call(true);
  }

  void _handlePanUpdate(DragUpdateDetails details) {
    if (_interactionConsumed) return;
    if (!_isDragging && !_busyVerticalProbe) return;
    var activatedBusyVerticalDrag = false;
    var reportsVisualOffset = false;
    setState(() {
      _rawDragOffset += details.delta;
      if (_lockedAxis == null &&
          _rawDragOffset.distance >= _axisLockThreshold) {
        _lockedAxis = _rawDragOffset.dx.abs() > _rawDragOffset.dy.abs()
            ? Axis.horizontal
            : Axis.vertical;
      }
      if (_busyVerticalProbe) {
        if (_lockedAxis != Axis.vertical) {
          _dragOffset = Offset.zero;
          return;
        }
        _busyVerticalProbe = false;
        _isDragging = true;
        _dragStateNotified = true;
        activatedBusyVerticalDrag = true;
      }
      final projectedOffset = switch (_lockedAxis) {
        Axis.horizontal => Offset(_rawDragOffset.dx, 0),
        Axis.vertical => Offset(0, _rawDragOffset.dy),
        null => Offset.zero,
      };
      _dragOffset = _lockedAxis == Axis.vertical
          ? Offset(
              0,
              projectedOffset.dy.clamp(
                -widget.maxVerticalVisualOffset,
                widget.maxVerticalVisualOffset,
              ),
            )
          : projectedOffset;
      reportsVisualOffset = true;
    });
    if (activatedBusyVerticalDrag) {
      _syncRotation();
      widget.onDragStateChanged?.call(true);
    }
    if (reportsVisualOffset) {
      widget.onVisualOffsetChanged?.call(widget.restingOffset + _dragOffset);
    }
  }

  void _handlePanEnd(DragEndDetails details) {
    try {
      if (_interactionConsumed) {
        _interactionConsumed = false;
        return;
      }
      if (!_isDragging) {
        final suppressFeedback =
            widget.isBusy ||
            (_isSettling && widget.onVerticalSwipeIntent == null);
        _resetDrag(notify: !suppressFeedback);
        return;
      }
      if (_lockedAxis == null && _rawDragOffset.distance < _axisLockThreshold) {
        _resetDrag(notify: false);
        if (!widget.isBusy) widget.onTap?.call();
        return;
      }

      final horizontal = _lockedAxis == Axis.horizontal;
      final distance = horizontal ? _rawDragOffset.dx : _rawDragOffset.dy;
      final velocity = horizontal
          ? details.velocity.pixelsPerSecond.dx
          : details.velocity.pixelsPerSecond.dy;
      final completed = shouldCommitDrag(
        distance: distance,
        velocity: velocity,
        threshold: horizontal
            ? _horizontalThreshold
            : math.max(
                _horizontalThreshold,
                _pageSpan * _verticalThresholdFraction,
              ),
      );

      if (completed && !horizontal) {
        final direction = distance < 0 ? -1 : 1;
        final legacyCallback = direction < 0
            ? widget.onSwipeUp
            : widget.onSwipeDown;
        if (widget.onVerticalSwipeIntent != null ||
            (!widget.isBusy && legacyCallback != null)) {
          _completeVerticalPageTurn(
            direction: direction,
            legacyCallback: legacyCallback,
          );
          return;
        }
      }

      final callback = completed && horizontal && !widget.isBusy
          ? (distance < 0 ? widget.onSwipeLeft : widget.onSwipeRight)
          : null;
      if (callback == null && completed && !horizontal) {
        _resetDrag();
        return;
      }

      _resetDrag(notify: callback == null);
      if (callback != null) {
        HapticFeedback.selectionClick();
        callback();
      }
    } finally {
      _finishPointerInteraction();
    }
  }

  void _finishPointerInteraction() {
    if (!_pointerInteractionActive) return;
    _pointerInteractionActive = false;
    widget.onInteractionEnd?.call();
  }

  void _handleSemanticTap() {
    if (widget.isBusy || (widget.onInteractionAttempt?.call() ?? false)) return;
    widget.onTap?.call();
  }

  void _completeVerticalPageTurn({
    required int direction,
    required VoidCallback? legacyCallback,
  }) {
    final reduceMotion = MediaQuery.disableAnimationsOf(context);
    final adjacentTrack = direction < 0
        ? widget.nextTrack
        : widget.previousTrack;
    final initialProgress = (_rawDragOffset.dy.abs() / _pageSpan).clamp(
      0.0,
      1.0,
    );
    final notifyDragState = _dragStateNotified;
    _lastVerticalDirection = direction;
    setState(() {
      _busyVerticalProbe = false;
      _isDragging = false;
      _dragStateNotified = false;
      _rawDragOffset = Offset.zero;
      _dragOffset = Offset.zero;
      _lockedAxis = null;
    });
    if (notifyDragState) widget.onDragStateChanged?.call(false);
    widget.onVisualOffsetChanged?.call(widget.restingOffset);

    if (adjacentTrack != null) {
      final usesLegacyHandoff =
          widget.onVerticalSwipeIntent == null && legacyCallback != null;
      if (usesLegacyHandoff) _cancelLegacySwipeTimer();
      _awaitingLegacyHandoff = usesLegacyHandoff;
      _acceptVisualTarget(
        adjacentTrack,
        direction: direction,
        initialProgress: initialProgress,
      );
    }

    final intentCallback = widget.onVerticalSwipeIntent;
    if (intentCallback != null) {
      HapticFeedback.selectionClick();
      intentCallback(direction);
    } else if (legacyCallback != null) {
      if (reduceMotion || adjacentTrack == null) {
        HapticFeedback.selectionClick();
        legacyCallback();
        _syncRotation();
        return;
      }
      _scheduleLegacySwipeCallback(legacyCallback);
    }
    _syncRotation();
  }

  void _scheduleLegacySwipeCallback(VoidCallback callback) {
    _legacySwipeTimer?.cancel();
    final token = ++_legacySwipeToken;
    _legacySwipeTimer = Timer(_pageSettleDuration, () {
      _legacySwipeTimer = null;
      if (!mounted || token != _legacySwipeToken) return;
      if (!_awaitingLegacyHandoff) return;
      if (widget.isBusy) {
        _invalidateLegacyHandoff();
        return;
      }
      HapticFeedback.selectionClick();
      callback();
    });
  }

  void _cancelLegacySwipeTimer() {
    _legacySwipeTimer?.cancel();
    _legacySwipeTimer = null;
    _legacySwipeToken++;
  }

  void _invalidateLegacyHandoff() {
    _cancelLegacySwipeTimer();
    if (!_awaitingLegacyHandoff) return;
    final notifySettled = _isSettling;
    _pageController.stop();
    _rebasingPageController = true;
    _pageController.value = 0;
    _rebasingPageController = false;
    setState(() {
      _awaitingLegacyHandoff = false;
      _incomingTrack = null;
      _latestTarget = null;
      _fastFinishing = false;
      _isSettling = false;
    });
    if (notifySettled) widget.onVerticalSettleChanged?.call(false);
    _syncRotation();
  }

  double get _pageSpan => widget.size + _pageGap;

  int _directionForTarget(Track target) {
    if (widget.nextTrack?.id == target.id) return -1;
    if (widget.previousTrack?.id == target.id) return 1;
    return _lastVerticalDirection;
  }

  void _refreshMatchingTrack(Track target) {
    if (_baseTrack.id == target.id) _baseTrack = target;
    if (_incomingTrack?.id == target.id) _incomingTrack = target;
    if (_latestTarget?.id == target.id) _latestTarget = target;
  }

  void _replaceBaseImmediately(Track target) {
    final notifySettled = _isSettling;
    _cancelLegacySwipeTimer();
    _rebasingPageController = true;
    _pageController.value = 0;
    _rebasingPageController = false;
    setState(() {
      _baseTrack = target;
      _incomingTrack = null;
      _latestTarget = null;
      _fastFinishing = false;
      _awaitingLegacyHandoff = false;
      _isSettling = false;
    });
    if (notifySettled) widget.onVerticalSettleChanged?.call(false);
  }

  void _promoteLatestForReducedMotion() {
    final notifySettled = _isSettling;
    final notifyDragState = _dragStateNotified;
    final notifyVisualOffset =
        _rawDragOffset != Offset.zero || _dragOffset != Offset.zero;
    final target = widget.visualTrack != null
        ? _visualTrack
        : _latestTarget ?? _incomingTrack ?? _baseTrack;
    final preserveLegacyHandoff = _awaitingLegacyHandoff;
    if (!preserveLegacyHandoff) _cancelLegacySwipeTimer();
    _pageController.stop();
    _rebasingPageController = true;
    _pageController.value = 0;
    _rebasingPageController = false;
    _baseTrack = target;
    _incomingTrack = null;
    _latestTarget = null;
    _fastFinishing = false;
    _awaitingLegacyHandoff = preserveLegacyHandoff;
    _isSettling = false;
    _busyVerticalProbe = false;
    _isDragging = false;
    _dragStateNotified = false;
    _rawDragOffset = Offset.zero;
    _dragOffset = Offset.zero;
    _lockedAxis = null;

    if (notifySettled) _notifySettledAfterFrame();
    if (notifyDragState || notifyVisualOffset) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted || _isDragging) return;
        if (notifyDragState) widget.onDragStateChanged?.call(false);
        if (notifyVisualOffset) {
          widget.onVisualOffsetChanged?.call(widget.restingOffset);
        }
      });
    }
  }

  void _notifySettledAfterFrame() {
    final token = ++_settleNotificationToken;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || token != _settleNotificationToken || _isSettling) return;
      widget.onVerticalSettleChanged?.call(false);
    });
  }

  void _acceptVisualTarget(
    Track target, {
    required int direction,
    double initialProgress = 0,
  }) {
    if (MediaQuery.disableAnimationsOf(context)) {
      final notifySettled = _isSettling;
      _cancelLegacySwipeTimer();
      _rebasingPageController = true;
      _pageController.value = 0;
      _rebasingPageController = false;
      setState(() {
        _baseTrack = target;
        _incomingTrack = null;
        _latestTarget = null;
        _fastFinishing = false;
        _awaitingLegacyHandoff = false;
        _isSettling = false;
      });
      if (notifySettled) _notifySettledAfterFrame();
      _syncRotation();
      return;
    }

    if (_baseTrack.id == target.id) {
      _cancelLegacySwipeTimer();
      _baseTrack = target;
      _latestTarget = null;
      _awaitingLegacyHandoff = false;
      if (_incomingTrack == null) return;
      _fastFinishing = false;
      final reverseMilliseconds = math.max(
        1,
        math.min(
          _pageFastFinishDuration.inMilliseconds,
          (_pageSettleDuration.inMilliseconds * _pageController.value).round(),
        ),
      );
      _pageController.animateBack(
        0,
        duration: Duration(milliseconds: reverseMilliseconds),
        curve: Curves.easeOutCubic,
      );
      return;
    }

    if (_incomingTrack?.id == target.id) {
      if (_awaitingLegacyHandoff && _pageController.value >= 1) {
        _awaitingLegacyHandoff = false;
        _promoteIncomingPage();
        return;
      }
      setState(() {
        _incomingTrack = target;
        _latestTarget = null;
        _fastFinishing = false;
      });
      if (_pageController.status == AnimationStatus.reverse) {
        _animatePageToEnd();
      }
      return;
    }

    if (_incomingTrack == null) {
      _startPageTransition(
        target,
        direction: direction,
        initialProgress: initialProgress,
      );
      return;
    }

    if (_pageController.value <= _earlyRetargetThreshold) {
      setState(() {
        _incomingTrack = target;
        _incomingDirection = direction;
        _latestTarget = null;
        _fastFinishing = false;
      });
      _animatePageToEnd();
      return;
    }

    setState(() {
      _latestTarget = target;
      _latestDirection = direction;
    });
    if (_fastFinishing) return;
    _fastFinishing = true;
    final naturalRemaining =
        (_pageSettleDuration.inMilliseconds * (1 - _pageController.value))
            .round();
    final finishMilliseconds = math.max(
      1,
      math.min(_pageFastFinishDuration.inMilliseconds, naturalRemaining),
    );
    _pageController.animateTo(
      1,
      duration: Duration(milliseconds: finishMilliseconds),
      curve: Curves.easeOutCubic,
    );
  }

  void _startPageTransition(
    Track target, {
    required int direction,
    double initialProgress = 0,
  }) {
    _settleNotificationToken++;
    final notifySettling = !_isSettling;
    _rebasingPageController = true;
    _pageController.value = initialProgress.clamp(0.0, 1.0);
    _rebasingPageController = false;
    setState(() {
      _incomingTrack = target;
      _incomingDirection = direction;
      _latestTarget = null;
      _fastFinishing = false;
      _isSettling = true;
    });
    if (notifySettling) widget.onVerticalSettleChanged?.call(true);
    _animatePageToEnd();
    _syncRotation();
  }

  void _animatePageToEnd() {
    _pageController.animateTo(
      1,
      duration: _pageSettleDuration,
      curve: Curves.easeOutCubic,
    );
  }

  void _handlePageAnimationStatus(AnimationStatus status) {
    if (_rebasingPageController) return;
    if (status == AnimationStatus.completed) {
      if (_awaitingLegacyHandoff && _incomingTrack?.id != _visualTrack.id) {
        return;
      }
      _promoteIncomingPage();
    } else if (status == AnimationStatus.dismissed && _incomingTrack != null) {
      final notifySettled = _isSettling;
      _cancelLegacySwipeTimer();
      setState(() {
        _incomingTrack = null;
        _latestTarget = null;
        _fastFinishing = false;
        _awaitingLegacyHandoff = false;
        _isSettling = false;
      });
      if (notifySettled) widget.onVerticalSettleChanged?.call(false);
      _syncRotation();
    }
  }

  void _promoteIncomingPage() {
    final promoted = _incomingTrack;
    if (promoted == null) return;
    final latest = _latestTarget;
    final continues = latest != null && latest.id != promoted.id;
    final latestDirection = _latestDirection;

    _cancelLegacySwipeTimer();
    _rebasingPageController = true;
    _pageController.value = 0;
    _rebasingPageController = false;
    final notifySettled = !continues && _isSettling;
    setState(() {
      _baseTrack = promoted;
      _incomingTrack = continues ? latest : null;
      _incomingDirection = latestDirection;
      _latestTarget = null;
      _fastFinishing = false;
      _awaitingLegacyHandoff = false;
      _isSettling = continues;
    });
    _rotationController.value = 0;
    if (continues) {
      _animatePageToEnd();
    } else {
      if (notifySettled) widget.onVerticalSettleChanged?.call(false);
      _syncRotation();
    }
  }

  /// Vertical drag as drawn: 1:1 towards a neighbour, resisted at the ends.
  double get _displayedVerticalDrag {
    final offset = _rawDragOffset.dy.clamp(-_pageSpan, _pageSpan);
    final adjacent = offset < 0 ? widget.nextTrack : widget.previousTrack;
    return adjacent == null ? offset * _edgeResistance : offset;
  }

  void _resetDrag({bool notify = true}) {
    if (!mounted) return;
    if (_isDragging &&
        _lockedAxis == Axis.vertical &&
        !MediaQuery.disableAnimationsOf(context)) {
      _reboundFrom = _displayedVerticalDrag;
      _reboundController
        ..value = 1
        ..animateTo(0, curve: Curves.easeOutCubic);
    }
    final notifyDragState = _dragStateNotified;
    setState(() {
      _busyVerticalProbe = false;
      _isDragging = false;
      _dragStateNotified = false;
      _rawDragOffset = Offset.zero;
      _dragOffset = Offset.zero;
      _lockedAxis = null;
    });
    if (notifyDragState) widget.onDragStateChanged?.call(false);
    _syncRotation();
    if (notify) {
      widget.onVisualOffsetChanged?.call(widget.restingOffset);
    }
  }

  @override
  Widget build(BuildContext context) {
    final brightness = Theme.of(context).brightness;
    final palette =
        widget.palette ??
        PlayerPalette.fallback(
          brightness: brightness,
          tokens: context.followTokens,
        );
    final reduceMotion = MediaQuery.disableAnimationsOf(context);
    final visualOffset = reduceMotion
        ? widget.restingOffset
        : widget.restingOffset + _dragOffset;
    final appliedOffset = widget.applyVisualOffset ? visualOffset : Offset.zero;
    final tonearmWidth = widget.size * _tonearmWidthFactor;
    final tonearmHeight = widget.size * _tonearmHeightFactor;
    final tonearmLeft = widget.size / 2 - tonearmWidth * _tonearmPivotFractionX;

    return Semantics(
      image: true,
      button: true,
      onTap: _handleSemanticTap,
      label:
          '唱片封面：${_visualTrack.title}。点击${widget.isPlaying ? '暂停' : '播放'}，上滑下一首，下滑上一首，左滑歌词，右滑播放队列',
      child: GestureDetector(
        key: vinylRecordSurfaceKey,
        behavior: HitTestBehavior.opaque,
        onPanDown: _handlePanDown,
        onPanStart: _handlePanStart,
        onPanUpdate: _handlePanUpdate,
        onPanEnd: _handlePanEnd,
        onPanCancel: _handlePanCancel,
        child: AnimatedContainer(
          key: vinylRecordVisualKey,
          duration: reduceMotion || _isDragging
              ? Duration.zero
              : const Duration(milliseconds: 240),
          curve: Curves.easeOutCubic,
          transform: Matrix4.translationValues(appliedOffset.dx, 0, 0),
          width: widget.size,
          height: widget.size,
          decoration: BoxDecoration(
            shape: BoxShape.circle,
            boxShadow: [
              BoxShadow(
                color: palette.glow.withValues(alpha: 0.32),
                blurRadius: 40,
                spreadRadius: 8,
              ),
              BoxShadow(
                color: Colors.black.withValues(alpha: 0.28),
                blurRadius: 28,
                offset: const Offset(0, 14),
              ),
            ],
          ),
          child: Stack(
            clipBehavior: Clip.none,
            fit: StackFit.expand,
            children: [
              ClipRect(
                child: AnimatedBuilder(
                  animation: Listenable.merge([
                    _pageController,
                    _reboundController,
                  ]),
                  builder: (context, _) => _buildRecordPages(reduceMotion),
                ),
              ),
              Positioned(
                key: vinylTonearmKey,
                left: tonearmLeft,
                top: -widget.size * 0.28,
                width: tonearmWidth,
                height: tonearmHeight,
                child: IgnorePointer(
                  child: ExcludeSemantics(
                    child: AnimatedRotation(
                      key: vinylTonearmRotationKey,
                      turns: widget.isPlaying
                          ? _tonearmPlayingTurns
                          : _tonearmRestingTurns,
                      alignment: _tonearmPivot,
                      duration: reduceMotion
                          ? Duration.zero
                          : _tonearmSettleDuration,
                      curve: Curves.easeInOutCubic,
                      child: Image.asset(
                        _tonearmAssetPath,
                        key: vinylTonearmAssetKey,
                        fit: BoxFit.contain,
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
  }

  Widget _buildRecordPages(bool reduceMotion) {
    var baseOffset = 0.0;
    Track? incomingTrack = _incomingTrack;
    var incomingDirection = _incomingDirection;

    if (incomingTrack != null && !reduceMotion) {
      final progress = _pageController.value;
      baseOffset = incomingDirection * _pageSpan * progress;
    } else if (!reduceMotion) {
      final dragOffset = _isDragging && _lockedAxis == Axis.vertical
          ? _displayedVerticalDrag
          : _reboundFrom * _reboundController.value;
      if (dragOffset != 0) {
        incomingDirection = dragOffset < 0 ? -1 : 1;
        incomingTrack = incomingDirection < 0
            ? widget.nextTrack
            : widget.previousTrack;
        baseOffset = dragOffset;
      }
    }

    final incomingOffset = incomingTrack == null
        ? 0.0
        : incomingDirection *
              _pageSpan *
              ((_incomingTrack == null
                      ? baseOffset.abs() / _pageSpan
                      : _pageController.value) -
                  1);
    final incomingKey = incomingDirection < 0
        ? vinylNextRecordPageKey
        : vinylPreviousRecordPageKey;

    return Stack(
      fit: StackFit.expand,
      children: [
        _buildRecordPage(
          key: vinylCurrentRecordPageKey,
          track: _baseTrack,
          verticalOffset: baseOffset,
          isCurrent: true,
        ),
        if (incomingTrack != null)
          _buildRecordPage(
            key: incomingKey,
            track: incomingTrack,
            verticalOffset: incomingOffset,
          ),
      ],
    );
  }

  Widget _buildRecordPage({
    required Key key,
    required Track track,
    required double verticalOffset,
    bool isCurrent = false,
  }) {
    final coverSize = widget.size * 0.69;
    final record = Stack(
      fit: StackFit.expand,
      children: [
        Center(
          child: SizedBox.square(
            key: isCurrent ? vinylCoverLayerKey : null,
            dimension: coverSize,
            child: ClipOval(
              child: TrackCoverImage(track: track, size: coverSize),
            ),
          ),
        ),
        KeyedSubtree(
          key: isCurrent ? vinylGroovesKey : null,
          child: Image.asset(
            _vinylEdgeAssetPath,
            key: isCurrent ? vinylEdgeAssetKey : null,
            fit: BoxFit.contain,
          ),
        ),
        Center(
          child: Container(
            key: isCurrent ? vinylSpindleKey : null,
            width: math.max(8, widget.size * 0.035),
            height: math.max(8, widget.size * 0.035),
            decoration: BoxDecoration(
              shape: BoxShape.circle,
              color: Colors.white,
              border: Border.all(color: Colors.black.withValues(alpha: 0.32)),
            ),
          ),
        ),
      ],
    );

    return AnimatedContainer(
      key: key,
      duration: Duration.zero,
      curve: Curves.easeOutCubic,
      transform: Matrix4.translationValues(0, verticalOffset, 0),
      child: isCurrent
          ? RotationTransition(
              key: vinylRotationKey,
              turns: _rotationController,
              child: RepaintBoundary(
                key: vinylRecordRasterBoundaryKey,
                child: record,
              ),
            )
          : ExcludeSemantics(child: record),
    );
  }
}
