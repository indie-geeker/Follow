import 'package:auto_route/auto_route.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:follow/core/l10n/l10n.dart';
import 'package:follow/core/theme/follow_theme_tokens.dart';
import 'package:follow/features/search/providers/search_provider.dart';
import 'package:follow/router/app_router.dart';
import 'package:follow/shared/widgets/track_tile.dart';
import 'package:follow/data/providers/audio_provider.dart';
import 'package:follow/router/player_navigation.dart';
import 'package:follow/shared/widgets/surfaces/glass_panel.dart';

class LibrarySearchBox extends ConsumerStatefulWidget {
  const LibrarySearchBox({super.key});

  @override
  ConsumerState<LibrarySearchBox> createState() => _LibrarySearchBoxState();
}

class _LibrarySearchBoxState extends ConsumerState<LibrarySearchBox> {
  final TextEditingController _controller = TextEditingController();
  final LayerLink _layerLink = LayerLink();
  final FocusNode _focusNode = FocusNode();
  final Object _tapRegionGroupId = Object();
  OverlayEntry? _overlayEntry;

  @override
  void initState() {
    super.initState();
    _focusNode.addListener(_onFocusChanged);
  }

  void _onFocusChanged() {
    if (!_focusNode.hasFocus) {
      _removeOverlay();
    }
  }

  @override
  void dispose() {
    _focusNode.removeListener(_onFocusChanged);
    _controller.dispose();
    _focusNode.dispose();
    _removeOverlay();
    super.dispose();
  }

  void _showOverlay() {
    if (_overlayEntry != null) return;

    _overlayEntry = _createOverlayEntry();
    Overlay.of(context).insert(_overlayEntry!);
  }

  void _removeOverlay() {
    final entry = _overlayEntry;
    _overlayEntry = null;
    entry?.remove();
    entry?.dispose();
  }

  void _openFullSearch(String rawQuery) {
    final trimmed = rawQuery.trim();
    if (trimmed.isEmpty) return;
    ref.read(searchQueryProvider.notifier).setQuery(trimmed);
    _focusNode.unfocus();
    _removeOverlay();
    context.router.root.push(const SearchRoute());
  }

