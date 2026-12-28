import 'package:background_downloader/background_downloader.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:follow/core/l10n/l10n.dart';
import 'package:follow/core/theme/follow_theme_tokens.dart';
import 'package:follow/data/models/track.dart';
import 'package:follow/data/providers/download_provider.dart';
import 'package:follow/features/downloads/downloads_page.dart';
import 'package:follow/shared/widgets/loading/app_loading_view.dart';
import 'package:follow/shared/widgets/orbit/collection_rack.dart';
import 'package:follow/shared/widgets/orbit/orbit_tab_page.dart';
import 'package:follow/shared/widgets/orbit/pill_buttons.dart';
import 'package:follow/shared/widgets/orbit/record_shelf.dart';
import 'package:follow/shared/widgets/orbit/shelf_page.dart';
import 'package:follow/shared/widgets/orbit/song_row.dart';
import 'package:follow/shared/widgets/states/app_state_kind.dart';
import 'package:follow/shared/widgets/states/app_state_view.dart';

/// Downloads on phones: what is on its way as records filling up, and what is
/// saved as a rack with its list below.
class DownloadRacks extends ConsumerWidget {
  const DownloadRacks({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    return OrbitTabPage(
      title: l10n.downloads,
      actions: [
        if (canBrowseDownloadFolder)
          IconButton(
            tooltip: l10n.get('openDownloadFolder'),
            color: context.followTokens.textPrimary,
            icon: const Icon(Icons.folder_open_rounded),
            onPressed: () => openDownloadFolder(context, ref),
          ),
      ],
      tabs: [
        (label: l10n.get('downloading'), child: const _Downloading()),
        (label: l10n.get('downloaded'), child: const _Downloaded()),
      ],
    );
  }
}

class _Downloading extends ConsumerWidget {
  const _Downloading();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    final tasks = [
      for (final task in ref.watch(downloadManagerProvider).values)
        if (task.status != TaskStatus.complete) task,
    ];
    if (tasks.isEmpty) {
      return SafeArea(
        top: false,
        child: AppStateView(
          kind: AppStateKind.emptyDownloads,
          title: l10n.get('noDownloadTasks'),
          description: l10n.get('noDownloadTasksDesc'),
          actionLabel: l10n.get('browseLibrary'),
          onAction: () => openLibraryTab(context),
        ),
      );
    }
    return ListView.builder(
      padding: EdgeInsets.only(
        bottom: MediaQuery.paddingOf(context).bottom + 24,
      ),
      itemCount: tasks.length,
      itemBuilder: (context, index) =>
          _TaskRow(key: ValueKey(tasks[index].trackId), task: tasks[index]),
    );
  }
}

class _TaskRow extends ConsumerWidget {
  const _TaskRow({super.key, required this.task});

  final DownloadTaskInfo task;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    final tokens = context.followTokens;
    final textTheme = Theme.of(context).textTheme;
    final downloads = ref.read(downloadManagerProvider.notifier);
    final title = task.trackTitle;
    final failed =
        task.status == TaskStatus.failed || task.status == TaskStatus.notFound;
    final status = downloadStatusText(task.status, l10n);
    final progress = task.progress.clamp(0.0, 1.0);
    final percent = '${(progress * 100).toInt()}%';
    final action = switch (task.status) {
      TaskStatus.running => (
        icon: Icons.pause_rounded,
        label: 'pauseNamed',
        run: downloads.pauseDownload,
      ),
      TaskStatus.paused => (
        icon: Icons.play_arrow_rounded,
        label: 'resumeNamed',
        run: downloads.resumeDownload,
      ),
      TaskStatus.failed || TaskStatus.notFound => (
        icon: Icons.refresh_rounded,
        label: 'retryNamed',
        run: downloads.retryDownload,
      ),
      _ => null,
    };

