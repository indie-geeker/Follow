import 'dart:math' as math;

import 'package:auto_route/auto_route.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:follow/core/l10n/l10n.dart';
import 'package:follow/core/theme/follow_theme_tokens.dart';
import 'package:follow/data/providers/audio_provider.dart';
import 'package:follow/data/providers/lyrics_provider.dart';
import 'package:follow/data/providers/track_provider.dart';
import 'package:follow/features/player/lyrics_overlay.dart';
import 'package:follow/features/search/providers/search_provider.dart';
import 'package:follow/router/app_router.dart';
import 'package:follow/router/mobile_navigation.dart';
import 'package:follow/shared/widgets/desktop_player_bar.dart';
import 'package:follow/shared/widgets/loading/app_content_skeleton.dart';
import 'package:follow/shared/widgets/mini_player.dart';
import 'package:follow/shared/widgets/smart_track_tile.dart';
import 'package:follow/shared/widgets/states/app_state_kind.dart';
import 'package:follow/shared/widgets/states/app_state_view.dart';
import 'package:follow/shared/widgets/surfaces/aurora_background.dart';
import 'package:follow/shared/widgets/surfaces/glass_panel.dart';

@RoutePage()
class SearchPage extends ConsumerStatefulWidget {
  const SearchPage({super.key});

  @override
  ConsumerState<SearchPage> createState() => _SearchPageState();
}

class _SearchPageState extends ConsumerState<SearchPage> {
  final _searchController = TextEditingController();
  final _focusNode = FocusNode();

  @override
  void initState() {
    super.initState();
    final initialQuery = ref.read(searchQueryProvider);
    if (initialQuery.isNotEmpty) {
      _searchController.text = initialQuery;
    }
  }

