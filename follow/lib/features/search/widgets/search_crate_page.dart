import 'dart:math' as math;

import 'package:auto_route/auto_route.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:follow/core/l10n/l10n.dart';
import 'package:follow/core/theme/follow_theme_tokens.dart';
import 'package:follow/core/theme/spine_colors.dart';
import 'package:follow/core/utils/duration_utils.dart';
import 'package:follow/data/models/track.dart';
import 'package:follow/data/providers/audio_provider.dart';
import 'package:follow/data/providers/connectivity_provider.dart';
import 'package:follow/data/providers/download_provider.dart';
import 'package:follow/data/providers/track_provider.dart';
import 'package:follow/features/search/providers/search_provider.dart';
import 'package:follow/router/player_navigation.dart';
import 'package:follow/shared/widgets/orbit/album_stage.dart';
import 'package:follow/shared/widgets/orbit/pill_buttons.dart';
import 'package:follow/shared/widgets/orbit/record_crate.dart';
import 'package:follow/shared/widgets/orbit/record_shelf.dart';
import 'package:follow/shared/widgets/orbit/sleeve.dart';
import 'package:follow/shared/widgets/orbit/song_row.dart';

/// What the last finished search brought up.
typedef _Found = ({String query, List<Track> tracks, bool failed});

/// Where [query] stands in [text], if it does.
({int start, int end})? _matchIn(String text, String query) {
  if (query.isEmpty) return null;
  final match = RegExp(
    RegExp.escape(query),
    caseSensitive: false,
    unicode: true,
  ).firstMatch(text);
  return match == null ? null : (start: match.start, end: match.end);
}

/// The song meant most likely: the one whose title has [query] earliest.
Track? _bestOf(List<Track> tracks, String query) {
  Track? best;
  var bestStart = 0;
  for (final track in tracks) {
    final start = _matchIn(track.title, query)?.start;
    if (start != null && (best == null || start < bestStart)) {
      best = track;
      bestStart = start;
    }
  }
  return best ?? tracks.firstOrNull;
}

/// Search on phones: a crate with the whole library, out of which the songs
/// that match rise while typing.
class SearchCratePage extends ConsumerStatefulWidget {
  const SearchCratePage({super.key});

  @override
  ConsumerState<SearchCratePage> createState() => _SearchCratePageState();
}

class _SearchCratePageState extends ConsumerState<SearchCratePage> {
  late final _text = TextEditingController(text: ref.read(searchQueryProvider));
  final _focus = FocusNode();

  /// Stays on screen until the next search has finished.
  _Found? _found;
  String? _pulledId;

  @override
  void initState() {
    super.initState();
    _text.addListener(_onTyped);
  }

  @override
  void dispose() {
    _text.dispose();
    _focus.dispose();
    super.dispose();
  }

  /// Watches the field itself: finishing a word may leave its text the same.
  void _onTyped() {
    final text = _text.text;
    if (text == ref.read(searchQueryProvider)) return;
    // On iOS only unfinished words, such as pinyin on its way to Chinese, are
    // being composed. Android marks every word that way.
    if (Theme.of(context).platform == TargetPlatform.iOS &&
        _text.value.composing.isValid) {
      return;
    }
    ref.read(searchQueryProvider.notifier).setQuery(text);
  }

