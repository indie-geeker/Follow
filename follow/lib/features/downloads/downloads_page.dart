import 'package:auto_route/auto_route.dart';
import 'package:flutter/material.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:background_downloader/background_downloader.dart';
import 'package:cached_network_image/cached_network_image.dart';
import 'package:follow/core/l10n/l10n.dart';
import 'package:follow/core/network/media_url.dart';
import 'package:follow/core/platform/platform_capabilities.dart';
import 'package:follow/core/theme/follow_theme_tokens.dart';
import 'package:follow/data/models/track.dart';
import 'package:follow/data/providers/audio_provider.dart';
import 'package:follow/data/providers/download_provider.dart';
import 'package:follow/shared/widgets/default_cover.dart';
import 'package:follow/shared/widgets/download_action_button.dart';
import 'package:follow/shared/widgets/play_all_tile.dart';
import 'package:follow/router/player_navigation.dart';
import 'package:follow/shared/widgets/loading/app_content_skeleton.dart';
import 'package:follow/shared/widgets/section_header.dart';
import 'package:follow/shared/widgets/states/app_state_kind.dart';
import 'package:follow/shared/widgets/states/app_state_view.dart';
import 'package:follow/shared/widgets/surfaces/aurora_background.dart';
import 'package:follow/shared/widgets/surfaces/glass_panel.dart';