  @override
  void dispose() {
    _searchController.dispose();
    _focusNode.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final theme = Theme.of(context);
    final query = ref.watch(searchQueryProvider);
    final trimmedQuery = query.trim();
    final currentTrack = ref.watch(currentTrackProvider);
    final isDesktop = usesDesktopNavigation(MediaQuery.sizeOf(context).width);
    final showDesktopLyrics =
        isDesktop && ref.watch(lyricsOverlayVisibleProvider);

    // Sync external query resets without interfering with active IME composition.
    ref.listen<String>(searchQueryProvider, (previous, next) {
      if (_searchController.value.composing.isValid) return;
      if (_searchController.text == next) return;
      _searchController.value = TextEditingValue(
        text: next,
        selection: TextSelection.collapsed(offset: next.length),
      );
    });

    return PopScope(
      onPopInvokedWithResult: (didPop, _) {
        if (didPop) _focusNode.unfocus();
      },
      child: Scaffold(
        backgroundColor: context.followTokens.background,
        extendBodyBehindAppBar: true,
        // The keyboard slides over a fixed layout; only scroll padding reacts to
        // it, so neither the background nor the header moves while it animates.
        resizeToAvoidBottomInset: false,
        bottomNavigationBar: currentTrack == null
            ? null
            : isDesktop
            ? DesktopPlayerBar(currentTrack: currentTrack)
            : SafeArea(
                top: false,
                maintainBottomViewPadding: true,
                child: MiniPlayer(
                  onTap: () => context.router.push(const PlayerRoute()),
                ),
              ),
        body: Stack(
          children: [
            AuroraBackground(
              child: SafeArea(
                bottom: false,
                child: Column(
                  children: [
                    // Header with search bar
                    Padding(
                      padding: const EdgeInsets.fromLTRB(20, 16, 20, 20),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Row(
                            children: [
                              BackButton(
                                onPressed: () => context.router.maybePop(),
                              ),
                              const SizedBox(width: 8),
                              Text(
                                l10n.search,
                                style: theme.textTheme.headlineMedium?.copyWith(
                                  fontWeight: FontWeight.bold,
                                  color: context.followTokens.textPrimary,
                                ),
                              ),
                            ],
                          ),
                          const SizedBox(height: 16),

                          // Glassmorphism search bar
                          GlassPanel(
                            tier: GlassTier.standard,
                            borderRadius: BorderRadius.circular(
                              context.followTokens.radiusCard,
                            ),
                            child: ValueListenableBuilder<TextEditingValue>(
                              valueListenable: _searchController,
                              builder: (context, textValue, _) {
                                return TextField(
                                  controller: _searchController,
                                  focusNode: _focusNode,
                                  autofocus: true,
                                  textInputAction: TextInputAction.search,
                                  onTapOutside: (_) => _focusNode.unfocus(),
                                  style: TextStyle(
                                    color: context.followTokens.textPrimary,
                                    fontSize: 16,
                                  ),
                                  decoration: InputDecoration(
                                    hintText: l10n.get('searchSongsHint'),
                                    hintStyle: TextStyle(
                                      color: context.followTokens.textSecondary,
                                    ),
                                    prefixIcon: Container(
                                      padding: const EdgeInsets.all(12),
                                      child: Container(
                                        padding: const EdgeInsets.all(8),
                                        decoration: BoxDecoration(
                                          gradient: LinearGradient(
                                            colors: [
                                              context.followTokens.brandPrimary,
                                              context
                                                  .followTokens
                                                  .brandSecondary,
                                            ],
                                          ),
                                          borderRadius: BorderRadius.circular(
                                            8,
                                          ),
                                        ),
                                        child: Icon(
                                          Icons.search_rounded,
                                          color: context
                                              .followTokens
                                              .onBrandPrimary,
                                          size: 18,
                                        ),
                                      ),
                                    ),
                                    suffixIcon: textValue.text.isNotEmpty
                                        ? IconButton(
                                            icon: Icon(
                                              Icons.clear_rounded,
                                              color: context
                                                  .followTokens
                                                  .textSecondary,
                                            ),
                                            onPressed: () {
                                              _searchController.clear();
                                              ref
                                                  .read(
                                                    searchQueryProvider
                                                        .notifier,
                                                  )
                                                  .clear();
                                            },
                                          )
                                        : null,
                                    filled: false,
                                    border: InputBorder.none,
                                    enabledBorder: InputBorder.none,
                                    focusedBorder: InputBorder.none,
                                    contentPadding: const EdgeInsets.symmetric(
                                      horizontal: 16,
                                      vertical: 16,
                                    ),
                                  ),
                                  onChanged: (value) {
                                    ref
                                        .read(searchQueryProvider.notifier)
                                        .setQuery(value);
                                  },
                                  onSubmitted: (value) {
                                    ref
                                        .read(searchQueryProvider.notifier)
                                        .setQuery(value.trim());
                                  },
                                );
                              },
                            ),
                          ),
                        ],
                      ),
                    ),

                    // Results
                    Expanded(
                      child: trimmedQuery.isEmpty
                          ? _buildState(
                              (size) => AppStateView(
                                kind: AppStateKind.noResults,
                                title: l10n.get('searchSongs'),
                                description: l10n.get('searchSongsDesc'),
                                illustrationSize: size,
                              ),
                            )
                          : _buildSearchResults(
                              context,
                              ref,
                              l10n,
                              trimmedQuery,
                            ),
                    ),
                  ],
                ),
              ),
            ),
            if (showDesktopLyrics)
              LyricsOverlay(
                onClose: () =>
                    ref.read(lyricsOverlayVisibleProvider.notifier).hide(),
              ),
          ],
        ),
      ),
    );
  }

  /// Top-aligned while the page is compact so the illustration never jumps
  /// when the keyboard opens or closes.
  Widget _buildState(AppStateView Function(double? illustrationSize) state) {
    if (usesDesktopNavigation(MediaQuery.sizeOf(context).width)) {
      return state(null);
    }
    return SingleChildScrollView(
      keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
      padding: EdgeInsets.only(bottom: _bottomInset),
      child: state(120),
    );
  }

  double get _bottomInset =>
      math.max(
        MediaQuery.viewInsetsOf(context).bottom,
        MediaQuery.viewPaddingOf(context).bottom,
      ) +
      24;

  Widget _buildSearchResults(
    BuildContext context,
    WidgetRef ref,
    AppLocalizations l10n,
    String query,
  ) {
    final resultsAsync = ref.watch(searchTracksProvider(query));
    return resultsAsync.when(
      data: (tracks) {
        if (tracks.isEmpty) {
          return _buildState(
            (size) => AppStateView(
              illustrationSize: size,
              kind: AppStateKind.noResults,
              title: l10n.get('noResults'),
              description: l10n.format('noResultsForQuery', {'query': query}),
              actionLabel: l10n.get('clearFilter'),
              onAction: () {
                _searchController.clear();
                ref.read(searchQueryProvider.notifier).clear();
              },
            ),
          );
        }

        final notifier = ref.read(searchTracksProvider(query).notifier);
        final hasMore = notifier.hasMore;
        final hasLoadMoreError = notifier.hasLoadMoreError;
        return NotificationListener<ScrollNotification>(
          onNotification: (notification) {
            if (notification.metrics.axis == Axis.vertical &&
                notification.metrics.extentAfter < 400 &&
                hasMore &&
                !hasLoadMoreError) {
              notifier.loadMore();
            }
            return false;
          },
          child: ListView.builder(
            keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
            padding: EdgeInsets.only(bottom: _bottomInset),
            itemCount: tracks.length + (hasMore ? 1 : 0),
            itemBuilder: (context, index) {
              if (index == tracks.length) {
                if (hasLoadMoreError) {
                  return Padding(
                    padding: const EdgeInsets.symmetric(vertical: 16),
                    child: Center(
                      child: TextButton.icon(
                        onPressed: () => notifier.loadMore(retry: true),
                        icon: const Icon(Icons.refresh, size: 18),
                        label: Text(l10n.get('retry')),
                      ),
                    ),
                  );
                }
                return const Padding(
                  padding: EdgeInsets.symmetric(vertical: 20),
                  child: Center(
                    child: CircularProgressIndicator(strokeWidth: 2),
                  ),
                );
              }
              final track = tracks[index];
              return SmartTrackTile(track: track, playlist: tracks);
            },
          ),
        );
      },
      loading: () => const Padding(
        padding: EdgeInsets.all(16),
        child: AppContentSkeleton(itemCount: 5),
      ),
      error: (e, _) => _buildState(
        (size) => AppStateView(
          illustrationSize: size,
          kind: AppStateKind.failure,
          title: l10n.get('searchFailed'),
          description: l10n.get('searchFailedDesc'),
          actionLabel: l10n.get('retry'),
          onAction: () => ref.invalidate(searchTracksProvider(query)),
        ),
      ),
    );
  }
}
