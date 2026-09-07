import 'dart:async';
import 'dart:math' as math;
import 'dart:ui';

import 'package:flutter/material.dart';
import 'package:follow/core/network/cover_image_provider.dart';
import 'package:follow/core/theme/follow_theme_tokens.dart';
import 'package:follow/core/theme/player_palette.dart';
import 'package:follow/data/models/track.dart';

@Deprecated('Use the explicit backdrop layer keys instead.')
const playerBackdropSwitcherKey = ValueKey('player-backdrop-switcher');
const playerBackdropBaseLayerKey = ValueKey('player-backdrop-base-layer');
const playerBackdropIncomingLayerKey = ValueKey(
  'player-backdrop-incoming-layer',
);
const playerBackdropVisualBoundaryKey = ValueKey(
  'player-backdrop-visual-boundary',
);
const playerBackdropBlurKey = ValueKey('player-backdrop-blur');
const playerBackdropScrimKey = ValueKey('player-backdrop-scrim');
const playerBackdropPrimaryGlowKey = ValueKey('player-backdrop-primary-glow');
const playerBackdropAmbientGlowKey = ValueKey('player-backdrop-ambient-glow');
const playerBackdropFallbackKey = ValueKey('player-backdrop-fallback');
const playerBackdropImageFallbackKey = ValueKey(
  'player-backdrop-image-fallback',
);
const playerBackdropImagePrepareDebounce = Duration(milliseconds: 48);

ValueKey<String> playerBackdropVisualKey(String identity) =>
    ValueKey<String>('player-backdrop-visual:$identity');

ValueKey<String> playerBackdropCoverKey(Track? track) => ValueKey<String>(
  'player-backdrop-cover:${coverImageIdentityForTrack(track) ?? 'missing'}',
);

typedef PlayerBackdropImageReady =
    FutureOr<bool> Function(ImageProvider<Object> provider);
typedef PlayerBackdropImageCacheReady =
    FutureOr<bool> Function(ImageProvider<Object> provider);

abstract interface class PlayerBackdropImagePreparation {
  Future<bool> get completed;

  void cancel();
}

typedef PlayerBackdropImagePreparationFactory =
    PlayerBackdropImagePreparation Function(ImageProvider<Object> provider);

class _FutureBackdropImagePreparation
    implements PlayerBackdropImagePreparation {
  _FutureBackdropImagePreparation(Future<bool> source) {
    source.then(_complete, onError: (_, __) => _complete(false));
  }

  final Completer<bool> _completed = Completer<bool>();

  @override
  Future<bool> get completed => _completed.future;

  @override
  void cancel() => _complete(false);

  void _complete(bool ready) {
    if (!_completed.isCompleted) _completed.complete(ready);
  }
}

class _ImageStreamBackdropPreparation
    implements PlayerBackdropImagePreparation {
  _ImageStreamBackdropPreparation(
    this._provider,
    this._configuration, {
    required bool evictPendingOnCancel,
  }) : _evictPendingOnCancel = evictPendingOnCancel {
    unawaited(_start());
  }

  final ImageProvider<Object> _provider;
  final ImageConfiguration _configuration;
  final bool _evictPendingOnCancel;
  final Completer<bool> _completed = Completer<bool>();
  Object? _cacheKey;
  ImageStream? _stream;
  ImageStreamListener? _listener;

  Future<void> _start() async {
    try {
      final cacheKey = await _provider.obtainKey(_configuration);
      if (_completed.isCompleted) return;
      _cacheKey = cacheKey;
      final stream = _provider.resolve(_configuration);
      final listener = ImageStreamListener((imageInfo, _) {
        imageInfo.dispose();
        _complete(true);
      }, onError: (_, __) => _complete(false));
      _stream = stream;
      _listener = listener;
      stream.addListener(listener);
    } catch (_) {
      _complete(false);
    }
  }

  @override
  Future<bool> get completed => _completed.future;

  @override
  void cancel() {
    if (_completed.isCompleted) return;
    _detachListener();
    final cacheKey = _cacheKey;
    if (_evictPendingOnCancel && cacheKey != null) {
      final cache = PaintingBinding.instance.imageCache;
      if (cache.statusForKey(cacheKey).pending) {
        // This background-only ResizeImage is still pending. Removing the
        // ImageCache listener lets its completer stop work when no other
        // listener exists. Shared listeners or the underlying provider may
        // still keep a request alive, so this is not an HTTP cancellation
        // guarantee.
        cache.evict(cacheKey);
      }
    }
    _completed.complete(false);
  }

  void _complete(bool ready) {
    if (_completed.isCompleted) return;
    _detachListener();
    _completed.complete(ready);
  }

  void _detachListener() {
    final stream = _stream;
    final listener = _listener;
    _stream = null;
    _listener = null;
    if (stream != null && listener != null) stream.removeListener(listener);
  }
}

