import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:follow/core/l10n/l10n.dart';
import 'package:follow/core/theme/follow_theme_tokens.dart';
import 'package:follow/core/theme/spine_colors.dart';
import 'package:follow/data/models/track.dart';
import 'package:follow/data/providers/audio_provider.dart';
import 'package:follow/router/mobile_navigation.dart';
import 'package:follow/shared/widgets/orbit/pill_buttons.dart';
import 'package:follow/shared/widgets/orbit/record_shelf.dart';
import 'package:follow/shared/widgets/orbit/shelf_page.dart';
import 'package:follow/shared/widgets/orbit/sleeve.dart';
import 'package:follow/shared/widgets/orbit/song_row.dart';
import 'package:follow/shared/widgets/orbit/spinning.dart';
import 'package:follow/shared/widgets/play_queue_sheet.dart';
import 'package:follow/shared/widgets/player/arc_track_switcher.dart';
import 'package:follow/shared/widgets/player/player_mode_control.dart';

const queueRecordKey = ValueKey('queue-record');

/// Opens the play queue: a page of its own on phones, a sheet where there is
/// more room.
Future<void> showPlayQueue(BuildContext context) {
  final wide = usesDesktopNavigation(MediaQuery.sizeOf(context).width);
  return showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    showDragHandle: false,
    // The page covers everything, so there is nothing beside it to tap.
    isDismissible: wide,
    backgroundColor: Colors.transparent,
    shape: wide ? null : const RoundedRectangleBorder(),
    constraints: wide ? null : const BoxConstraints(),
    sheetAnimationStyle: MediaQuery.disableAnimationsOf(context)
        ? AnimationStyle.noAnimation
        : null,
    builder: (_) => wide ? const PlayQueueSheet() : const QueuePage(),
  );
}

/// The queue on phones: the playing record half behind a wide circle, with the
/// songs on it in the order they will play. Pulling the page down closes it.
class QueuePage extends ConsumerStatefulWidget {
  const QueuePage({super.key});

  @override
  ConsumerState<QueuePage> createState() => _QueuePageState();
}

class _QueuePageState extends ConsumerState<QueuePage> {
  static const _headerHeight = 48.0;

