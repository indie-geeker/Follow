import 'dart:async';
import 'dart:math' as math;

import 'package:auto_route/auto_route.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:follow/core/l10n/l10n.dart';
import 'package:follow/core/theme/follow_theme_tokens.dart';
import 'package:follow/core/utils/duration_utils.dart';
import 'package:follow/core/utils/snackbar_helper.dart';
import 'package:follow/data/models/track.dart';
import 'package:follow/data/providers/audio_provider.dart';
import 'package:follow/data/providers/lyrics_provider.dart';
import 'package:follow/data/providers/playlist_provider.dart';
import 'package:follow/router/app_router.dart';
import 'package:follow/shared/gestures/drag_commit.dart';
import 'package:follow/shared/widgets/lyrics/arc_lyrics_view.dart';
import 'package:follow/shared/widgets/marquee_text.dart';
import 'package:follow/shared/widgets/orbit/now_playing_ring.dart';
import 'package:follow/shared/widgets/orbit/queue_page.dart';
import 'package:follow/shared/widgets/orbit/spinning.dart';
import 'package:follow/shared/widgets/player/arc_progress_ring.dart';
import 'package:follow/shared/widgets/player/arc_track_switcher.dart';
import 'package:follow/shared/widgets/player/audio_quality_menu.dart';
import 'package:follow/shared/widgets/player/orbit_player_controls.dart';
import 'package:follow/shared/widgets/player/player_volume_control.dart';
import 'package:follow/shared/widgets/player/playlist_gallery_drawer.dart';
import 'package:follow/shared/widgets/player/tonearm.dart';
import 'package:follow/shared/widgets/states/app_state_kind.dart';
import 'package:follow/shared/widgets/states/app_state_view.dart';
import 'package:follow/shared/widgets/surfaces/app_sheet.dart';
import 'package:follow/shared/widgets/track_options_sheet.dart';

const playerPageTransformKey = ValueKey('player-page-transform');
const playerFavoriteKey = ValueKey('player-favorite-button');
const playerMoreKey = ValueKey('player-more-button');
const playerTimeKey = ValueKey('player-time');

@RoutePage()
class PlayerPage extends ConsumerStatefulWidget {
  const PlayerPage({super.key});

  @override
  ConsumerState<PlayerPage> createState() => _PlayerPageState();
}

class _PlayerPageState extends ConsumerState<PlayerPage> {
  static const _dismissFraction = 0.16;
  static const _sideSwipeThreshold = 56.0;

  bool _showingLyrics = false;
  final _seekPreview = ValueNotifier<Duration?>(null);

  /// How far the queue is open, with the record on its way there.
  final _queueOpen = ValueNotifier<double>(0);
  final _stageKey = GlobalKey();
  final _lyricsRingKey = GlobalKey();

  /// The size of the screen when the lyrics replaced the stage, and where the
  /// record was on it.
  (Size, Rect?)? _lastStage;

  /// Where the record goes when the queue opens, measured on the stage.
  Offset? _queueRecordCenter;

  /// The track in the middle of the arc, while it is not the playing one.
  int? _previewed;

  double _dismissOffset = 0;
  bool _dismissDragging = false;
  double _sideSwipe = 0;

  @override
  void dispose() {
    _seekPreview.dispose();
    _queueOpen.dispose();
    super.dispose();
  }

  void _close() {
    final navigator = Navigator.of(context);
    if (navigator.canPop()) {
      navigator.pop();
    } else {
      context.router.maybePop();
    }
  }

  void _setLyrics(bool visible) {
    if (visible && !_showingLyrics) {
      _lastStage = (MediaQuery.sizeOf(context), _stageRecord());
    }
    setState(() {
      _showingLyrics = visible;
      _previewed = null;
    });
  }

  void _dismissEnd(DragEndDetails details) {
    final dismiss = shouldCommitDrag(
      distance: _dismissOffset,
      velocity: details.velocity.pixelsPerSecond.dy,
      threshold: MediaQuery.sizeOf(context).height * _dismissFraction,
      minimumDistance: 48,
    );
    setState(() {
      _dismissDragging = false;
      if (!dismiss) _dismissOffset = 0;
    });
    if (dismiss) _close();
  }