  OverlayEntry _createOverlayEntry() {
    return OverlayEntry(
      builder: (overlayContext) {
        return Positioned(
          width: 300, // Fixed width for the popup
          child: CompositedTransformFollower(
            link: _layerLink,
            showWhenUnlinked: false,
            offset: const Offset(0, 52), // Position below the search box
            child: TapRegion(
              groupId: _tapRegionGroupId,
              child: Material(
                elevation: 8,
                borderRadius: BorderRadius.circular(12),
                color: Colors.transparent,
                child: _SearchResultsPopup(
                  query: _controller.text,
                  onClose: () {
                    _focusNode.unfocus();
                    _removeOverlay();
                  },
                  onViewAll: () => _openFullSearch(_controller.text),
                ),
              ),
            ),
          ),
        );
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final theme = Theme.of(context);
    final isDark = theme.brightness == Brightness.dark;

    return TapRegion(
      groupId: _tapRegionGroupId,
      onTapOutside: (_) {
        if (_focusNode.hasFocus || _overlayEntry != null) {
          _focusNode.unfocus();
          _removeOverlay();
        }
      },
      child: CompositedTransformTarget(
        link: _layerLink,
        child: SizedBox(
          width: 300,
          height: context.followTokens.minimumTapTarget,
          child: GlassPanel(
            tier: GlassTier.standard,
            borderRadius: BorderRadius.circular(
              context.followTokens.radiusInput,
            ),
            child: TextField(
              textAlignVertical: TextAlignVertical.center,
              controller: _controller,
              focusNode: _focusNode,
              style: TextStyle(
                color: isDark ? Colors.white : theme.colorScheme.onSurface,
                fontSize: 14,
              ),
              decoration: InputDecoration(
                hintText: l10n.get('searchLibraryHint'),
                hintStyle: TextStyle(
                  color: isDark
                      ? Colors.white.withValues(alpha: 0.5)
                      : theme.colorScheme.onSurfaceVariant,
                  fontSize: 13,
                ),
                prefixIcon: Icon(
                  Icons.search,
                  size: 20,
                  color: isDark
                      ? Colors.white.withValues(alpha: 0.5)
                      : theme.colorScheme.onSurfaceVariant,
                ),
                suffixIcon: _controller.text.isNotEmpty
                    ? IconButton(
                        icon: Icon(
                          Icons.clear,
                          size: 16,
                          color: isDark
                              ? Colors.white.withValues(alpha: 0.5)
                              : theme.colorScheme.onSurfaceVariant,
                        ),
                        padding: EdgeInsets.zero,
                        constraints: const BoxConstraints(),
                        onPressed: () {
                          _controller.clear();
                          _removeOverlay();
                          setState(() {});
                        },
                      )
                    : null,
                contentPadding: const EdgeInsets.symmetric(
                  vertical: 0,
                  horizontal: 8,
                ),
                border: InputBorder.none,
                isDense: true,
              ),
              onChanged: (value) {
                setState(() {}); // Rebuild to show/hide suffix icon
                if (value.isNotEmpty) {
                  _showOverlay();
                  _overlayEntry?.markNeedsBuild();
                } else {
                  _removeOverlay();
                }
              },
              onSubmitted: _openFullSearch,
              onTap: () {
                if (_controller.text.isNotEmpty) {
                  _showOverlay();
                }
              },
            ),
          ),
        ),
      ),
    );
  }
}

class _SearchResultsPopup extends ConsumerWidget {
  final String query;
  final VoidCallback onClose;
  final VoidCallback onViewAll;

  const _SearchResultsPopup({
    required this.query,
    required this.onClose,
    required this.onViewAll,
  });

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    final theme = Theme.of(context);
    final isDark = theme.brightness == Brightness.dark;
    final resultsAsync = ref.watch(popupSearchTracksProvider(query));
    final currentTrack = ref.watch(currentTrackProvider);

    return Container(
      constraints: const BoxConstraints(maxHeight: 400),
      decoration: BoxDecoration(
        color: isDark
            ? context.followTokens.surface
            : theme.colorScheme.surface,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(
          color: isDark
              ? context.followTokens.glassStandard.border
              : theme.colorScheme.outlineVariant,
        ),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(alpha: 0.2),
            blurRadius: 16,
            offset: const Offset(0, 4),
          ),
        ],
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          resultsAsync.when(
            data: (tracks) {
              if (tracks.isEmpty) {
                return Padding(
                  padding: const EdgeInsets.all(16),
                  child: Text(
                    l10n.get('noResults'),
                    style: TextStyle(
                      color: isDark
                          ? context.followTokens.textSecondary
                          : theme.colorScheme.onSurfaceVariant,
                    ),
                  ),
                );
              }
              return Flexible(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Flexible(
                      child: ListView.separated(
                        padding: const EdgeInsets.symmetric(vertical: 8),
                        shrinkWrap: true,
                        itemCount: tracks.length,
                        separatorBuilder: (_, __) => Divider(
                          height: 1,
                          color: isDark
                              ? Colors.white.withValues(alpha: 0.05)
                              : theme.colorScheme.outlineVariant.withValues(
                                  alpha: 0.5,
                                ),
                        ),
                        itemBuilder: (context, index) {
                          final track = tracks[index];
                          return TrackTile(
                            track: track,
                            isPlaying: currentTrack?.id == track.id,
                            onTap: () async {
                              final playFuture = playTrackAndOpenPlayer(
                                context,
                                play: () => ref
                                    .read(audioPlayerServiceProvider)
                                    .playAll(tracks, startIndex: index),
                              );
                              onClose();
                              await playFuture;
                            },
                          );
                        },
                      ),
                    ),
                    Divider(
                      height: 1,
                      color: isDark
                          ? Colors.white.withValues(alpha: 0.08)
                          : theme.colorScheme.outlineVariant,
                    ),
                    SizedBox(
                      width: double.infinity,
                      child: TextButton(
                        onPressed: onViewAll,
                        child: Text(l10n.get('viewAllResults')),
                      ),
                    ),
                  ],
                ),
              );
            },
            loading: () => const Padding(
              padding: EdgeInsets.all(16),
              child: Center(child: CircularProgressIndicator(strokeWidth: 2)),
            ),
            error: (e, s) => Padding(
              padding: const EdgeInsets.all(16),
              child: Text(
                l10n.get('searchFailed'),
                style: TextStyle(color: theme.colorScheme.error),
              ),
            ),
          ),
        ],
      ),
    );
  }
}