  /// From the header to the top of the circle, with the record showing.
  static const _recordSpace = 152.0;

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
  void dispose() {
    _scroll?.dispose();
    super.dispose();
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
    final textTheme = Theme.of(context).textTheme;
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
    // The sheet around the page takes this away from its content.
    final top = MediaQueryData.fromView(View.of(context)).padding.top;
    final showRecord =
        current != null &&
        size.height - top >= 560 &&
        MediaQuery.textScalerOf(context).scale(18) <= 18 * 1.6;
    final header = top + _headerHeight;
    final panelTop = header + (showRecord ? _recordSpace : 4);

    return Scaffold(
      backgroundColor: tokens.background,
      resizeToAvoidBottomInset: false,
      body: Stack(
        children: [
          if (showRecord) ...[
            Positioned.fill(
              child: CustomPaint(
                painter: _RingsPainter(
                  center: Offset(
                    size.width / 2,
                    header + _Record.size / 2 + 36,
                  ),
                  tokens: tokens,
                ),
              ),
            ),
            Positioned(
              top: header + 36,
              left: 0,
              right: 0,
              child: Center(child: _Record(track: current)),
            ),
          ],
          Positioned.fill(
            top: panelTop,
            child: CustomPaint(painter: _PanelPainter(tokens)),
          ),
          Positioned.fill(
            child: SafeArea(
              top: false,
              bottom: false,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  SizedBox(height: top),
                  SizedBox(
                    height: _headerHeight,
                    child: Row(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [
                        Padding(
                          padding: const EdgeInsets.only(left: 12),
                          child: IconButton(
                            tooltip: l10n.get('close'),
                            color: tokens.textPrimary,
                            icon: const Icon(
                              Icons.keyboard_arrow_down_rounded,
                              size: 30,
                            ),
                            onPressed: () => Navigator.pop(context),
                          ),
                        ),
                        if (tracks.isNotEmpty)
                          Padding(
                            padding: const EdgeInsets.only(right: 12),
                            child: TextButton(
                              style: TextButton.styleFrom(
                                foregroundColor: tokens.textPrimary,
                                minimumSize: const Size(48, 48),
                                textStyle: textTheme.titleMedium?.copyWith(
                                  fontSize: 17,
                                  fontWeight: FontWeight.w500,
                                ),
                              ),
                              onPressed: _clear,
                              child: Text(l10n.get('clear')),
                            ),
                          ),
                      ],
                    ),
                  ),
                  SizedBox(height: panelTop - header + 34),
                  _Heading(count: tracks.length, mode: mode),
                  const SizedBox(height: 8),
                  Expanded(
                    child: tracks.isEmpty
                        ? ShelfMessage(
                            title: l10n.get('emptyQueue'),
                            text: l10n.get('emptyQueueDesc'),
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
        ],
      ),
    );
  }
}

/// How many songs there are, and the switch for the play mode.
class _Heading extends ConsumerWidget {
  const _Heading({required this.count, required this.mode});

  final int count;
  final PlayMode mode;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    final tokens = context.followTokens;
    final textTheme = Theme.of(context).textTheme;
    void nextMode() =>
        unawaited(ref.read(playerModeProvider.notifier).nextMode());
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
            child: TextButton.icon(
              style: TextButton.styleFrom(
                foregroundColor: tokens.brandPrimary,
                minimumSize: const Size(48, 48),
                padding: const EdgeInsets.symmetric(horizontal: 12),
                textStyle: textTheme.titleMedium?.copyWith(
                  fontSize: 17,
                  fontWeight: FontWeight.w500,
                ),
              ),
              icon: Icon(mode.icon, size: 22),
              label: Text(mode.label(l10n)),
              onPressed: nextMode,
            ),
          ),
        ],
      ),
    );
  }
}

/// The playing record. A tap pauses it or lets it go on.
class _Record extends ConsumerWidget {
  const _Record({required this.track});

  final Track track;

  static const size = 236.0;
  static const _cover = 212.0;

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
    final colors = fallbackSpineColors(track);
    return Semantics(
      container: true,
      button: true,
      label: AppLocalizations.of(context).get(playing ? 'pause' : 'play'),
      excludeSemantics: true,
      onTap: toggle,
      child: GestureDetector(
        key: queueRecordKey,
        onTap: toggle,
        child: Container(
          width: size,
          height: size,
          alignment: Alignment.center,
          decoration: BoxDecoration(
            shape: BoxShape.circle,
            color: context.followTokens.vinyl,
          ),
          child: Spinning(
            spinning: playing,
            turn: const Duration(seconds: 16),
            child: ClipOval(
              child: SizedBox.square(
                dimension: _cover,
                child: SleeveImage(
                  coverUrl: track.coverUrl,
                  size: _cover,
                  placeholder: ColoredBox(
                    color: colors.background,
                    child: Icon(
                      Icons.music_note_rounded,
                      size: 72,
                      color: colors.foreground,
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _RingsPainter extends CustomPainter {
  const _RingsPainter({required this.center, required this.tokens});

  final Offset center;
  final FollowThemeTokens tokens;

  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint()..style = PaintingStyle.stroke;
    void ring(double radius, Color color, double width) => canvas.drawCircle(
      center,
      radius,
      paint
        ..color = color
        ..strokeWidth = width,
    );
    ring(306, tokens.outline, 1.5);
    ring(236, tokens.outline, 1.5);
    ring(176, Color.lerp(tokens.outline, tokens.plankEdge, 0.42)!, 1.5);
    ring(136, tokens.brandPrimary, 5);
  }

  @override
  bool shouldRepaint(_RingsPainter oldDelegate) =>
      center != oldDelegate.center || tokens != oldDelegate.tokens;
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