  void _sideSwipeEnd(DragEndDetails details, Animation<double> turns) {
    final distance = _sideSwipe;
    _sideSwipe = 0;
    if (!shouldCommitDrag(
      distance: distance,
      velocity: details.velocity.pixelsPerSecond.dx,
      threshold: _sideSwipeThreshold,
    )) {
      return;
    }
    if (distance < 0) {
      if (!_showingLyrics) _setLyrics(true);
    } else if (_showingLyrics) {
      _setLyrics(false);
    } else {
      unawaited(_showQueue(turns));
    }
  }

  Future<void> _showQueue(Animation<double> turns) async {
    final place = queueRecordRect(context);
    final stage = _stageKey.currentContext?.findRenderObject() as RenderBox?;
    if (place != null && stage != null) {
      setState(() => _queueRecordCenter = stage.globalToLocal(place.center));
    }
    final onStage = !_showingLyrics;
    await showPlayQueue(
      context,
      origin: place == null
          ? null
          : QueueRecordOrigin(
              rect: onStage ? _stageRecord : _lyricsRecord,
              turns: turns,
              progress: _queueOpen,
              onStage: onStage,
              stage: onStage ? _stageRecord : _stageBeforeLyrics,
            ),
    );
    if (mounted) _queueOpen.value = 0;
  }

  Rect? _stageRecord() {
    final box = _stageKey.currentContext?.findRenderObject() as RenderBox?;
    if (box == null) return null;
    final disc = RecordStageGeometry(box.size).discRect;
    return box.localToGlobal(disc.topLeft) & disc.size;
  }

  Rect? _stageBeforeLyrics() {
    final (screen, record) = _lastStage ?? (null, null);
    return screen == MediaQuery.sizeOf(context) ? record : null;
  }

  Rect? _lyricsRecord() {
    final box = _lyricsRingKey.currentContext?.findRenderObject() as RenderBox?;
    if (box == null) return null;
    return Rect.fromCircle(
      center: box.localToGlobal(box.size.center(Offset.zero)),
      radius: NowPlayingRing.recordSizeFor(_LyricsHeader.coverSize) / 2,
    );
  }

  void _showOptions(Track track) {
    showAppSheet<void>(
      context,
      builder: (sheetContext) => TrackOptionsSheet(
        track: track,
        leading: [
          const PlayerVolumeControl(),
          Padding(
            padding: const EdgeInsets.only(bottom: 8),
            child: Center(
              child: AudioQualityMenu(track: track, showLabel: true),
            ),
          ),
          AppSheetOption(
            icon: Icons.library_music_outlined,
            title: AppLocalizations.of(context).get('switchPlaylist'),
            onTap: () {
              Navigator.of(sheetContext).pop();
              _showPlaylists();
            },
          ),
        ],
      ),
    );
  }

  void _showPlaylists() {
    showAppSheet<void>(
      context,
      alwaysFromBottom: true,
      builder: (sheetContext) {
        final height = MediaQuery.sizeOf(sheetContext).height;
        return SizedBox(
          height: math.min(height * 0.9, 430),
          child: Consumer(
            builder: (context, ref, _) => PlaylistGalleryDrawer(
              playlists: ref.watch(playlistsProvider),
              currentPlaylistId: ref.watch(currentPlaylistIdProvider),
              onSelect: (playlist) => _playPlaylist(sheetContext, playlist.id),
              onClose: () => Navigator.of(sheetContext).pop(),
              onRetry: () => ref.invalidate(playlistsProvider),
            ),
          ),
        );
      },
    );
  }

  Future<void> _playPlaylist(BuildContext sheetContext, String id) async {
    final service = ref.read(audioPlayerServiceProvider);
    var problem = 'playlistLoadFailedRetry';
    try {
      final playlist = await ref.read(playlistDetailProvider(id).future);
      if (playlist.tracks.isNotEmpty) {
        await service.playPlaylist(id, playlist.tracks);
        if (sheetContext.mounted) Navigator.of(sheetContext).pop();
        return;
      }
      problem = 'playlistNoTracks';
    } catch (_) {
      // Reported below.
    }
    if (!mounted) return;
    if (sheetContext.mounted) Navigator.of(sheetContext).pop();
    SnackBarHelper.showError(
      context,
      AppLocalizations.of(context).get(problem),
    );
  }

