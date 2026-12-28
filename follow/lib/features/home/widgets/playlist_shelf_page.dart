import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:follow/core/l10n/l10n.dart';
import 'package:follow/core/theme/follow_theme_tokens.dart';
import 'package:follow/core/utils/snackbar_helper.dart';
import 'package:follow/data/models/track.dart';
import 'package:follow/data/providers/audio_provider.dart';
import 'package:follow/data/providers/playlist_provider.dart';
import 'package:follow/router/player_navigation.dart';
import 'package:follow/shared/widgets/orbit/collection_rack.dart';
import 'package:follow/shared/widgets/orbit/pill_buttons.dart';
import 'package:follow/shared/widgets/orbit/shelf_page.dart';
import 'package:follow/shared/widgets/orbit/song_row.dart';
import 'package:follow/shared/widgets/states/app_state_kind.dart';
import 'package:follow/shared/widgets/states/app_state_view.dart';
import 'package:follow/shared/widgets/surfaces/app_sheet.dart';

enum _Action { edit, reorder, delete }

typedef _Details = ({String name, String description, bool isPublic});

/// A playlist on phones: a rack of its songs on a shelf, and the same songs in
/// a list below. Its owner can also edit, sort and delete it here.
class PlaylistShelfPage extends ConsumerStatefulWidget {
  const PlaylistShelfPage({super.key, required this.id, this.onDeleted});

  final String id;
  final VoidCallback? onDeleted;

  @override
  ConsumerState<PlaylistShelfPage> createState() => _PlaylistShelfPageState();
}

class _PlaylistShelfPageState extends ConsumerState<PlaylistShelfPage> {
  final _page = GlobalKey<ShelfBodyState>();
  int _open = 0;
  bool _busy = false;

  /// The new order while the songs are being sorted.
  List<Track>? _sorting;

  /// Runs a change of the playlist, and says so when it fails.
  Future<bool> _change(
    Future<void> Function(Playlists playlists) action,
  ) async {
    if (_busy) return false;
    setState(() => _busy = true);
    try {
      await action(ref.read(playlistsProvider.notifier));
      return true;
    } catch (_) {
      if (mounted) {
        SnackBarHelper.showError(
          context,
          AppLocalizations.of(context).get('operationFailed'),
        );
      }
      return false;
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _manage(PlaylistDetail playlist) async {
    final l10n = AppLocalizations.of(context);
    final action = await showAppSheet<_Action>(
      context,
      builder: (context) => AppSheet(
        title: l10n.get('managePlaylist'),
        subtitle: playlist.name,
        children: [
          for (final (action, icon, label) in [
            (_Action.edit, Icons.edit_rounded, 'editPlaylist'),
            if (playlist.tracks.length > 1)
              (_Action.reorder, Icons.swap_vert_rounded, 'reorderPlaylist'),
            (_Action.delete, Icons.delete_outline_rounded, 'deletePlaylist'),
          ])
            AppSheetOption(
              icon: icon,
              title: l10n.get(label),
              onTap: () => Navigator.pop(context, action),
            ),
        ],
      ),
    );
    if (!mounted) return;
    switch (action) {
      case _Action.edit:
        final details = await showAppSheet<_Details>(
          context,
          builder: (_) => _EditSheet(playlist: playlist),
        );
        if (details == null || !mounted) return;
        await _change(
          (playlists) => playlists.edit(
            playlist.id,
            name: details.name,
            description: details.description,
            isPublic: details.isPublic,
          ),
        );
      case _Action.reorder:
        setState(() => _sorting = [...playlist.tracks]);
      case _Action.delete:
        final confirmed = await confirmInSheet(
          context,
          title: l10n.get('deletePlaylist'),
          text: l10n.format('deletePlaylistConfirm', {'name': playlist.name}),
          confirmLabel: l10n.get('delete'),
        );
        if (!confirmed || !mounted) return;
        final deleted = await _change(
          (playlists) => playlists.delete(playlist.id),
        );
        if (!deleted || !mounted) return;
        SnackBarHelper.showInfo(context, l10n.get('playlistDeleted'));
        widget.onDeleted?.call();
      case null:
    }
  }

  Future<void> _saveOrder(List<Track> order) async {
    final saved = await _change((playlists) async {
      await playlists.reorder(widget.id, [for (final track in order) track.id]);
      // Keeps the new order on screen until the page has it as well.
      await ref
          .read(playlistDetailProvider(widget.id).future)
          .then<void>((_) {}, onError: (_) {});
    });
    if (saved && mounted) setState(() => _sorting = null);
  }

  void _move(int from, int to) => setState(() {
    final order = [..._sorting!];
    order.insert(to, order.removeAt(from));
    _sorting = order;
  });

  Future<void> _remove(Track track) async {
    final removed = await _change(
      (playlists) => playlists.removeTrack(widget.id, track.id),
    );
    if (!removed || !mounted) return;
    SnackBarHelper.showSuccess(
      context,
      AppLocalizations.of(context).get('removedFromPlaylist'),
    );
  }

  Future<void> _refresh() async {
    try {
      ref.invalidate(playlistDetailProvider(widget.id));
      await ref.read(playlistDetailProvider(widget.id).future);
    } catch (_) {
      // The page shows the failure itself.
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final detail = ref.watch(playlistDetailProvider(widget.id));
    final playlist = detail.value;
    final sorting = _sorting;
    final tracks = sorting ?? playlist?.tracks ?? const <Track>[];
    final canEdit = playlist?.canEdit ?? false;
    final rowHeight = CollectionSongRow.heightOf(context);

    Future<void> play(int index) => playTrackAndOpenPlayer(
      context,
      play: () => ref
          .read(audioPlayerServiceProvider)
          .playPlaylist(widget.id, tracks, startIndex: index),
    );
    VoidCallback? removal(Track track) => canEdit ? () => _remove(track) : null;

    return PopScope(
      // Going back while sorting only leaves the sorting.
      canPop: sorting == null,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop && !_busy) setState(() => _sorting = null);
      },
      child: ShelfPage(
        bodyKey: _page,
        onRefresh: sorting == null ? _refresh : null,
        actions: [
          if (canEdit && sorting == null)
            IconButton(
              tooltip: l10n.get('managePlaylist'),
              color: context.followTokens.textPrimary,
              icon: const Icon(Icons.more_horiz_rounded, size: 28),
              onPressed: _busy ? null : () => _manage(playlist!),
            ),
        ],
        stage: CollectionRack(
          tracks: tracks,
          openIndex: _open,
          onOpenChanged: (index) {
            setState(() => _open = index);
            if (_sorting == null) {
              _page.currentState?.showSongsAt(index * rowHeight);
            }
          },
          onPlay: play,
          onOptions: (index) => showSongOptions(
            context,
            tracks[index],
            onRemove: sorting == null ? removal(tracks[index]) : null,
          ),
        ),
        heading: sorting != null
            ? PillButtons(
                confirmLabel: l10n.get('save'),
                onCancel: _busy ? null : () => setState(() => _sorting = null),
                onConfirm: _busy ? null : () => _saveOrder(sorting),
              )
            : ShelfHeading(
                title: playlist?.name ?? l10n.playlists,
                songCount: playlist == null ? null : tracks.length,
                onPlayAll: tracks.isEmpty ? null : () => play(0),
              ),
        loading: playlist == null,
        message: playlist == null
            ? (detail.hasError
                  ? AppStateView(
                      kind: AppStateKind.failure,
                      title: l10n.get('playlistLoadFailed'),
                      description: l10n.get('playlistLoadFailedDesc'),
                      actionLabel: l10n.get('retry'),
                      onAction: _refresh,
                      illustrationSize: 120,
                    )
                  : null)
            : tracks.isEmpty
            ? AppStateView(
                kind: AppStateKind.emptyPlaylist,
                illustrationSize: 120,
                title: l10n.get('emptyPlaylist'),
                description: canEdit
                    ? l10n.get('emptyPlaylistEditableDesc')
                    : l10n.format('emptyPlaylistReadOnlyDesc', {
                        'owner':
                            playlist.ownerName ?? l10n.get('otherFamilyMember'),
                      }),
              )
            : null,
        slivers: [
          if (sorting != null)
            SliverReorderableList(
              itemExtent: rowHeight,
              itemCount: sorting.length,
              onReorderItem: _move,
              proxyDecorator: (child, _, _) =>
                  Material(color: context.followTokens.plank, child: child),
              itemBuilder: (context, index) => SortableSongRow(
                key: ValueKey(sorting[index].id),
                track: sorting[index],
                index: index,
                count: sorting.length,
                onMove: (to) => _move(index, to),
              ),
            )
          else
            SliverFixedExtentList.builder(
              itemExtent: rowHeight,
              itemCount: tracks.length,
              itemBuilder: (context, index) => CollectionSongRow(
                key: ValueKey(tracks[index].id),
                track: tracks[index],
                detail: tracks[index].artist?.name ?? l10n.get('unknownArtist'),
                highlighted: index == _open,
                onPlay: () => play(index),
                onRemove: removal(tracks[index]),
              ),
            ),
        ],
      ),
    );
  }
}

class _EditSheet extends StatefulWidget {
  const _EditSheet({required this.playlist});