@immutable
class PlayerBackdropVisual {
  const PlayerBackdropVisual({
    required this.identity,
    required this.imageProvider,
    required this.palette,
  });

  final String identity;
  final ImageProvider<Object>? imageProvider;
  final PlayerPalette palette;

  @override
  bool operator ==(Object other) {
    return identical(this, other) ||
        other is PlayerBackdropVisual &&
            identity == other.identity &&
            imageProvider == other.imageProvider &&
            palette == other.palette;
  }

  @override
  int get hashCode => Object.hash(identity, imageProvider, palette);
}

class PlayerAuroraBackground extends StatefulWidget {
  const PlayerAuroraBackground({
    required this.track,
    required this.palette,
    required this.child,
    this.imageProviderOverride,
    this.paletteReady = true,
    @visibleForTesting this.imageReadyOverride,
    @visibleForTesting this.imageCacheReadyOverride,
    @visibleForTesting this.imagePreparationOverride,
    @visibleForTesting this.backdropImageProviderOverride,
    super.key,
  });

  final Track? track;
  final PlayerPalette palette;
  final Widget child;
  final ImageProvider<Object>? imageProviderOverride;
  final bool paletteReady;

  @visibleForTesting
  final PlayerBackdropImageReady? imageReadyOverride;

  @visibleForTesting
  final PlayerBackdropImageCacheReady? imageCacheReadyOverride;

  @visibleForTesting
  final PlayerBackdropImagePreparationFactory? imagePreparationOverride;

  @visibleForTesting
  final ImageProvider<Object>? backdropImageProviderOverride;

  @override
  State<PlayerAuroraBackground> createState() => _PlayerAuroraBackgroundState();
}