  Future<void> _toggleFavorite(Track track) async {
    try {
      await ref.read(isFavoriteProvider(track.id).notifier).toggle();
    } catch (_) {
      if (!mounted) return;
      SnackBarHelper.showError(
        context,
        AppLocalizations.of(context).get('operationFailed'),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final track = ref.watch(currentTrackProvider);
    ref.listen(currentTrackProvider.select((track) => track?.id), (_, _) {
      _seekPreview.value = null;
    });
    if (track == null) return _buildNothingPlaying(context);
    // One record: it turns on from where it is on its way to the lyrics or
    // the queue.
    return SpinBuilder(
      spinning: ref.watch(isPlayingProvider).value ?? false,
      turn: recordTurn,
      builder: (context, turns) => _buildPlayer(context, track, turns),
    );
  }

  Widget _buildPlayer(
    BuildContext context,
    Track track,
    Animation<double> turns,
  ) {
    final tokens = context.followTokens;
    final service = ref.watch(audioPlayerServiceProvider);
    final queue = ref.watch(playQueueProvider);
    final currentIndex = ref.watch(currentIndexProvider);
    final isPlaying = ref.watch(isPlayingProvider).value ?? false;
    final isBuffering = ref.watch(isBufferingProvider).value ?? false;

    // Without a queue entry for it, the playing track stands alone.
    final inQueue =
        currentIndex >= 0 &&
        currentIndex < queue.length &&
        queue[currentIndex].id == track.id;
    final order = inQueue
        ? playOrderOf(
            queueLength: queue.length,
            mode: ref.watch(playerModeProvider),
            shuffledIndices: ref.watch(shuffledIndicesProvider),
          )
        : const <int>[];
    final tracks = inQueue ? [for (final i in order) queue[i]] : [track];
    final current = inQueue ? math.max(0, order.indexOf(currentIndex)) : 0;
    final previewed = _previewed;
    final shown = previewed == null || previewed >= tracks.length
        ? tracks[current]
        : tracks[previewed];

    void togglePlay() =>
        unawaited(isPlaying || isBuffering ? service.pause() : service.play());

    final queueRecordCenter = _queueRecordCenter;
    final glide = queueRecordCenter == null
        ? null
        : RecordGlide(
            progress: _queueOpen,
            center: queueRecordCenter,
            radius: queueRecordRadius,
          );
    final visual = AnimatedSwitcher(
      key: _stageKey,
      duration: MediaQuery.disableAnimationsOf(context)
          ? Duration.zero
          : tokens.motionStandard,
      child: _showingLyrics
          ? _Lyrics(key: ValueKey('lyrics-${track.id}'), service: service)
          : CustomPaint(
              key: const ValueKey('record'),
              painter: _RingsPainter(
                tokens,
                fadeOut: !_isLandscape(context),
                glide: glide,
              ),
              child: ArcTrackSwitcher(
                tracks: tracks,
                current: current,
                isPlaying: isPlaying,
                turns: turns,
                glide: glide,
                onPreview: (index) {
                  if (mounted) setState(() => _previewed = index);
                },
                onSelect: (index) {
                  if (index >= order.length) return;
                  unawaited(
                    // Playback failures reach the banner on their own.
                    service
                        .playQueueItemAt(order[index])
                        .then<void>((_) {}, onError: (_, _) {}),
                  );
                },
                onTogglePlay: togglePlay,
                progressRing: ArcProgressRing(
                  trackSeconds: track.durationSeconds,
                  seekPreview: _seekPreview,
                ),
              ),
            ),
    );
    final controls = OrbitPlayerControls(
      isPlaying: isPlaying,
      isBuffering: isBuffering,
      showingLyrics: _showingLyrics,
      paintPanel: !_isLandscape(context),
      onPlayPause: togglePlay,
      onPrevious: () => unawaited(service.playPrevious()),
      onNext: () => unawaited(service.playNext()),
      onShowQueue: () => unawaited(_showQueue(turns)),
      onToggleLyrics: () => _setLyrics(!_showingLyrics),
    );
    final info = Semantics(
      container: true,
      child: _TrackInfo(track: shown, seekPreview: _seekPreview),
    );
    final failure = _FailureBanner(
      onRetry: () => unawaited(service.playTrack(track)),
    );

    return PopScope(
      canPop: !_showingLyrics,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop && _showingLyrics) _setLyrics(false);
      },
      child: ColoredBox(
        color: tokens.background,
        child: GestureDetector(
          onVerticalDragStart: _showingLyrics
              ? null
              : (_) => setState(() => _dismissDragging = true),
          onVerticalDragUpdate: _showingLyrics
              ? null
              : (details) => setState(() {
                  _dismissOffset = math.max(
                    0,
                    _dismissOffset + details.delta.dy,
                  );
                }),
          onVerticalDragEnd: _showingLyrics ? null : _dismissEnd,
          onVerticalDragCancel: () {
            if (!_dismissDragging) return;
            setState(() {
              _dismissDragging = false;
              _dismissOffset = 0;
            });
          },
          onHorizontalDragStart: (_) => _sideSwipe = 0,
          onHorizontalDragUpdate: (details) => _sideSwipe += details.delta.dx,
          onHorizontalDragEnd: (details) => _sideSwipeEnd(details, turns),
          child: AnimatedContainer(
            key: playerPageTransformKey,
            duration:
                _dismissDragging || MediaQuery.disableAnimationsOf(context)
                ? Duration.zero
                : tokens.motionStandard,
            curve: Curves.easeOutCubic,
            transform: Matrix4.translationValues(0, _dismissOffset, 0),
            child: Scaffold(
              body: _isLandscape(context)
                  ? _buildLandscape(track, visual, info, failure, controls)
                  : _buildPortrait(
                      track,
                      turns,
                      visual,
                      info,
                      failure,
                      controls,
                    ),
            ),
          ),
        ),
      ),
    );
  }

