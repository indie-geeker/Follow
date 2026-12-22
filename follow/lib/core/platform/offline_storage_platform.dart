import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

class OfflineStoragePlatform {
  const OfflineStoragePlatform({
    this.channel = const MethodChannel(channelName),
  });

  static const channelName = 'com.follow.follow/offline_storage';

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
}
