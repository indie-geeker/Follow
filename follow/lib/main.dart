import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:just_audio_background/just_audio_background.dart';
import 'package:just_audio_media_kit/just_audio_media_kit.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:follow/app.dart';
import 'package:follow/core/config/app_config.dart';
import 'package:follow/core/theme/theme_provider.dart';
import 'package:follow/data/services/auth/remembered_identifier_store.dart';

void main() async {
  WidgetsFlutterBinding.ensureInitialized();

  final prefs = await SharedPreferences.getInstance();
  AppConfig.restoreServerOrigin(prefs.getString(AppConfig.serverOriginKey));
  await migrateLegacyAuthPreferences();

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
      overrides: [sharedPreferencesProvider.overrideWithValue(prefs)],
      child: const FollowApp(),
    ),
  );
}