class _PlayerAuroraBackgroundState extends State<PlayerAuroraBackground>
    with SingleTickerProviderStateMixin {
  static const _earlyRetargetOpacity = 0.20;
  static const _fastFinishDuration = Duration(milliseconds: 80);

  late final AnimationController _controller;
  late final CurvedAnimation _incomingOpacity;
  late PlayerBackdropVisual _base;
  PlayerBackdropVisual? _incoming;
  PlayerBackdropVisual? _pendingLatest;
  PlayerBackdropImagePreparation? _activePreparation;
  Timer? _prepareDebounceTimer;
  final Map<String, ImageProvider<Object>> _readyImages = {};
  PlayerBackdropVisual? _desiredVisual;
  String? _desiredIdentity;
  bool? _desiredPaletteReady;
  Duration _standardDuration = const Duration(milliseconds: 240);
  int _prepareGeneration = 0;
  bool _initialized = false;
  bool _hasPublishedPreparedVisual = false;
  bool _fastFinishing = false;
  bool _rebasingController = false;
  bool? _disableAnimations;

  @override
  void initState() {
    super.initState();
    _controller = AnimationController(vsync: this)
      ..addStatusListener(_handleAnimationStatus);
    _incomingOpacity = CurvedAnimation(
      parent: _controller,
      curve: Curves.easeOutCubic,
    );
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final disableAnimations = MediaQuery.disableAnimationsOf(context);
    final becameReduced = _disableAnimations == false && disableAnimations;
    _disableAnimations = disableAnimations;
    _standardDuration = context.followTokens.motionStandard;
    _controller.duration = _standardDuration;
    final target = _targetVisual();
    if (!_initialized) {
      _base = _brandFallbackVisual(
        brightness: Theme.of(context).brightness,
        palette: widget.palette,
      );
      _initialized = true;
    }
    if (becameReduced) _promoteLatestPreparedForReducedMotion();
    _updateDesiredVisual(target);
  }

  @override
  void didUpdateWidget(covariant PlayerAuroraBackground oldWidget) {
    super.didUpdateWidget(oldWidget);
    _updateDesiredVisual(_targetVisual());
  }

  @override
  void dispose() {
    _prepareGeneration++;
    _cancelActivePreparation();
    _incomingOpacity.dispose();
    _controller
      ..removeStatusListener(_handleAnimationStatus)
      ..dispose();
    super.dispose();
  }

  PlayerBackdropVisual _targetVisual() {
    final brightness = Theme.of(context).brightness;
    final artworkIdentity = coverImageIdentityForTrack(widget.track);
    final provider = artworkIdentity == null
        ? null
        : widget.imageProviderOverride ??
              widget.backdropImageProviderOverride ??
              playerBackdropImageProviderForTrack(widget.track)!;
    return PlayerBackdropVisual(
      identity: '${brightness.name}|${artworkIdentity ?? 'missing'}',
      imageProvider: provider,
      palette: widget.palette,
    );
  }

  PlayerBackdropVisual _brandFallbackVisual({
    required Brightness brightness,
    required PlayerPalette palette,
    String? identity,
  }) {
    return PlayerBackdropVisual(
      identity: identity ?? '${brightness.name}|missing',
      imageProvider: null,
      palette: palette,
    );
  }

  void _updateDesiredVisual(PlayerBackdropVisual target) {
    final paletteReady = widget.paletteReady;
    if (_desiredVisual == target && _desiredPaletteReady == paletteReady) {
      return;
    }

    final generation = ++_prepareGeneration;
    _cancelActivePreparation();
    _desiredVisual = target;
    _desiredIdentity = target.identity;
    _desiredPaletteReady = paletteReady;
    if (!paletteReady) return;

    final provider = target.imageProvider;
    if (provider == null) {
      _publishPrepared(target, generation);
      return;
    }

    final artworkIdentity = _artworkIdentity(target.identity);
    final readyProvider = _readyImages[artworkIdentity];
    if (readyProvider != null && readyProvider == provider) {
      unawaited(_reuseReadyOrPrepare(target, artworkIdentity, generation));
      return;
    }
    if (readyProvider != null) _readyImages.remove(artworkIdentity);

    _beginPreparing(target, artworkIdentity, generation);
  }

  Future<void> _reuseReadyOrPrepare(
    PlayerBackdropVisual target,
    String artworkIdentity,
    int generation,
  ) async {
    final provider = target.imageProvider!;
    var resident = false;
    try {
      final cacheReadyOverride = widget.imageCacheReadyOverride;
      if (cacheReadyOverride != null) {
        final cacheReady = cacheReadyOverride(provider);
        if (cacheReady is bool) {
          resident = cacheReady;
        } else {
          resident = await cacheReady;
          if (!_isCurrentPreparation(generation, target.identity)) return;
        }
      } else {
        var cacheStatusFailed = false;
        final status = await provider.obtainCacheStatus(
          configuration: createLocalImageConfiguration(context),
          handleError: (_, __) => cacheStatusFailed = true,
        );
        if (!_isCurrentPreparation(generation, target.identity)) return;
        resident =
            !cacheStatusFailed &&
            status != null &&
            !status.pending &&
            (status.keepAlive || status.live);
      }
    } catch (_) {
      if (!_isCurrentPreparation(generation, target.identity)) return;
    }

    if (!_isCurrentPreparation(generation, target.identity)) return;
    if (resident) {
      _readyImages[artworkIdentity] = provider;
      _publishPrepared(target, generation);
      return;
    }

    _readyImages.remove(artworkIdentity);
    _beginPreparing(target, artworkIdentity, generation);
  }

  void _beginPreparing(
    PlayerBackdropVisual target,
    String artworkIdentity,
    int generation,
  ) {
    final provider = target.imageProvider!;
    PlayerBackdropImagePreparation? preparation;
    final preparationOverride = widget.imagePreparationOverride;
    if (preparationOverride != null) {
      try {
        preparation = preparationOverride(provider);
      } catch (_) {
        _finishPreparation(target, artworkIdentity, generation, false);
        return;
      }
    } else {
      final readinessOverride = widget.imageReadyOverride;
      if (readinessOverride != null) {
        try {
          final readiness = readinessOverride(provider);
          if (readiness is bool) {
            _finishPreparation(target, artworkIdentity, generation, readiness);
            return;
          }
          preparation = _FutureBackdropImagePreparation(readiness);
        } catch (_) {
          _finishPreparation(target, artworkIdentity, generation, false);
          return;
        }
      } else {
        assert(_prepareDebounceTimer == null);
        _prepareDebounceTimer = Timer(playerBackdropImagePrepareDebounce, () {
          _prepareDebounceTimer = null;
          if (!_isCurrentPreparation(generation, target.identity)) return;
          _activatePreparation(
            target,
            artworkIdentity,
            generation,
            _ImageStreamBackdropPreparation(
              provider,
              createLocalImageConfiguration(context),
              evictPendingOnCancel:
                  widget.imageProviderOverride == null &&
                  provider is ResizeImage,
            ),
          );
        });
        return;
      }
    }

    _activatePreparation(target, artworkIdentity, generation, preparation);
  }

  void _activatePreparation(
    PlayerBackdropVisual target,
    String artworkIdentity,
    int generation,
    PlayerBackdropImagePreparation preparation,
  ) {
    assert(_activePreparation == null);
    _activePreparation = preparation;
    unawaited(
      _awaitPreparation(target, artworkIdentity, generation, preparation),
    );
  }

  Future<void> _awaitPreparation(
    PlayerBackdropVisual target,
    String artworkIdentity,
    int generation,
    PlayerBackdropImagePreparation preparation,
  ) async {
    try {
      final ready = await preparation.completed;
      if (identical(_activePreparation, preparation)) {
        _activePreparation = null;
      }
      if (!_isCurrentPreparation(generation, target.identity)) return;
      _finishPreparation(target, artworkIdentity, generation, ready);
    } catch (_) {
      if (identical(_activePreparation, preparation)) {
        _activePreparation = null;
      }
      if (!_isCurrentPreparation(generation, target.identity)) return;
      _finishPreparation(target, artworkIdentity, generation, false);
    }
  }

  void _cancelActivePreparation() {
    _prepareDebounceTimer?.cancel();
    _prepareDebounceTimer = null;
    final active = _activePreparation;
    _activePreparation = null;
    active?.cancel();
  }

  void _finishPreparation(
    PlayerBackdropVisual target,
    String artworkIdentity,
    int generation,
    bool ready,
  ) {
    if (!_isCurrentPreparation(generation, target.identity)) return;
    if (ready) {
      _readyImages[artworkIdentity] = target.imageProvider!;
      _publishPrepared(target, generation);
      return;
    }
    _publishPrepared(
      PlayerBackdropVisual(
        identity: target.identity,
        imageProvider: null,
        palette: target.palette,
      ),
      generation,
    );
  }

  bool _isCurrentPreparation(int generation, String identity) {
    return mounted &&
        generation == _prepareGeneration &&
        identity == _desiredIdentity;
  }

  void _publishPrepared(PlayerBackdropVisual target, int generation) {
    if (!_isCurrentPreparation(generation, target.identity)) return;
    if (!_hasPublishedPreparedVisual) {
      _hasPublishedPreparedVisual = true;
      _replaceBase(target);
      return;
    }
    _acceptTarget(target);
  }

  String _artworkIdentity(String identity) {
    final separator = identity.indexOf('|');
    return separator < 0 ? identity : identity.substring(separator + 1);
  }

  void _acceptTarget(PlayerBackdropVisual target) {
    if (MediaQuery.maybeOf(context)?.disableAnimations ?? false) {
      _replaceBase(target);
      return;
    }

    if (target.identity == _base.identity) {
      if (_incoming == null) {
        if (_base != target) setState(() => _base = target);
        return;
      }
      setState(() {
        _base = target;
        _pendingLatest = null;
        _fastFinishing = false;
      });
      if (_controller.status != AnimationStatus.reverse) {
        _animateBackToBase();
      }
      return;
    }

    final incoming = _incoming;
    if (incoming?.identity == target.identity) {
      if (incoming != target || _pendingLatest != null) {
        setState(() {
          _incoming = target;
          _pendingLatest = null;
        });
      }
      if (_controller.status == AnimationStatus.reverse ||
          _controller.status == AnimationStatus.dismissed) {
        _animateToEnd();
      }
      return;
    }

    if (incoming == null) {
      _startTransition(target);
      return;
    }

    if (_incomingOpacity.value <= _earlyRetargetOpacity) {
      setState(() {
        _incoming = target;
        _pendingLatest = null;
        _fastFinishing = false;
      });
      if (_controller.status == AnimationStatus.reverse ||
          !_controller.isAnimating) {
        _animateToEnd();
      }
      return;
    }

    final wasFastFinishing = _fastFinishing;
    setState(() {
      _pendingLatest = target;
      _fastFinishing = true;
    });
    if (!wasFastFinishing) _fastFinish();
  }

  void _promoteLatestPreparedForReducedMotion() {
    final desiredIdentity = _desiredIdentity;
    PlayerBackdropVisual? preparedForDesired;
    for (final candidate in [_pendingLatest, _incoming, _base]) {
      if (candidate?.identity == desiredIdentity) {
        preparedForDesired = candidate;
        break;
      }
    }
    final target = preparedForDesired ?? _pendingLatest ?? _incoming ?? _base;
    _controller.stop();
    _resetController();
    _base = target;
    _incoming = null;
    _pendingLatest = null;
    _fastFinishing = false;
  }

  void _replaceBase(PlayerBackdropVisual target) {
    if (_incoming == null && _pendingLatest == null && _base == target) return;
    _controller.stop();
    _resetController();
    setState(() {
      _base = target;
      _incoming = null;
      _pendingLatest = null;
      _fastFinishing = false;
    });
  }

  void _startTransition(PlayerBackdropVisual target) {
    _controller.stop();
    _resetController();
    setState(() {
      _incoming = target;
      _pendingLatest = null;
      _fastFinishing = false;
    });
    _animateToEnd();
  }

  void _animateToEnd() {
    final remainingMilliseconds = math.max(
      1,
      (_standardDuration.inMilliseconds * (1 - _controller.value)).round(),
    );
    _controller.animateTo(
      1,
      duration: Duration(milliseconds: remainingMilliseconds),
      curve: Curves.linear,
    );
  }

  void _animateBackToBase() {
    final reverseMilliseconds = math.max(
      1,
      (_standardDuration.inMilliseconds * _controller.value).round(),
    );
    _controller.animateBack(
      0,
      duration: Duration(milliseconds: reverseMilliseconds),
      curve: Curves.linear,
    );
  }

  void _fastFinish() {
    final naturalRemaining = math.max(
      1,
      (_standardDuration.inMilliseconds * (1 - _controller.value)).round(),
    );
    final finishMilliseconds = math.min(
      _fastFinishDuration.inMilliseconds,
      naturalRemaining,
    );
    _controller.animateTo(
      1,
      duration: Duration(milliseconds: finishMilliseconds),
      curve: Curves.linear,
    );
  }

  void _handleAnimationStatus(AnimationStatus status) {
    if (_rebasingController) return;
    if (status == AnimationStatus.completed) {
      _promoteIncoming();
    } else if (status == AnimationStatus.dismissed && _incoming != null) {
      setState(() {
        _incoming = null;
        _pendingLatest = null;
        _fastFinishing = false;
      });
    }
  }

  void _promoteIncoming() {
    final promoted = _incoming;
    if (promoted == null) return;
    final latest = _pendingLatest;
    final continues = latest != null && latest.identity != promoted.identity;
    final promotedBase = !continues && latest != null ? latest : promoted;

    _resetController();
    setState(() {
      _base = promotedBase;
      _incoming = continues ? latest : null;
      _pendingLatest = null;
      _fastFinishing = false;
    });
    if (continues) _animateToEnd();
  }

  void _resetController() {
    _rebasingController = true;
    _controller.value = 0;
    _rebasingController = false;
  }

  @override
  Widget build(BuildContext context) {
    return Stack(
      fit: StackFit.expand,
      children: [
        RepaintBoundary(
          key: playerBackdropVisualBoundaryKey,
          child: AnimatedBuilder(
            animation: _controller,
            builder: (context, _) {
              final incoming = _incoming;
              final palette = incoming == null
                  ? _base.palette
                  : PlayerPalette.lerp(
                      _base.palette,
                      incoming.palette,
                      _incomingOpacity.value,
                    );
              return Stack(
                fit: StackFit.expand,
                children: [
                  SizedBox.expand(
                    key: playerBackdropBaseLayerKey,
                    child: _BackdropLayer(visual: _base),
                  ),
                  if (incoming != null)
                    SizedBox.expand(
                      key: playerBackdropIncomingLayerKey,
                      child: FadeTransition(
                        opacity: _incomingOpacity,
                        child: _BackdropLayer(visual: incoming),
                      ),
                    ),
                  _BackdropAtmosphere(palette: palette),
                ],
              );
            },
          ),
        ),
        widget.child,
      ],
    );
  }
}