  final PlaylistDetail playlist;

  @override
  State<_EditSheet> createState() => _EditSheetState();
}

class _EditSheetState extends State<_EditSheet> {
  late final _name = TextEditingController(text: widget.playlist.name);
  late final _description = TextEditingController(
    text: widget.playlist.description,
  );
  late bool _isPublic = widget.playlist.isPublic;

  @override
  void dispose() {
    _name.dispose();
    _description.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    return Padding(
      // Keeps the fields above the keyboard.
      padding: EdgeInsets.only(bottom: MediaQuery.viewInsetsOf(context).bottom),
      child: AppSheet(
        title: l10n.get('editPlaylist'),
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(12, 4, 12, 12),
            child: Column(
              children: [
                TextField(
                  controller: _name,
                  textInputAction: TextInputAction.next,
                  decoration: InputDecoration(
                    labelText: l10n.get('playlistNameLabel'),
                  ),
                ),
                const SizedBox(height: 14),
                TextField(
                  controller: _description,
                  textInputAction: TextInputAction.done,
                  decoration: InputDecoration(
                    labelText: l10n.get('playlistDescription'),
                  ),
                ),
                const SizedBox(height: 6),
                SwitchListTile(
                  contentPadding: EdgeInsets.zero,
                  title: Text(l10n.get('playlistShared')),
                  value: _isPublic,
                  onChanged: (value) => setState(() => _isPublic = value),
                ),
                const SizedBox(height: 8),
                ListenableBuilder(
                  listenable: _name,
                  builder: (context, _) => PillButtons(
                    confirmLabel: l10n.get('save'),
                    onCancel: () => Navigator.pop(context),
                    onConfirm: _name.text.trim().isEmpty
                        ? null
                        : () => Navigator.pop(context, (
                            name: _name.text.trim(),
                            description: _description.text.trim(),
                            isPublic: _isPublic,
                          )),
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}