@RoutePage()
class DownloadsPage extends ConsumerWidget {
  const DownloadsPage({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    final theme = Theme.of(context);
    final isDark = theme.brightness == Brightness.dark;
    final downloadedTracksAsync = ref.watch(downloadedTracksProvider);
    final canBrowseDownloadFolder =
        !kIsWeb && supportsNativeFolderBrowsing(defaultTargetPlatform);

    return DefaultTabController(
      length: 2,
      child: Scaffold(
        backgroundColor: Colors.transparent,
        extendBodyBehindAppBar: true,
        body: AuroraBackground(
          child: SafeArea(
            child: Column(
              children: [
                // Header
                Padding(
                  padding: const EdgeInsets.fromLTRB(20, 16, 20, 16),
                  child: Row(
                    children: [
                      Expanded(
                        child: SectionHeader(
                          title: l10n.downloads,
                          padding: EdgeInsets.zero,
                        ),
                      ),
                      IconButton(
                        tooltip: l10n.get('refresh'),
                        style: IconButton.styleFrom(
                          minimumSize: const Size(48, 48),
                          backgroundColor: isDark
                              ? context.followTokens.surface
                              : theme.colorScheme.surfaceContainerHighest,
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(12),
                            side: isDark
                                ? BorderSide(
                                    color: context
                                        .followTokens
                                        .glassStandard
                                        .border,
                                  )
                                : BorderSide.none,
                          ),
                        ),
                        onPressed: () => ref
                            .read(downloadedTracksProvider.notifier)
                            .refresh(),
                        icon: Icon(
                          Icons.refresh_rounded,
                          size: 22,
                          color: isDark
                              ? context.followTokens.brandPrimary
                              : theme.colorScheme.primary,
                        ),
                      ),
                      if (canBrowseDownloadFolder) ...[
                        const SizedBox(width: 8),
                        IconButton(
                          tooltip: l10n.get('openDownloadFolder'),
                          style: IconButton.styleFrom(
                            minimumSize: const Size(48, 48),
                            backgroundColor: isDark
                                ? context.followTokens.surface
                                : theme.colorScheme.surfaceContainerHighest,
                            shape: RoundedRectangleBorder(
                              borderRadius: BorderRadius.circular(12),
                              side: isDark
                                  ? BorderSide(
                                      color: context
                                          .followTokens
                                          .glassStandard
                                          .border,
                                    )
                                  : BorderSide.none,
                            ),
                          ),
                          onPressed: () async {
                            try {
                              final opened = await ref
                                  .read(downloadPathProvider.notifier)
                                  .openDownloadFolder();
                              if (opened || !context.mounted) return;
                              ScaffoldMessenger.of(context).showSnackBar(
                                SnackBar(
                                  content: Text(
                                    l10n.get('cannotOpenDownloadFolder'),
                                  ),
                                ),
                              );
                            } catch (_) {
                              if (!context.mounted) return;
                              ScaffoldMessenger.of(context).showSnackBar(
                                SnackBar(
                                  content: Text(
                                    l10n.get('cannotOpenDownloadFolder'),
                                  ),
                                ),
                              );
                            }
                          },
                          icon: Icon(
                            Icons.folder_open_rounded,
                            size: 22,
                            color: isDark
                                ? context.followTokens.brandPrimary
                                : theme.colorScheme.primary,
                          ),
                        ),
                      ],
                    ],
                  ),
                ),

                // Tab bar
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 16),
                  child: GlassPanel(
                    tier: GlassTier.standard,
                    borderRadius: BorderRadius.circular(
                      context.followTokens.radiusInput,
                    ),
                    child: TabBar(
                      labelPadding: EdgeInsets.zero,
                      indicatorSize: TabBarIndicatorSize.tab,
                      dividerColor: Colors.transparent,
                      indicator: BoxDecoration(
                        gradient: LinearGradient(
                          colors: [
                            context.followTokens.brandPrimary,
                            context.followTokens.brandSecondary,
                          ],
                        ),
                        borderRadius: BorderRadius.circular(10),
                      ),
                      labelColor: context.followTokens.onBrandPrimary,
                      unselectedLabelColor: isDark
                          ? context.followTokens.textSecondary
                          : theme.colorScheme.onSurfaceVariant,
                      labelStyle: const TextStyle(
                        fontSize: 14,
                        fontWeight: FontWeight.w600,
                      ),
                      tabs: [
                        Tab(text: l10n.get('downloading')),
                        Tab(text: l10n.get('downloaded')),
                      ],
                    ),
                  ),
                ),

                const SizedBox(height: 16),

                // Tab content
                Expanded(
                  child: TabBarView(
                    children: [
                      _DownloadingTab(isDark: isDark),
                      _DownloadedTab(
                        tracksAsync: downloadedTracksAsync,
                        isDark: isDark,
                        showRevealActions: canBrowseDownloadFolder,
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _DownloadingTab extends ConsumerWidget {
  final bool isDark;

  const _DownloadingTab({required this.isDark});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final tasks = ref.watch(downloadManagerProvider);
    final activeTasks = tasks.values
        .where(
          (t) =>
              t.status !=
              TaskStatus.complete, // Show failed tasks too for debugging
        )
        .toList();

    if (activeTasks.isEmpty) {
      final l10n = AppLocalizations.of(context);
      return AppStateView(
        kind: AppStateKind.emptyDownloads,
        title: l10n.get('noDownloadTasks'),
        description: l10n.get('noDownloadTasksDesc'),
      );
    }

    return ListView.builder(
      padding: const EdgeInsets.only(bottom: 100),
      itemCount: activeTasks.length,
      itemBuilder: (context, index) {
        final task = activeTasks[index];
        return _DownloadingItem(task: task, isDark: isDark);
      },
    );
  }
}

class _DownloadingItem extends ConsumerWidget {
  final DownloadTaskInfo task;
  final bool isDark;

  const _DownloadingItem({required this.task, required this.isDark});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final theme = Theme.of(context);

    return Container(
      margin: const EdgeInsets.symmetric(horizontal: 16, vertical: 6),
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: isDark
            ? context.followTokens.surface
            : theme.colorScheme.surfaceContainerHighest,
        borderRadius: BorderRadius.circular(16),
        border: isDark
            ? Border.all(color: context.followTokens.glassStandard.border)
            : null,
      ),
      child: Row(
        children: [
          // Progress indicator
          Stack(
            alignment: Alignment.center,
            children: [
              SizedBox(
                width: 48,
                height: 48,
                child: CircularProgressIndicator(
                  value: task.progress >= 0
                      ? task.progress.clamp(0.0, 1.0).toDouble()
                      : null,
                  strokeWidth: 3,
                  backgroundColor: isDark
                      ? context.followTokens.surfaceElevated
                      : theme.colorScheme.surfaceContainerHighest,
                  valueColor: AlwaysStoppedAnimation<Color>(
                    context.followTokens.brandPrimary,
                  ),
                ),
              ),
              Text(
                task.progress >= 0
                    ? '${(task.progress.clamp(0.0, 1.0) * 100).toInt()}%'
                    : '--',
                style: TextStyle(
                  fontSize: 12,
                  fontWeight: FontWeight.w600,
                  color: isDark ? Colors.white : theme.colorScheme.onSurface,
                ),
              ),
            ],
          ),

          const SizedBox(width: 16),

          // Info
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  task.trackTitle,
                  style: TextStyle(
                    fontSize: 15,
                    fontWeight: FontWeight.w600,
                    color: isDark ? Colors.white : theme.colorScheme.onSurface,
                  ),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
                const SizedBox(height: 4),
                Text(
                  _getStatusText(task.status, AppLocalizations.of(context)),
                  style: TextStyle(
                    fontSize: 13,
                    color: isDark
                        ? context.followTokens.textSecondary
                        : theme.colorScheme.onSurfaceVariant,
                  ),
                ),
              ],
            ),
          ),

          // Actions
          Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              if (task.status == TaskStatus.running)
                DownloadActionButton(
                  icon: Icons.pause_rounded,
                  onPressed: () {
                    ref
                        .read(downloadManagerProvider.notifier)
                        .pauseDownload(task.trackId);
                  },
                ),
              if (task.status == TaskStatus.paused)
                DownloadActionButton(
                  icon: Icons.play_arrow_rounded,
                  onPressed: () {
                    ref
                        .read(downloadManagerProvider.notifier)
                        .resumeDownload(task.trackId);
                  },
                ),
              if (task.status == TaskStatus.failed ||
                  task.status == TaskStatus.notFound)
                DownloadActionButton(
                  icon: Icons.refresh_rounded,
                  onPressed: () {
                    ref
                        .read(downloadManagerProvider.notifier)
                        .retryDownload(task.trackId);
                  },
                ),
              const SizedBox(width: 8),
              DownloadActionButton(
                icon: Icons.close_rounded,
                onPressed: () {
                  ref
                      .read(downloadManagerProvider.notifier)
                      .cancelDownload(task.trackId);
                },
                isDestructive: true,
              ),
            ],
          ),
        ],
      ),
    );
  }
}

String _getStatusText(TaskStatus status, AppLocalizations l10n) {
  switch (status) {
    case TaskStatus.enqueued:
      return l10n.get('downloadStatusEnqueued');
    case TaskStatus.running:
      return l10n.get('downloadStatusRunning');
    case TaskStatus.paused:
      return l10n.get('downloadStatusPaused');
    case TaskStatus.complete:
      return l10n.get('downloadStatusComplete');
    case TaskStatus.failed:
      return l10n.get('downloadStatusFailed');
    default:
      return '';
  }
}

class _DownloadedTab extends ConsumerWidget {
  final AsyncValue<List<Track>> tracksAsync;
  final bool isDark;
  final bool showRevealActions;

  const _DownloadedTab({
    required this.tracksAsync,
    required this.isDark,
    required this.showRevealActions,
  });

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    return tracksAsync.when(
      data: (tracks) {
        if (tracks.isEmpty) {
          return RefreshIndicator(
            onRefresh: () =>
                ref.read(downloadedTracksProvider.notifier).refresh(),
            child: LayoutBuilder(
              builder: (context, constraints) => SingleChildScrollView(
                physics: const AlwaysScrollableScrollPhysics(),
                child: ConstrainedBox(
                  constraints: BoxConstraints(minHeight: constraints.maxHeight),
                  child: AppStateView(
                    kind: AppStateKind.emptyDownloads,
                    title: l10n.get('noDownloadedMusic'),
                    description: l10n.get('noDownloadedMusicDesc'),
                  ),
                ),
              ),
            ),
          );
        }
        return RefreshIndicator(
          onRefresh: () =>
              ref.read(downloadedTracksProvider.notifier).refresh(),
          child: ListView.builder(
            physics: const AlwaysScrollableScrollPhysics(),
            padding: const EdgeInsets.only(bottom: 100),
            itemCount: tracks.length + 1,
            itemBuilder: (context, index) {
            if (index == 0) {
              return PlayAllTile(
                count: tracks.length,
                onTap: () async {
                  try {
                    await playTrackAndOpenPlayer(
                      context,
                      play: () =>
                          ref.read(audioPlayerServiceProvider).playAll(tracks),
                    );
                  } catch (_) {
                    if (!context.mounted) return;
                    ScaffoldMessenger.of(context).showSnackBar(
                      SnackBar(
                        content: Text(l10n.get('cannotPlayDownloadedTrack')),
                      ),
                    );
                  }
                },
              );
            }
            final trackIndex = index - 1;
            final track = tracks[trackIndex];
            return DownloadedTrackTile(
              track: track,
              isDark: isDark,
              showRevealAction: showRevealActions,
              onPlay: () async {
                try {
                  await playTrackAndOpenPlayer(
                    context,
                    play: () => ref
                        .read(audioPlayerServiceProvider)
                        .playAll(tracks, startIndex: trackIndex),
                  );
                } catch (_) {
                  if (!context.mounted) return;
                  ScaffoldMessenger.of(context).showSnackBar(
                    SnackBar(
                      content: Text(l10n.get('cannotPlayDownloadedTrack')),
                    ),
                  );
                }
              },
              onReveal: showRevealActions
                  ? () async {
                      try {
                        final revealed = await ref
                            .read(downloadPathProvider.notifier)
                            .revealFileInFinder(track.id);
                        if (revealed || !context.mounted) return;
                        ScaffoldMessenger.of(context).showSnackBar(
                          SnackBar(
                            content: Text(l10n.get('cannotRevealInFolder')),
                          ),
                        );
                      } catch (_) {
                        if (!context.mounted) return;
                        ScaffoldMessenger.of(context).showSnackBar(
                          SnackBar(
                            content: Text(l10n.get('cannotRevealInFolder')),
                          ),
                        );
                      }
                    }
                  : null,
              onDelete: () => _confirmDeleteDownload(context, ref, l10n, track),
            );
          },
          ),
        );
      },
      loading: () => const Padding(
        padding: EdgeInsets.all(16),
        child: AppContentSkeleton(itemCount: 5),
      ),
      error: (e, _) => AppStateView(
        kind: AppStateKind.failure,
        title: l10n.get('downloadsLoadFailed'),
        description: l10n.get('downloadsLoadFailedDesc'),
        actionLabel: l10n.get('retry'),
        onAction: () => ref.read(downloadedTracksProvider.notifier).refresh(),
      ),
    );
  }

  Future<void> _confirmDeleteDownload(
    BuildContext context,
    WidgetRef ref,
    AppLocalizations l10n,
    Track track,
  ) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: Text(l10n.get('deleteDownload')),
        content: Text(
          l10n.format('confirmDeleteDownload', {'title': track.title}),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(false),
            child: Text(l10n.get('cancel')),
          ),
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(true),
            style: TextButton.styleFrom(
              foregroundColor: Theme.of(dialogContext).colorScheme.error,
            ),
            child: Text(l10n.get('delete')),
          ),
        ],
      ),
    );
    if (confirmed != true) return;
    try {
      await ref
          .read(downloadManagerProvider.notifier)
          .deleteDownloadedTrack(track.id);
      if (!context.mounted) return;
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(SnackBar(content: Text(l10n.get('deletedDownloadFile'))));
    } catch (_) {
      if (!context.mounted) return;
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(SnackBar(content: Text(l10n.get('deleteDownloadFailed'))));
    }
  }
}