  static bool _isLandscape(BuildContext context) {
    final size = MediaQuery.sizeOf(context);
    return size.width > size.height && size.height < 600;
  }

  Widget _buildPortrait(
    Track track,
    Animation<double> turns,
    Widget visual,
    Widget info,
    Widget failure,
    Widget controls,
  ) => SafeArea(
    minimum: const EdgeInsets.only(bottom: 12),
    child: Column(
      children: [
        if (_showingLyrics)
          _LyricsHeader(
            track: track,
            seekPreview: _seekPreview,
            turns: turns,
            ringKey: _lyricsRingKey,
            queueOpen: _queueOpen,
            onBack: () => _setLyrics(false),
          )
        else
          _buildHeader(track),
        Expanded(child: visual),
        if (!_showingLyrics) info,
        failure,
        const SizedBox(height: 12),
        controls,
      ],
    ),
  );

  Widget _buildLandscape(
    Track track,
    Widget visual,
    Widget info,
    Widget failure,
    Widget controls,
  ) => SafeArea(
    // The record runs off the right edge of the screen.
    right: false,
    minimum: const EdgeInsets.only(bottom: 12),
    child: Row(
      children: [
        Expanded(
          flex: 11,
          child: Column(
            children: [
              _buildHeader(track),
              Expanded(
                child: Center(child: SingleChildScrollView(child: info)),
              ),
              failure,
              controls,
            ],
          ),
        ),
        Expanded(flex: 9, child: visual),
      ],
    ),
  );

