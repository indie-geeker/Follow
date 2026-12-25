import 'dart:io';

import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:just_audio_background/just_audio_background.dart';
import 'package:just_audio_media_kit/just_audio_media_kit.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:follow/app.dart';
import 'package:follow/core/cache/cache_settings_provider.dart';
import 'package:follow/core/cache/cover_cache_manager.dart';
import 'package:follow/core/cache/disk_cache.dart';
import 'package:follow/core/config/app_config.dart';
import 'package:follow/core/theme/theme_provider.dart';
import 'package:follow/data/providers/connectivity_provider.dart';
import 'package:follow/data/providers/download_provider.dart';
import 'package:follow/data/services/auth/remembered_identifier_store.dart';

void main() async {
  WidgetsFlutterBinding.ensureInitialized();
  LicenseRegistry.addLicense(() async* {
    yield LicenseEntryWithLineBreaks(const [
      'Jost',
    ], await rootBundle.loadString('assets/fonts/Jost-OFL.txt'));
  });

  final prefs = await SharedPreferences.getInstance();
  AppConfig.restoreServerOrigin(prefs.getString(AppConfig.serverOriginKey));
  if (!kIsWeb) {
    DiskCache.instance.configure(limitBytes: readCacheLimitBytes(prefs));
    CachedNetworkImageProvider.defaultCacheManager = CoverCacheManager(
      DiskCache.instance,
    );
  }
  await migrateLegacyAuthPreferences();
  await restoreCustomDownloadBookmark(prefsOverride: prefs);
  await runPendingOfflineDataPurge(prefsOverride: prefs);

  if (!kIsWeb && Platform.isWindows) {
    JustAudioMediaKit.ensureInitialized(
      windows: true,
      linux: false,
      android: false,
      iOS: false,
      macOS: false,
    );
  }

  if (kIsWeb || Platform.isAndroid || Platform.isIOS || Platform.isMacOS) {
    await JustAudioBackground.init(
      androidNotificationChannelId: 'com.follow.music.channel',
      androidNotificationChannelName: 'Follow Music',
      androidNotificationOngoing: false,
      androidStopForegroundOnPause: true,
    );
  }

  runApp(
    ProviderScope(
      retry: retryProvider,
      overrides: [sharedPreferencesProvider.overrideWithValue(prefs)],
      child: const FollowApp(),
    ),
  );
}
