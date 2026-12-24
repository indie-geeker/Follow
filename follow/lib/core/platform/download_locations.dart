import 'package:flutter/foundation.dart';
import 'package:path_provider/path_provider.dart';

enum DownloadLocationKind { appStorage, sharedStorage, sdCard }

/// A folder the app may write downloads to without a storage permission.
@immutable
class DownloadLocation {
  const DownloadLocation({required this.kind, required this.path});

  final DownloadLocationKind kind;
  final String path;

  /// Whether [directory] is this location or a per-server folder inside it.
  bool contains(String directory) =>
      directory == path || directory.startsWith('$path/');
}

/// Lists the app's own folders on every mounted Android volume.
///
/// Android only grants plain file access to these, so an arbitrary folder
/// picker is not offered there. Other platforms return an empty list.
Future<List<DownloadLocation>> listDownloadLocations() async {
  if (kIsWeb || defaultTargetPlatform != TargetPlatform.android) {
    return const [];
  }
  final documents = await getApplicationDocumentsDirectory();
  final external =
      await getExternalStorageDirectories(type: StorageDirectory.music) ??
      const [];
  return [
    DownloadLocation(
      kind: DownloadLocationKind.appStorage,
      path: '${documents.path}/music',
    ),
    // Android reports the primary shared volume first, then removable ones.
    for (final (index, directory) in external.indexed)
      DownloadLocation(
        kind: index == 0
            ? DownloadLocationKind.sharedStorage
            : DownloadLocationKind.sdCard,
        path: directory.path,
      ),
  ];
}
