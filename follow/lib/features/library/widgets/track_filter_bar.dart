import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:follow/core/l10n/l10n.dart';
import 'package:follow/core/theme/follow_theme_tokens.dart';
import 'package:follow/data/models/track_filter.dart';
import 'package:follow/data/providers/track_filter_provider.dart';
import 'package:follow/data/providers/track_provider.dart';
import 'package:follow/shared/widgets/surfaces/app_sheet.dart';

/// Sorting and filters of the track library. Takes no space on servers that
/// cannot filter.
class TrackFilterBar extends ConsumerWidget {
  const TrackFilterBar({super.key, this.inset = 16});

  /// Space at both sides of the row.
  final double inset;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    if (!(ref.watch(trackFiltersSupportedProvider).value ?? false)) {
      return const SizedBox.shrink();
    }
    final l10n = AppLocalizations.of(context);
    final filter = ref.watch(trackFilterProvider);
    final notifier = ref.read(trackFilterProvider.notifier);
    final tags = ref.watch(trackTagsProvider).value ?? const <TrackTag>[];

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        SingleChildScrollView(
          scrollDirection: Axis.horizontal,
          padding: EdgeInsets.symmetric(horizontal: inset),
          child: Row(
            spacing: 8,
            children: [
              ActionChip(
                avatar: const Icon(Icons.swap_vert_rounded),
                label: Text(_sortLabel(l10n, filter.sort)),
                tooltip: l10n.get('sortBy'),
                onPressed: () => _chooseSort(context, ref),
              ),
              FilterChip(
                label: Text(l10n.get('favorites')),
                selected: filter.favoritesOnly,
                onSelected: (_) => notifier.toggleFavorites(),
              ),
              FilterChip(
                label: Text(l10n.get('filterLossless')),
                selected: filter.losslessOnly,
                onSelected: (_) => notifier.toggleLossless(),
              ),
              // A chosen tag keeps the chip even if the tag list is gone.
              if (tags.isNotEmpty || filter.tagIds.isNotEmpty)
                FilterChip(
                  label: Text(
                    filter.tagIds.isEmpty
                        ? l10n.get('filterTags')
                        : l10n.format('filterTagsCount', {
                            'count': '${filter.tagIds.length}',
                          }),
                  ),
                  selected: filter.tagIds.isNotEmpty,
                  onSelected: (_) => _chooseTags(context, ref, tags),
                ),
            ],
          ),
        ),
        if (filter.hidesTracks) _FilterSummary(inset: inset),
        const SizedBox(height: 8),
      ],
    );
  }

  Future<void> _chooseSort(BuildContext context, WidgetRef ref) async {
    final current = ref.read(trackFilterProvider).sort;
    final notifier = ref.read(trackFilterProvider.notifier);
    final chosen = await showAppSheet<TrackSort>(
      context,
      builder: (context) {
        final l10n = AppLocalizations.of(context);
        return AppSheet(
          title: l10n.get('sortBy'),
          children: [
            for (final sort in TrackSort.values)
              AppSheetOption(
                icon: switch (sort) {
                  TrackSort.recent => Icons.schedule_rounded,
                  TrackSort.title => Icons.sort_by_alpha_rounded,
                  TrackSort.artist => Icons.person_rounded,
                },
                title: _sortLabel(l10n, sort),
                selected: sort == current,
                onTap: () => Navigator.of(context).pop(sort),
              ),
          ],
        );
      },
    );
    if (chosen != null) notifier.setSort(chosen);
  }

  Future<void> _chooseTags(
    BuildContext context,
    WidgetRef ref,
    List<TrackTag> tags,
  ) async {
    final current = ref.read(trackFilterProvider).tagIds;
    final notifier = ref.read(trackFilterProvider.notifier);
    final chosen = await showAppSheet<Set<String>>(
      context,
      builder: (context) => _TagSheet(tags: tags, initial: current),
    );
    if (chosen != null) notifier.setTags(chosen);
  }
}

String _sortLabel(AppLocalizations l10n, TrackSort sort) =>
    l10n.get(switch (sort) {
      TrackSort.recent => 'sortRecent',
      TrackSort.title => 'sortTitle',
      TrackSort.artist => 'sortArtist',
    });

class _FilterSummary extends ConsumerWidget {
  const _FilterSummary({required this.inset});

  final double inset;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    final tracks = ref.watch(tracksProvider);
    final count = tracks.isLoading || tracks.hasError
        ? null
        : ref.read(tracksProvider.notifier).totalCount;

    return Padding(
      padding: EdgeInsets.only(left: inset + 4, right: inset - 8),
      child: Row(
        children: [
          Expanded(
            child: Semantics(
              container: true,
              child: Text(
                count == null
                    ? ''
                    : l10n.format('trackCountSongs', {'count': '$count'}),
                style: Theme.of(context).textTheme.bodySmall?.copyWith(
                  color: context.followTokens.textSecondary,
                ),
              ),
            ),
          ),
          TextButton(
            onPressed: ref.read(trackFilterProvider.notifier).clearFilters,
            child: Text(l10n.get('clearFilter')),
          ),
        ],
      ),
    );
  }
}

/// Collects the choice and applies it once, so each tap does not reload the list.
class _TagSheet extends StatefulWidget {
  const _TagSheet({required this.tags, required this.initial});

  final List<TrackTag> tags;
  final Set<String> initial;

  @override
  State<_TagSheet> createState() => _TagSheetState();
}

class _TagSheetState extends State<_TagSheet> {
  // Tags that no longer exist could never be unticked here, so drop them.
  late final Set<String> _chosen = {
    for (final tag in widget.tags)
      if (widget.initial.contains(tag.id)) tag.id,
  };

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final textTheme = Theme.of(context).textTheme;
    final groups = <String, List<TrackTag>>{};
    for (final tag in widget.tags) {
      groups.putIfAbsent(tag.category?.trim() ?? '', () => []).add(tag);
    }

    return AppSheet(
      title: l10n.get('filterTags'),
      subtitle: l10n.get('filterTagsDesc'),
      children: [
        for (final MapEntry(key: category, value: tags) in groups.entries)
          Padding(
            padding: const EdgeInsets.fromLTRB(12, 0, 12, 12),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                if (category.isNotEmpty || groups.length > 1)
                  Text(
                    category.isEmpty ? l10n.get('otherTags') : category,
                    style: textTheme.titleSmall,
                  ),
                Wrap(
                  spacing: 8,
                  children: [
                    for (final tag in tags)
                      FilterChip(
                        label: Text('${tag.name} (${tag.trackCount})'),
                        selected: _chosen.contains(tag.id),
                        onSelected: (selected) => setState(
                          () => selected
                              ? _chosen.add(tag.id)
                              : _chosen.remove(tag.id),
                        ),
                      ),
                  ],
                ),
              ],
            ),
          ),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 12),
          child: FilledButton(
            onPressed: () => Navigator.of(context).pop(_chosen),
            child: Text(l10n.get('applyFilter')),
          ),
        ),
      ],
    );
  }
}