  Widget _buildHeader(Track track) {
    final l10n = AppLocalizations.of(context);
    final tokens = context.followTokens;
    final isFavorite = ref.watch(isFavoriteProvider(track.id)).value ?? false;
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 12),
      child: Row(
        children: [
          IconButton(
            tooltip: l10n.get('close'),
            constraints: const BoxConstraints.tightFor(width: 48, height: 48),
            color: tokens.textPrimary,
            icon: const Icon(Icons.keyboard_arrow_down_rounded, size: 30),
            onPressed: _close,
          ),
          const Spacer(),
          ValueListenableBuilder(
            valueListenable: _queueOpen,
            builder: (context, open, child) =>
                Opacity(opacity: playerOpacityAt(open), child: child),
            child: Row(
              children: [
                IconButton(
                  key: playerFavoriteKey,
                  tooltip: l10n.get(isFavorite ? 'unfavorite' : 'favorite'),
                  constraints: const BoxConstraints.tightFor(
                    width: 48,
                    height: 48,
                  ),
                  icon: Icon(
                    isFavorite
                        ? Icons.favorite_rounded
                        : Icons.favorite_border_rounded,
                    size: 26,
                    color: tokens.brandPrimary,
                  ),
                  onPressed: () => _toggleFavorite(track),
                ),
                IconButton(
                  key: playerMoreKey,
                  tooltip: l10n.get('moreOptions'),
                  constraints: const BoxConstraints.tightFor(
                    width: 48,
                    height: 48,
                  ),
                  color: tokens.textPrimary,
                  icon: const Icon(Icons.more_horiz_rounded, size: 26),
                  onPressed: () => _showOptions(track),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildNothingPlaying(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    return Scaffold(
      appBar: AppBar(
        backgroundColor: Colors.transparent,
        leading: IconButton(
          tooltip: l10n.get('close'),
          icon: const Icon(Icons.keyboard_arrow_down_rounded, size: 30),
          onPressed: _close,
        ),
      ),
      body: AppStateView(
        kind: AppStateKind.nothingPlaying,
        title: l10n.get('nothingPlaying'),
        description: l10n.get('nothingPlayingDesc'),
        actionLabel: l10n.get('openLibrary'),
        onAction: () => context.router.root.navigate(
          const MainShellRoute(children: [LibraryRoute()]),
        ),
      ),
    );
  }
}

class _TrackInfo extends StatelessWidget {
  const _TrackInfo({required this.track, required this.seekPreview});

  final Track track;
  final ValueNotifier<Duration?> seekPreview;

  @override
  Widget build(BuildContext context) {
    final tokens = context.followTokens;
    final textTheme = Theme.of(context).textTheme;
    final secondary = textTheme.titleMedium?.copyWith(
      fontSize: 18,
      fontWeight: FontWeight.w400,
      color: tokens.textSecondary,
    );
    return MediaQuery.withClampedTextScaling(
      maxScaleFactor: 1.5,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 28),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Semantics(
              header: true,
              child: MarqueeText(
                track.title,
                background: tokens.background,
                style: textTheme.headlineLarge?.copyWith(
                  fontSize: 36,
                  height: 42 / 36,
                  fontWeight: FontWeight.w500,
                  letterSpacing: -0.4,
                ),
              ),
            ),
            const SizedBox(height: 4),
            _ArtistAndTime(
              track: track,
              seekPreview: seekPreview,
              style: secondary,
            ),
          ],
        ),
      ),
    );
  }
}

class _ArtistAndTime extends StatelessWidget {
  const _ArtistAndTime({
    required this.track,
    required this.seekPreview,
    required this.style,
  });

  final Track track;
  final ValueNotifier<Duration?> seekPreview;
  final TextStyle? style;

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, constraints) => Row(
      children: [
        Expanded(
          child: Text(
            track.artist?.name ??
                AppLocalizations.of(context).get('unknownArtist'),
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: style,
          ),
        ),
        const SizedBox(width: 12),
        // The time gives way only when it would push the artist out.
        ConstrainedBox(
          constraints: BoxConstraints(maxWidth: constraints.maxWidth * 0.66),
          child: FittedBox(
            fit: BoxFit.scaleDown,
            child: _Time(
              key: playerTimeKey,
              seekPreview: seekPreview,
              style: style,
            ),
          ),
        ),
      ],
    ),
  );
}

/// Elapsed and total time of the playing track.
class _Time extends ConsumerWidget {
  const _Time({super.key, required this.seekPreview, required this.style});

  final ValueNotifier<Duration?> seekPreview;
  final TextStyle? style;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final position = ref.watch(playerPositionProvider).value ?? Duration.zero;
    final duration = effectiveTrackDuration(
      ref.watch(playerDurationProvider).value,
      ref.watch(currentTrackProvider)?.durationSeconds ?? 0,
    );
    return ValueListenableBuilder(
      valueListenable: seekPreview,
      builder: (context, preview, _) => Text(
        '${formatDuration(preview ?? position)} / ${formatDuration(duration)}',
        maxLines: 1,
        style: style?.copyWith(
          fontFeatures: const [FontFeature.tabularFigures()],
        ),
      ),
    );
  }
}

class _LyricsHeader extends StatelessWidget {
  const _LyricsHeader({
    required this.track,
    required this.seekPreview,
    required this.turns,
    required this.ringKey,
    required this.queueOpen,
    required this.onBack,
  });

  static const coverSize = 56.0;