class _BackdropLayer extends StatelessWidget {
  const _BackdropLayer({required this.visual});

  final PlayerBackdropVisual visual;

  @override
  Widget build(BuildContext context) {
    final provider = visual.imageProvider;
    return SizedBox.expand(
      key: playerBackdropVisualKey(visual.identity),
      child: provider == null
          ? SizedBox.expand(
              key: playerBackdropFallbackKey,
              child: _BrandFallback(palette: visual.palette),
            )
          : SizedBox.expand(
              key: ValueKey<String>(
                'player-backdrop-cover:${_artworkIdentity(visual.identity)}',
              ),
              child: ImageFiltered(
                imageFilter: ImageFilter.blur(sigmaX: 52, sigmaY: 52),
                child: Transform.scale(
                  scale: 1.25,
                  child: Image(
                    key: playerBackdropBlurKey,
                    image: provider,
                    fit: BoxFit.cover,
                    errorBuilder: (_, __, ___) => _BrandFallback(
                      key: playerBackdropImageFallbackKey,
                      palette: visual.palette,
                    ),
                  ),
                ),
              ),
            ),
    );
  }

  String _artworkIdentity(String identity) {
    final separator = identity.indexOf('|');
    return separator < 0 ? identity : identity.substring(separator + 1);
  }
}