  void _keepResult(String query, AsyncValue<List<Track>>? results) {
    if (results == null) {
      if (_found != null) _pulledId = null;
      _found = null;
    } else if (results.hasError) {
      _pulledId = null;
      _found = (query: query, tracks: const [], failed: true);
    } else if (results.hasValue && !results.isLoading) {
      final tracks = results.requireValue;
      final isNew = _found?.query != query || _found!.failed;
      if (isNew || !tracks.any((track) => track.id == _pulledId)) {
        _pulledId = _bestOf(tracks, query)?.id;
      }
      _found = (query: query, tracks: tracks, failed: false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final tokens = context.followTokens;
    final textTheme = Theme.of(context).textTheme;
    final query = ref.watch(searchQueryProvider).trim();
    final provider = searchTracksProvider(query);
    final results = query.isEmpty ? null : ref.watch(provider);
    final library = ref.watch(searchCrateProvider);
    _keepResult(query, results);

    // Follow outside changes, but never while a word is still being composed.
    ref.listen<String>(searchQueryProvider, (_, next) {
      if (_text.value.composing.isValid || _text.text == next) return;
      _text.value = TextEditingValue(
        text: next,
        selection: TextSelection.collapsed(offset: next.length),
      );
    });

    final found = _found;
    final librarySongs = library.value?.tracks ?? const <Track>[];
    final tracks = found?.tracks ?? librarySongs;
    final upIds = {for (final track in tracks) track.id};
    final pulled = tracks.where((track) => track.id == _pulledId).firstOrNull;
    final searching = results?.isLoading ?? false;
    final settled = found != null && found.query == query && !found.failed;
    final search = settled ? ref.read(provider.notifier) : null;

    String count(String key, int count) => count == 1
        ? l10n.get('${key}One')
        : l10n.format(key, {'count': '$count'});
    final tally = searching
        ? l10n.get('searching')
        : found == null
        ? library.hasValue
              ? count(
                  library.requireValue.saved ? 'savedCount' : 'crateCount',
                  library.requireValue.total,
                )
              : library.hasError
              ? l10n.get('libraryLoadFailed')
              : ''
        : found.failed
        ? l10n.get('searchFailed')
        : tracks.isEmpty
        ? l10n.get('foundNothing')
        : count('foundCount', math.max(search?.totalCount ?? 0, tracks.length));
    final VoidCallback? retry = searching
        ? null
        : found == null
        ? library.hasError && !library.hasValue
              ? () => ref.invalidate(searchCrateProvider)
              : null
        : found.failed
        ? () => ref.invalidate(provider)
        : search?.hasLoadMoreError ?? false
        ? () => search!.loadMore(retry: true)
        : null;

    void options(Track track) {
      _focus.unfocus();
      showSongOptions(context, track);
    }

    // An empty crate looks broken, so words take its place.
    final nothingToShow =
        tracks.isEmpty &&
        librarySongs.isEmpty &&
        (library.hasValue || library.hasError);
    final offline = ref.watch(serverOfflineProvider);

    // The keyboard leaves room only for a small version of the record.
    final compact = MediaQuery.viewInsetsOf(context).bottom > 0;
    final Widget body;
    if (pulled != null) {
      body = _PulledRecord(
        key: ValueKey(compact),
        track: pulled,
        query: found?.query ?? '',
        compact: compact,
        onOptions: () => options(pulled),
        onPlay: () {
          _focus.unfocus();
          playTrackAndOpenPlayer(
            context,
            play: () => ref
                .read(audioPlayerServiceProvider)
                .playAll(tracks, startIndex: tracks.indexOf(pulled)),
          );
        },
      );
    } else {
      final name = nothingToShow && library.hasError && offline
          ? 'nothingSaved'
          : found != null
          ? (found.failed ? 'searchFailed' : 'noSongFound')
          : !nothingToShow
          ? 'findSong'
          : library.hasError
          ? 'libraryLoadFailed'
          : 'noTracks';
      final searchedSaved = settled && search!.fromSaved;
      body = _Message(
        key: ValueKey(name),
        title: l10n.get(name),
        text: l10n.get(
          name == 'noSongFound' && searchedSaved
              ? 'noSavedSongFoundDesc'
              : '${name}Desc',
        ),
        onRetry: !nothingToShow
            ? null
            : retry ?? (searching && library.hasError ? () {} : null),
        busy: library.isLoading || searching,
      );
    }

    return Scaffold(
      backgroundColor: tokens.background,
      // The keyboard slides over the page, so nothing on it moves.
      resizeToAvoidBottomInset: false,
      body: GestureDetector(
        behavior: HitTestBehavior.translucent,
        excludeFromSemantics: true,
        onTap: _focus.unfocus,
        child: SafeArea(
          bottom: false,
          child: Column(
            children: [
              ConstrainedBox(
                constraints: const BoxConstraints(minHeight: 56),
                child: Padding(
                  padding: const EdgeInsets.only(
                    left: recordShelfPadding,
                    right: 12,
                  ),
                  child: Row(
                    children: [
                      Expanded(
                        child: Semantics(
                          container: true,
                          header: true,
                          child: Text(
                            l10n.search,
                            style: textTheme.headlineMedium?.copyWith(
                              fontSize: 26,
                              fontWeight: FontWeight.w500,
                            ),
                          ),
                        ),
                      ),
                      TextButton(
                        style: TextButton.styleFrom(
                          foregroundColor: tokens.textPrimary,
                          minimumSize: const Size(48, 48),
                          padding: const EdgeInsets.symmetric(horizontal: 12),
                          textStyle: textTheme.titleMedium?.copyWith(
                            fontSize: 17,
                            fontWeight: FontWeight.w500,
                          ),
                        ),
                        onPressed: () => context.router.maybePop(),
                        child: Text(l10n.get('cancel')),
                      ),
                    ],
                  ),
                ),
              ),
              Padding(
                padding: const EdgeInsets.symmetric(
                  horizontal: recordShelfPadding,
                ),
                child: _SearchField(controller: _text, focusNode: _focus),
              ),
              Expanded(
                child: LayoutBuilder(
                  builder: (context, constraints) {
                    final bottom =
                        math.max(
                          MediaQuery.viewInsetsOf(context).bottom,
                          MediaQuery.viewPaddingOf(context).bottom,
                        ) +
                        16;
                    return SingleChildScrollView(
                      keyboardDismissBehavior:
                          ScrollViewKeyboardDismissBehavior.onDrag,
                      padding: EdgeInsets.only(top: 16, bottom: bottom),
                      child: ConstrainedBox(
                        constraints: BoxConstraints(
                          minHeight: math.max(
                            0,
                            constraints.maxHeight - 16 - bottom,
                          ),
                        ),
                        child: Column(
                          // Without the crate the message has the page to itself.
                          mainAxisAlignment: nothingToShow
                              ? MainAxisAlignment.center
                              : MainAxisAlignment.start,
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            if (!nothingToShow) ...[
                              Padding(
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 12,
                                ),
                                child: RecordCrate(
                                  tracks: tracks,
                                  sunk: found == null
                                      ? const []
                                      : librarySongs
                                            .where(
                                              (track) =>
                                                  !upIds.contains(track.id),
                                            )
                                            .take(30)
                                            .toList(),
                                  selectedId: pulled?.id,
                                  onPull: (track) {
                                    _focus.unfocus();
                                    setState(() => _pulledId = track.id);
                                  },
                                  onOptions: options,
                                  onNearEnd: () => found == null
                                      ? ref
                                            .read(searchCrateProvider.notifier)
                                            .loadMore()
                                      : search?.loadMore(),
                                ),
                              ),
                              _CrateFront(
                                tally: tally,
                                announce: !searching,
                                onRetry: retry,
                              ),
                            ],
                            AnimatedSwitcher(
                              duration: MediaQuery.disableAnimationsOf(context)
                                  ? Duration.zero
                                  : const Duration(milliseconds: 200),
                              layoutBuilder: (current, previous) => Stack(
                                alignment: Alignment.topCenter,
                                children: [...previous, ?current],
                              ),
                              child: body,
                            ),
                          ],
                        ),
                      ),
                    );
                  },
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _SearchField extends StatelessWidget {
  const _SearchField({required this.controller, required this.focusNode});

  final TextEditingController controller;
  final FocusNode focusNode;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final tokens = context.followTokens;
    final style = Theme.of(context).textTheme.titleMedium?.copyWith(
      fontSize: 19,
      fontWeight: FontWeight.w500,
      color: tokens.textPrimary,
    );
    final border = OutlineInputBorder(
      borderRadius: BorderRadius.circular(27),
      borderSide: BorderSide(color: tokens.plankEdge, width: 1.5),
    );
    return ValueListenableBuilder(
      valueListenable: controller,
      builder: (context, value, _) => TextField(
        controller: controller,
        focusNode: focusNode,
        autofocus: true,
        textInputAction: TextInputAction.search,
        style: style,
        decoration: InputDecoration(
          hintText: l10n.get('searchHint'),
          hintStyle: style?.copyWith(color: tokens.textSecondary),
          filled: true,
          fillColor: tokens.surface,
          border: border,
          enabledBorder: border,
          focusedBorder: border,
          constraints: const BoxConstraints(minHeight: 54),
          contentPadding: const EdgeInsets.symmetric(vertical: 13),
          prefixIcon: Padding(
            padding: const EdgeInsets.only(left: 18, right: 12),
            child: Icon(
              Icons.search_rounded,
              size: 24,
              color: tokens.textSecondary,
            ),
          ),
          prefixIconConstraints: const BoxConstraints(),
          suffixIcon: value.text.isEmpty
              ? null
              : Padding(
                  padding: const EdgeInsets.only(right: 4),
                  child: IconButton(
                    tooltip: l10n.get('clearSearch'),
                    color: tokens.textPrimary,
                    icon: const Icon(Icons.close_rounded),
                    onPressed: () {
                      controller.clear();
                      focusNode.requestFocus();
                    },
                  ),
                ),
        ),
      ),
    );
  }
}

/// The front board of the crate, which says how many songs stand up in it.
class _CrateFront extends StatelessWidget {
  const _CrateFront({
    required this.tally,
    required this.announce,
    required this.onRetry,
  });

  final String tally;
  final bool announce;
  final VoidCallback? onRetry;

  @override
  Widget build(BuildContext context) {
    final tokens = context.followTokens;
    final style = Theme.of(context).textTheme.titleMedium?.copyWith(
      fontSize: 17,
      fontWeight: FontWeight.w500,
      color: tokens.textPrimary,
    );
    return Container(
      margin: const EdgeInsets.fromLTRB(12, 0, 12, 5),
      constraints: const BoxConstraints(minHeight: 50),
      decoration: BoxDecoration(
        borderRadius: const BorderRadius.vertical(bottom: Radius.circular(6)),
        color: tokens.plank,
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(
              alpha: Theme.of(context).brightness == Brightness.dark
                  ? 0.4
                  : 0.1,
            ),
            offset: const Offset(0, 18),
            blurRadius: 18,
            spreadRadius: -4,
          ),
          BoxShadow(color: tokens.plankLip, offset: const Offset(0, 5)),
        ],
      ),
      foregroundDecoration: BoxDecoration(
        border: Border(top: BorderSide(color: tokens.plankEdge, width: 1.5)),
      ),
      padding: const EdgeInsets.only(left: 14, right: 4),
      child: Row(
        children: [
          Expanded(
            child: Semantics(
              container: true,
              liveRegion: announce,
              child: Text(tally, style: style),
            ),
          ),
          if (onRetry != null)
            TextButton(
              style: TextButton.styleFrom(
                foregroundColor: tokens.textPrimary,
                textStyle: style?.copyWith(
                  decoration: TextDecoration.underline,
                ),
              ),
              onPressed: onRetry,
              child: Text(AppLocalizations.of(context).get('retry')),
            ),
        ],
      ),
    );
  }
}

class _Message extends StatelessWidget {
  const _Message({
    super.key,
    required this.title,
    required this.text,
    this.onRetry,
    this.busy = false,
  });

  final String title;
  final String text;
  final VoidCallback? onRetry;
  final bool busy;

  @override
  Widget build(BuildContext context) {
    final textTheme = Theme.of(context).textTheme;
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.fromLTRB(
        recordShelfPadding,
        24,
        recordShelfPadding,
        24,
      ),
      child: Column(
        children: [
          Text(
            title,
            textAlign: TextAlign.center,
            style: textTheme.headlineMedium?.copyWith(
              fontSize: 28,
              height: 34 / 28,
              fontWeight: FontWeight.w500,
            ),
          ),
          const SizedBox(height: 6),
          Text(
            text,
            textAlign: TextAlign.center,
            style: textTheme.bodyLarge?.copyWith(
              fontSize: 18,
              height: 26 / 18,
              color: context.followTokens.textSecondary,
            ),
          ),
          if (onRetry != null) ...[
            const SizedBox(height: 24),
            OutlinedPill(
              label: AppLocalizations.of(context).get('retry'),
              icon: Icons.refresh_rounded,
              busy: busy,
              onPressed: onRetry,
            ),
          ],
        ],
      ),
    );
  }
}

/// The record that is out of the crate. A tap plays it, a long press opens
/// its options.
class _PulledRecord extends ConsumerWidget {
  const _PulledRecord({
    super.key,
    required this.track,
    required this.query,
    required this.compact,
    required this.onPlay,
    required this.onOptions,
  });

  final Track track;
  final String query;
  final bool compact;
  final VoidCallback onPlay;
  final VoidCallback onOptions;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    final tokens = context.followTokens;
    final textTheme = Theme.of(context).textTheme;
    final artist = track.artist?.name ?? l10n.get('unknownArtist');
    final duration = formatDurationFromSeconds(track.durationSeconds);
    // A file that is gone from the server plays only from a download.
    final playable =
        track.missingSince == null ||
        track.isDownloaded ||
        (ref.watch(isTrackDownloadedProvider(track.id)).value ?? false);
    final colors =
        ref.watch(spineColorsProvider(track.coverUrl)).value ??
        fallbackSpineColors(track);
    final secondary = textTheme.bodyLarge?.copyWith(
      fontSize: 17,
      height: 24 / 17,
      color: tokens.textSecondary,
    );

    final words = Row(
      children: [
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              _MarkedText(
                track.title,
                query: query,
                style: textTheme.headlineMedium?.copyWith(
                  fontSize: compact ? 21 : 29,
                  height: compact ? 27 / 21 : 36 / 29,
                  fontWeight: FontWeight.w500,
                ),
              ),
              Row(
                children: [
                  Flexible(
                    child: _MarkedText(artist, query: query, style: secondary),
                  ),
                  const SizedBox(width: 12),
                  Text(
                    duration,
                    style: secondary?.copyWith(
                      fontFeatures: const [FontFeature.tabularFigures()],
                    ),
                  ),
                ],
              ),
            ],
          ),
        ),
        const SizedBox(width: 16),
        Container(
          width: compact ? 48 : 60,
          height: compact ? 48 : 60,
          decoration: BoxDecoration(
            shape: BoxShape.circle,
            color: tokens.brandPrimary,
          ),
          child: Icon(
            Icons.play_arrow_rounded,
            size: compact ? 30 : 36,
            color: tokens.onBrandPrimary,
          ),
        ),
      ],
    );

    return Semantics(
      container: true,
      button: true,
      enabled: playable,
      label: [
        l10n.format('playNamed', {'title': track.title}),
        artist,
        duration,
      ].join(', '),
      excludeSemantics: true,
      onTap: playable ? onPlay : null,
      onLongPress: onOptions,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: playable ? onPlay : null,
        onLongPress: onOptions,
        child: Opacity(
          opacity: playable ? 1 : 0.45,
          child: compact
              ? Padding(
                  padding: const EdgeInsets.fromLTRB(
                    recordShelfPadding,
                    14,
                    recordShelfPadding,
                    0,
                  ),
                  child: Row(
                    children: [
                      SleeveCover(
                        title: '',
                        coverUrl: track.coverUrl,
                        colors: colors,
                        size: 60,
                      ),
                      const SizedBox(width: 14),
                      Expanded(child: words),
                    ],
                  ),
                )
              : Column(
                  children: [
                    const SizedBox(height: 27),
                    AlbumStage(
                      key: ValueKey(track.id),
                      title: track.title,
                      coverUrl: track.coverUrl,
                      colors: colors,
                      current: true,
                      spinning: true,
                      sleeveSize: 216,
                      recordSize: 208,
                      recordOffset: 120,
                      coverOnLabel: true,
                    ),
                    Padding(
                      padding: const EdgeInsets.fromLTRB(
                        recordShelfPadding,
                        18,
                        recordShelfPadding,
                        0,
                      ),
                      child: words,
                    ),
                  ],
                ),
        ),
      ),
    );
  }
}

/// One line of text with the part that matches [query] in the accent colour.
class _MarkedText extends StatelessWidget {
  const _MarkedText(this.text, {required this.query, required this.style});

  final String text;
  final String query;
  final TextStyle? style;

  @override
  Widget build(BuildContext context) {
    final match = _matchIn(text, query);
    return Text.rich(
      TextSpan(
        children: match == null
            ? [TextSpan(text: text)]
            : [
                TextSpan(text: text.substring(0, match.start)),
                TextSpan(
                  text: text.substring(match.start, match.end),
                  style: TextStyle(color: context.followTokens.brandPrimary),
                ),
                TextSpan(text: text.substring(match.end)),
              ],
      ),
      maxLines: 1,
      overflow: TextOverflow.ellipsis,
      style: style,
    );
  }
}