  final Track track;
  final ValueNotifier<Duration?> seekPreview;
  final Animation<double> turns;
  final Key ringKey;
  final ValueListenable<double> queueOpen;
  final VoidCallback onBack;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final tokens = context.followTokens;
    final textTheme = Theme.of(context).textTheme;
    final secondary = textTheme.bodyLarge?.copyWith(
      fontSize: 16,
      color: tokens.textSecondary,
    );
    return MediaQuery.withClampedTextScaling(
      maxScaleFactor: 1.5,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(12, 0, 24, 0),
        child: Row(
          children: [
            IconButton(
              tooltip: l10n.get('backToRecord'),
              constraints: const BoxConstraints.tightFor(width: 48, height: 48),
              icon: const Icon(Icons.keyboard_arrow_down_rounded, size: 30),
              onPressed: onBack,
            ),
            const SizedBox(width: 10),
            ValueListenableBuilder(
              valueListenable: queueOpen,
              // The queue has the record while it is open.
              builder: (context, open, child) =>
                  Opacity(opacity: open > 0 ? 0 : 1, child: child),
              child: NowPlayingRing(
                key: ringKey,
                onTap: onBack,
                label: l10n.get('backToRecord'),
                size: 76,
                coverSize: coverSize,
                strokeWidth: 4,
                turns: turns,
              ),
            ),
            const SizedBox(width: 14),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Semantics(
                    header: true,
                    child: MarqueeText(
                      track.title,
                      background: tokens.background,
                      style: textTheme.titleLarge?.copyWith(
                        fontSize: 22,
                        height: 28 / 22,
                        fontWeight: FontWeight.w500,
                      ),
                    ),
                  ),
                  _ArtistAndTime(
                    track: track,
                    seekPreview: seekPreview,
                    style: secondary,
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _Lyrics extends ConsumerWidget {
  const _Lyrics({super.key, required this.service});

  final AudioPlayerService service;

  @override
  Widget build(BuildContext context, WidgetRef ref) => ArcLyricsView(
    lyrics: ref.watch(currentTrackLyricsProvider),
    currentIndex: ref.watch(currentLyricIndexProvider),
    playbackPosition: ref.watch(playerPositionProvider).value ?? Duration.zero,
    onSeek: service.seek,
    onRefresh: () => ref.invalidate(currentTrackLyricsProvider),
  );
}

class _FailureBanner extends ConsumerWidget {
  const _FailureBanner({required this.onRetry});

  final VoidCallback onRetry;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final failure = ref.watch(playbackFailureProvider);
    if (failure == null) return const SizedBox.shrink();
    final tokens = context.followTokens;
    return Container(
      key: const ValueKey('player-failure-banner'),
      margin: const EdgeInsets.fromLTRB(20, 8, 20, 0),
      padding: const EdgeInsets.only(left: 16),
      decoration: BoxDecoration(
        color: tokens.surface,
        borderRadius: BorderRadius.circular(tokens.radiusCard),
        border: Border.all(color: tokens.outline),
      ),
      child: Row(
        children: [
          Icon(Icons.wifi_off_rounded, size: 18, color: tokens.error),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              failure,
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: Theme.of(context).textTheme.bodySmall,
            ),
          ),
          TextButton(
            onPressed: onRetry,
            child: Text(AppLocalizations.of(context).get('retry')),
          ),
        ],
      ),
    );
  }
}

/// Faint rings around the record, reaching up behind the header.
class _RingsPainter extends CustomPainter {
  _RingsPainter(this.tokens, {required this.fadeOut, this.glide})
    : super(repaint: glide?.progress);

  final FollowThemeTokens tokens;
  final RecordGlide? glide;

  /// Whether the rings fade out at the bottom, where the title follows,
  /// instead of ending in a straight cut.
  final bool fadeOut;

  @override
  void paint(Canvas canvas, Size size) {
    final geometry = RecordStageGeometry(size);
    canvas
      ..save()
      ..clipRect(Rect.fromLTRB(-size.width * 2, -400, size.width, size.height));
    final center = glide?.centerFrom(geometry) ?? geometry.center;
    paintRecordRings(
      canvas,
      center: center,
      radii: recordRingRadii(
        center: center,
        scale: geometry.scale * (glide?.scaleFrom(geometry) ?? 1),
        pivot: Tonearm.pivotFor(geometry.center, geometry.discRadius),
        open: glide?.progress.value ?? 0,
      ),
      tokens: tokens,
    );
    canvas.restore();
    if (!fadeOut) return;
    // One wash over all of them: the player draws every frame while the record
    // turns, and a gradient for each ring took longer than the rest of it.
    final wash = Rect.fromLTRB(
      0,
      size.height - 96 * geometry.scale,
      size.width,
      size.height,
    );
    canvas.drawRect(
      wash,
      Paint()
        ..shader = LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: [tokens.background.withValues(alpha: 0), tokens.background],
        ).createShader(wash),
    );
  }

  @override
  bool shouldRepaint(_RingsPainter oldDelegate) =>
      tokens != oldDelegate.tokens ||
      fadeOut != oldDelegate.fadeOut ||
      glide?.center != oldDelegate.glide?.center;
}