class _BackdropAtmosphere extends StatelessWidget {
  const _BackdropAtmosphere({required this.palette});

  final PlayerPalette palette;

  @override
  Widget build(BuildContext context) {
    return Stack(
      fit: StackFit.expand,
      children: [
        DecoratedBox(
          key: playerBackdropScrimKey,
          decoration: BoxDecoration(
            gradient: LinearGradient(
              begin: Alignment.topCenter,
              end: Alignment.bottomCenter,
              colors: [
                palette.scrim.withValues(alpha: 0.28),
                palette.scrim.withValues(alpha: 0.82),
                palette.scrim.withValues(alpha: 0.96),
              ],
              stops: const [0, 0.62, 1],
            ),
          ),
        ),
        DecoratedBox(
          key: playerBackdropPrimaryGlowKey,
          decoration: BoxDecoration(
            gradient: RadialGradient(
              center: const Alignment(-0.72, -0.78),
              radius: 1.05,
              colors: [
                palette.secondary.withValues(alpha: 0.34),
                Colors.transparent,
              ],
            ),
          ),
        ),
        DecoratedBox(
          key: playerBackdropAmbientGlowKey,
          decoration: BoxDecoration(
            gradient: RadialGradient(
              center: const Alignment(0.82, -0.28),
              radius: 0.92,
              colors: [
                palette.ambient.withValues(alpha: 0.26),
                Colors.transparent,
              ],
            ),
          ),
        ),
      ],
    );
  }
}

class _BrandFallback extends StatelessWidget {
  const _BrandFallback({required this.palette, super.key});

  final PlayerPalette palette;

  @override
  Widget build(BuildContext context) {
    return DecoratedBox(
      decoration: BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [palette.scrim, palette.secondary, palette.ambient],
        ),
      ),
    );
  }
}