class DownloadedTrackTile extends ConsumerWidget {
  final Track track;
  final bool isDark;
  final bool showRevealAction;
  final AsyncCallback onPlay;
  final AsyncCallback? onReveal;
  final AsyncCallback? onDelete;

  const DownloadedTrackTile({
    super.key,
    required this.track,
    required this.isDark,
    required this.showRevealAction,
    required this.onPlay,
    this.onReveal,
    this.onDelete,
  });

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    final theme = Theme.of(context);
    final coverUri = resolveCoverUri(track.coverUrl);
    final serverTrack = ref.watch(
      downloadedTracksServerMapProvider.select(
        (asyncMap) => asyncMap.value?[track.id],
      ),
    );
    final needsUpdate =
        serverTrack != null &&
        serverTrack.missingSince == null &&
        isDownloadedAudioOutdated(track.audioVersion, serverTrack.audioVersion);
    final task = ref.watch(
      downloadManagerProvider.select((tasks) => tasks[track.id]),
    );
    final isUpdating =
        task?.status == TaskStatus.enqueued ||
        task?.status == TaskStatus.running;

    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 4),
      child: Container(
        decoration: BoxDecoration(
          color: isDark
              ? context.followTokens.surface
              : theme.colorScheme.surfaceContainerHighest,
          borderRadius: BorderRadius.circular(12),
          border: isDark
              ? Border.all(color: context.followTokens.glassStandard.border)
              : null,
        ),
        child: Material(
          type: MaterialType.transparency,
          child: ListTile(
            contentPadding: const EdgeInsets.symmetric(
              horizontal: 12,
              vertical: 4,
            ),
            leading: ClipRRect(
              borderRadius: BorderRadius.circular(8),
              child: coverUri != null
                  ? CachedNetworkImage(
                      imageUrl: coverUri.toString(),
                      width: 48,
                      height: 48,
                      fit: BoxFit.cover,
                      placeholder: (_, __) => const DefaultCover(),
                      errorWidget: (_, __, ___) => const DefaultCover(),
                    )
                  : const DefaultCover(),
            ),
            title: Text(
              track.title,
              style: TextStyle(
                fontWeight: FontWeight.w500,
                color: isDark ? Colors.white : theme.colorScheme.onSurface,
              ),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
            ),
            subtitle: Text(
              needsUpdate
                  ? l10n.get('downloadUpdateAvailable')
                  : track.artist?.name ?? l10n.get('unknownArtist'),
              style: TextStyle(
                fontSize: 13,
                color: isDark
                    ? context.followTokens.textSecondary
                    : theme.colorScheme.onSurfaceVariant,
              ),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
            ),
            trailing: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                if (needsUpdate)
                  IconButton(
                    tooltip: l10n.get('updateDownload'),
                    icon: const Icon(Icons.update_rounded),
                    onPressed: isUpdating
                        ? null
                        : () => ref
                              .read(downloadManagerProvider.notifier)
                              .downloadTrack(serverTrack),
                  ),
                if (showRevealAction && onReveal != null)
                  IconButton(
                    tooltip: l10n.get('revealInFolder'),
                    constraints: const BoxConstraints(
                      minWidth: 48,
                      minHeight: 48,
                    ),
                    onPressed: () async => onReveal!(),
                    icon: Icon(
                      Icons.folder_open_rounded,
                      size: 20,
                      color: isDark
                          ? context.followTokens.brandPrimary
                          : theme.colorScheme.primary,
                    ),
                  )
                else
                  Tooltip(
                    message: l10n.get('savedInApp'),
                    child: Icon(
                      Icons.offline_pin_rounded,
                      color: isDark
                          ? context.followTokens.brandPrimary
                          : theme.colorScheme.primary,
                    ),
                  ),
                if (onDelete != null)
                  IconButton(
                    tooltip: l10n.get('deleteDownload'),
                    constraints: const BoxConstraints(
                      minWidth: 48,
                      minHeight: 48,
                    ),
                    onPressed: isUpdating ? null : () async => onDelete!(),
                    icon: Icon(
                      Icons.delete_outline_rounded,
                      size: 20,
                      color: context.followTokens.error,
                    ),
                  ),
              ],
            ),
            onTap: () async => onPlay(),
          ),
        ),
      ),
    );
  }
}
