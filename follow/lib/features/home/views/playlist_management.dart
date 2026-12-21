import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:follow/core/l10n/l10n.dart';
import 'package:follow/core/utils/snackbar_helper.dart';
import 'package:follow/data/models/track.dart';
import 'package:follow/data/providers/playlist_provider.dart';

enum _Action { edit, reorder, delete }

class PlaylistManagement extends ConsumerStatefulWidget {
  const PlaylistManagement({super.key, required this.playlist, this.onDeleted});

  final PlaylistDetail playlist;
  final VoidCallback? onDeleted;

  @override
  ConsumerState<PlaylistManagement> createState() => _PlaylistManagementState();
}

class _PlaylistManagementState extends ConsumerState<PlaylistManagement> {
  bool _busy = false;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    return Align(
      alignment: AlignmentDirectional.centerEnd,
      child: PopupMenuButton<_Action>(
        tooltip: l10n.get('managePlaylist'),
        enabled: !_busy,
        onSelected: _manage,
        itemBuilder: (_) => [
          PopupMenuItem(
            value: _Action.edit,
            child: Text(l10n.get('editPlaylist')),
          ),
          PopupMenuItem(
            value: _Action.reorder,
            enabled: widget.playlist.tracks.length > 1,
            child: Text(l10n.get('reorderPlaylist')),
          ),
          PopupMenuItem(
            value: _Action.delete,
            child: Text(l10n.get('deletePlaylist')),
          ),
        ],
      ),
    );
  }

  Future<void> _manage(_Action action) async {
    if (_busy) return;
    final playlist = widget.playlist;
    final l10n = AppLocalizations.of(context);
    setState(() => _busy = true);
    try {
      switch (action) {
        case _Action.edit:
          final details = await _edit(playlist, l10n);
          if (details != null && mounted) {
            await ref
                .read(playlistsProvider.notifier)
                .edit(
                  playlist.id,
                  name: details.name,
                  description: details.description,
                  isPublic: details.isPublic,
                );
          }
        case _Action.reorder:
          final order = await _reorder(playlist, l10n);
          if (order != null && mounted) {
            await ref
                .read(playlistsProvider.notifier)
                .reorder(playlist.id, order);
          }
        case _Action.delete:
          final onDeleted = widget.onDeleted;
          final confirmed = await showDialog<bool>(
            context: context,
            builder: (dialog) => AlertDialog(
              title: Text(l10n.get('deletePlaylist')),
              content: Text(
                l10n.format('deletePlaylistConfirm', {'name': playlist.name}),
              ),
              actions: [
                TextButton(
                  onPressed: () => Navigator.pop(dialog),
                  child: Text(l10n.get('cancel')),
                ),
                FilledButton(
                  onPressed: () => Navigator.pop(dialog, true),
                  child: Text(l10n.get('delete')),
                ),
              ],
            ),
          );
          if (confirmed == true && mounted) {
            await ref.read(playlistsProvider.notifier).delete(playlist.id);
            onDeleted?.call();
          }
      }
    } catch (_) {
      if (mounted) {
        SnackBarHelper.showError(context, l10n.get('operationFailed'));
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<({String name, String description, bool isPublic})?> _edit(
    PlaylistDetail playlist,
    AppLocalizations l10n,
  ) {
    var name = playlist.name;
    var description = playlist.description ?? '';
    var isPublic = playlist.isPublic;
    return showDialog(
      context: context,
      builder: (dialog) => StatefulBuilder(
        builder: (context, setDialogState) => AlertDialog(
          title: Text(l10n.get('editPlaylist')),
          scrollable: true,
          content: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              TextFormField(
                initialValue: name,
                decoration: InputDecoration(
                  labelText: l10n.get('playlistNameLabel'),
                ),
                onChanged: (value) => setDialogState(() => name = value),
              ),
              TextFormField(
                initialValue: description,
                decoration: InputDecoration(
                  labelText: l10n.get('playlistDescription'),
                ),
                onChanged: (value) => description = value,
              ),
              SwitchListTile(
                contentPadding: EdgeInsets.zero,
                title: Text(l10n.get('playlistShared')),
                value: isPublic,
                onChanged: (value) => setDialogState(() => isPublic = value),
              ),
            ],
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(dialog),
              child: Text(l10n.get('cancel')),
            ),
            FilledButton(
              onPressed: name.trim().isEmpty
                  ? null
                  : () => Navigator.pop(dialog, (
                      name: name.trim(),
                      description: description.trim(),
                      isPublic: isPublic,
                    )),
              child: Text(l10n.get('save')),
            ),
          ],
        ),
      ),
    );
  }

  Future<List<String>?> _reorder(
    PlaylistDetail playlist,
    AppLocalizations l10n,
  ) {
    final tracks = [...playlist.tracks];
    return showDialog<List<String>>(
      context: context,
      builder: (dialog) => StatefulBuilder(
        builder: (context, setDialogState) => AlertDialog(
          title: Text(l10n.get('reorderPlaylist')),
          content: SizedBox(
            width: 420,
            height: MediaQuery.sizeOf(dialog).height * .45,
            child: ReorderableListView.builder(
              buildDefaultDragHandles: false,
              itemCount: tracks.length,
              itemBuilder: (_, index) => ListTile(
                key: ValueKey(tracks[index].id),
                title: Text(
                  tracks[index].title,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
                trailing: ReorderableDragStartListener(
                  index: index,
                  child: const Icon(Icons.drag_handle),
                ),
              ),
              onReorderItem: (from, to) => setDialogState(() {
                tracks.insert(to, tracks.removeAt(from));
              }),
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(dialog),
              child: Text(l10n.get('cancel')),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(
                dialog,
                tracks.map((track) => track.id).toList(),
              ),
              child: Text(l10n.get('save')),
            ),
          ],
        ),
      ),
    );
  }
}
