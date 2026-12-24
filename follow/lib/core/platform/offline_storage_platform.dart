import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

class OfflineStoragePlatform {
  const OfflineStoragePlatform({
    this.channel = const MethodChannel(channelName),
  });

  static const channelName = 'com.indiegeeker.follow/offline_storage';

  final MethodChannel channel;

  Future<void> excludeFromBackup(
    String offlineRoot, {
    TargetPlatform? platform,
  }) async {
    final effectivePlatform = platform ?? defaultTargetPlatform;
    if (effectivePlatform != TargetPlatform.iOS &&
        effectivePlatform != TargetPlatform.macOS) {
      return;
    }
    if (offlineRoot.trim().isEmpty) {
      throw ArgumentError.value(
        offlineRoot,
        'offlineRoot',
        'Offline root must not be empty',
      );
    }

    final verified = await channel.invokeMethod<bool>('excludeFromBackup', {
      'path': offlineRoot,
    });
    if (verified != true) {
      throw StateError('Apple backup exclusion could not be verified');
    }
  }

  Future<String?> createDirectoryBookmark(
    String directoryPath, {
    TargetPlatform? platform,
  }) async {
    final effectivePlatform = platform ?? defaultTargetPlatform;
    if (kIsWeb || effectivePlatform != TargetPlatform.macOS) return null;
    if (directoryPath.trim().isEmpty) return null;
    try {
      return await channel.invokeMethod<String>('createDirectoryBookmark', {
        'path': directoryPath,
      });
    } on MissingPluginException {
      return null;
    } on PlatformException {
      return null;
    }
  }

  Future<({String path, String? refreshedBookmark})?> resolveDirectoryBookmark(
    String bookmark, {
    TargetPlatform? platform,
  }) async {
    final effectivePlatform = platform ?? defaultTargetPlatform;
    if (kIsWeb || effectivePlatform != TargetPlatform.macOS) return null;
    if (bookmark.trim().isEmpty) return null;
    try {
      final result = await channel.invokeMapMethod<String, dynamic>(
        'resolveDirectoryBookmark',
        {'bookmark': bookmark},
      );
      final path = result?['path'] as String?;
      if (path == null || path.isEmpty) return null;
      return (
        path: path,
        refreshedBookmark: result?['bookmark'] as String?,
      );
    } on MissingPluginException {
      return null;
    } on PlatformException {
      return null;
    }
  }

  Future<void> releaseDirectoryBookmark({TargetPlatform? platform}) async {
    final effectivePlatform = platform ?? defaultTargetPlatform;
    if (kIsWeb || effectivePlatform != TargetPlatform.macOS) return;
    try {
      await channel.invokeMethod<bool>('releaseDirectoryBookmark');
    } on MissingPluginException {
      // Ignore in headless unit tests.
    } on PlatformException {
      // Ignore platform errors during cleanup.
    }
  }
}