    return Container(
      constraints: const BoxConstraints(minHeight: 92),
      margin: const EdgeInsets.symmetric(horizontal: recordShelfPadding),
      padding: const EdgeInsets.symmetric(vertical: 12),
      decoration: BoxDecoration(
        border: Border(bottom: BorderSide(color: tokens.outline, width: 1.5)),
      ),
      child: Row(
        children: [
          Expanded(
            child: Semantics(
              container: true,
              label: [title, status, if (!failed) percent].join(', '),
              excludeSemantics: true,
              child: Row(
                children: [
                  SizedBox.square(
                    dimension: 64,
                    child: Stack(
                      alignment: Alignment.center,
                      children: [
                        Positioned.fill(
                          child: Padding(
                            padding: const EdgeInsets.all(1),
                            child: DecoratedBox(
                              decoration: BoxDecoration(
                                shape: BoxShape.circle,
                                color: tokens.vinyl,
                              ),
                              child: CircularProgressIndicator(
                                value: progress,
                                strokeWidth: 4,
                                strokeAlign:
                                    CircularProgressIndicator.strokeAlignInside,
                                strokeCap: StrokeCap.round,
                                backgroundColor: tokens.outline,
                                color: tokens.brandPrimary,
                              ),
                            ),
                          ),
                        ),
                        if (failed)
                          Icon(
                            Icons.priority_high_rounded,
                            size: 26,
                            color: FollowThemeTokens.dark.error,
                          )
                        else
                          Text(
                            percent,
                            textScaler: TextScaler.noScaling,
                            style: textTheme.labelLarge?.copyWith(
                              fontSize: 15,
                              fontWeight: FontWeight.w500,
                              // On the black of the record in every theme.
                              color: task.status == TaskStatus.running
                                  ? FollowThemeTokens.dark.textPrimary
                                  : FollowThemeTokens.dark.textSecondary,
                              fontFeatures: const [
                                FontFeature.tabularFigures(),
                              ],
                            ),
                          ),
                      ],
                    ),
                  ),
                  const SizedBox(width: 16),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          title,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: textTheme.titleMedium?.copyWith(
                            fontSize: 18,
                            height: 23 / 18,
                            fontWeight: FontWeight.w500,
                            color: tokens.textPrimary,
                          ),
                        ),
                        Text(
                          status,
                          style: textTheme.bodyMedium?.copyWith(
                            fontSize: 15,
                            height: 20 / 15,
                            color: failed ? tokens.error : tokens.textSecondary,
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ),
          if (action != null)
            Semantics(
              container: true,
              child: IconButton(
                tooltip: l10n.format(action.label, {'title': title}),
                color: tokens.textPrimary,
                icon: Icon(action.icon, size: 26),
                onPressed: () => action.run(task.trackId),
              ),
            ),
          Transform.translate(
            // Lines the cross up with the edge of the row.
            offset: const Offset(10, 0),
            child: Semantics(
              container: true,
              child: IconButton(
                tooltip: l10n.format('cancelNamed', {'title': title}),
                color: tokens.textSecondary,
                icon: const Icon(Icons.close_rounded),
                onPressed: () => downloads.cancelDownload(task.trackId),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _Downloaded extends ConsumerStatefulWidget {
  const _Downloaded();

  @override
  ConsumerState<_Downloaded> createState() => _DownloadedState();
}

class _DownloadedState extends ConsumerState<_Downloaded> {
  final _body = GlobalKey<ShelfBodyState>();
  int _open = 0;

  Future<void> _refresh() =>
      ref.read(downloadedTracksProvider.notifier).refresh();

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final downloaded = ref.watch(downloadedTracksProvider);
    final tracks = downloaded.value ?? const <Track>[];
    final rowHeight = CollectionSongRow.heightOf(context);
    void play(int index) =>
        playDownloads(context, ref, tracks, startIndex: index);

    if (!downloaded.hasValue && !downloaded.hasError) {
      return const SafeArea(top: false, child: AppLoadingView());
    }
    if (tracks.isEmpty) {
      return RefreshableState(
        onRefresh: _refresh,
        child: downloaded.hasError
            ? AppStateView(
                kind: AppStateKind.failure,
                title: l10n.get('downloadsLoadFailed'),
                description: l10n.get('downloadsLoadFailedDesc'),
                actionLabel: l10n.get('retry'),
                onAction: _refresh,
              )
            : AppStateView(
                kind: AppStateKind.emptyDownloads,
                title: l10n.get('noDownloadedMusic'),
                description: l10n.get('noDownloadedMusicDesc'),
                actionLabel: l10n.get('browseLibrary'),
                onAction: () => openLibraryTab(context),
              ),
      );
    }

    return ShelfBody(
      key: _body,
      onRefresh: _refresh,
      stage: CollectionRack(
        tracks: tracks,
        openIndex: _open,
        onOpenChanged: (index) {
          setState(() => _open = index);
          _body.currentState?.showSongsAt(index * rowHeight);
        },
        onPlay: play,
        onOptions: (index) => showSongOptions(context, tracks[index]),
      ),
      heading: PlayAllRow(count: tracks.length, onPlay: () => play(0)),
      slivers: [
        SliverFixedExtentList.builder(
          itemExtent: rowHeight,
          itemCount: tracks.length,
          itemBuilder: (context, index) => _DownloadedRow(
            key: ValueKey(tracks[index].id),
            track: tracks[index],
            highlighted: index == _open,
            onPlay: () => play(index),
          ),
        ),
      ],
    );
  }
}

class _DownloadedRow extends ConsumerWidget {
  const _DownloadedRow({
    super.key,
    required this.track,
    required this.highlighted,
    required this.onPlay,
  });

  final Track track;
  final bool highlighted;
  final VoidCallback onPlay;

  Future<void> _delete(BuildContext context, WidgetRef ref) async {
    final l10n = AppLocalizations.of(context);
    final confirmed = await confirmInSheet(
      context,
      title: l10n.get('deleteDownload'),
      text: l10n.format('confirmDeleteDownload', {'title': track.title}),
      confirmLabel: l10n.get('delete'),
    );
    if (!confirmed || !context.mounted) return;
    await deleteDownload(context, ref, track);
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    final tokens = context.followTokens;
    final (:update, :updating) = watchDownloadUpdate(ref, track);
    final offersUpdate = update != null && !updating;
    Widget button(
      String label,
      IconData icon,
      Color color,
      VoidCallback? onPressed,
    ) => Semantics(
      container: true,
      child: IconButton(
        tooltip: l10n.format(label, {'title': track.title}),
        color: color,
        icon: Icon(icon),
        onPressed: onPressed,
      ),
    );

    return CollectionSongRow(
      track: track,
      detail: update != null
          ? l10n.get('downloadUpdateAvailable')
          : track.artist?.name ?? l10n.get('unknownArtist'),
      highlighted: highlighted,
      showDownloaded: !offersUpdate,
      showLength: false,
      onPlay: onPlay,
      actions: [
        if (offersUpdate)
          button(
            'updateDownloadNamed',
            Icons.refresh_rounded,
            tokens.brandPrimary,
            () => updateDownload(context, ref, update),
          ),
        if (canBrowseDownloadFolder)
          button(
            'revealInFolder',
            Icons.folder_open_rounded,
            tokens.textSecondary,
            () => revealDownload(context, ref, track),
          ),
        button(
          'deleteDownloadNamed',
          Icons.delete_outline_rounded,
          tokens.textSecondary,
          updating ? null : () => _delete(context, ref),
        ),
      ],
    );
  }
}
