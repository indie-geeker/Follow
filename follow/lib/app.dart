import 'dart:async';

import 'package:app_links/app_links.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:follow/core/platform/window_background.dart';
import 'package:follow/core/theme/app_theme.dart';
import 'package:follow/core/theme/follow_theme_tokens.dart';
import 'package:follow/core/theme/theme_provider.dart';
import 'package:follow/core/l10n/l10n.dart';
import 'package:follow/features/auth/invitation_join_page.dart';
import 'package:follow/router/app_router.dart';
import 'package:follow/data/providers/audio_provider.dart';
import 'package:follow/data/providers/album_provider.dart';
import 'package:follow/data/providers/artist_provider.dart';
import 'package:follow/data/providers/audio_quality_provider.dart';
import 'package:follow/data/providers/auth_provider.dart';
import 'package:follow/data/providers/connectivity_provider.dart';
import 'package:follow/data/providers/download_provider.dart';
import 'package:follow/data/providers/history_provider.dart';
import 'package:follow/data/providers/lyrics_provider.dart';
import 'package:follow/data/providers/playlist_provider.dart';
import 'package:follow/data/providers/track_provider.dart';
import 'package:follow/data/services/api/api_client.dart';

class FollowApp extends ConsumerStatefulWidget {
  const FollowApp({super.key});

  @override
  ConsumerState<FollowApp> createState() => _FollowAppState();
}

class _FollowAppState extends ConsumerState<FollowApp>
    with WidgetsBindingObserver {
  late final AppRouter _appRouter;
  final _scaffoldMessengerKey = GlobalKey<ScaffoldMessengerState>();
  StreamSubscription<Uri>? _appLinksSubscription;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _appRouter = AppRouter();

    // Setup callback for handling unauthorized (401) errors
    ApiClient.onUnauthorized = () {
      ref.read(authProvider.notifier).sessionExpired();
    };
    unawaited(_initAppLinks());
  }

  Future<void> _initAppLinks() async {
    try {
      final appLinks = AppLinks();
      final initial = await appLinks.getInitialLink();
      if (initial != null && mounted) {
        _handleIncomingUri(initial);
      }
      _appLinksSubscription = appLinks.uriLinkStream.listen(
        _handleIncomingUri,
        onError: (_) {},
      );
    } on MissingPluginException {
      // Headless unit tests do not register app_links platform channels.
    } catch (_) {
      // Ignore unsupported platform link channels.
    }
  }

  void _handleIncomingUri(Uri uri) {
    if (uri.scheme.toLowerCase() != 'follow' ||
        uri.host.toLowerCase() != 'join') {
      return;
    }
    WidgetsBinding.instance.addPostFrameCallback((_) {
      final navigator = _appRouter.navigatorKey.currentState;
      if (!mounted || navigator == null) return;
      navigator.push(
        MaterialPageRoute<bool>(
          builder: (_) => InvitationJoinPage(initialLink: uri.toString()),
        ),
      );
    });
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      ref.read(authProvider.notifier).retryRestore();
      unawaited(ref.read(serverOfflineProvider.notifier).retry());
    }
  }

  /// Replaces what was shown from the cache, or failed, while offline.
  void _refreshAfterReconnect() {
    ref.read(authProvider.notifier).retryRestore();
    ref.invalidate(favoritesProvider);
    ref.invalidate(historyProvider);
    ref.invalidate(playlistsProvider);
    ref.invalidate(playlistDetailProvider);
    ref.invalidate(albumsProvider);
    ref.invalidate(artistsProvider);
    ref.invalidate(albumProvider);
    ref.invalidate(artistProvider);
    ref.invalidate(albumTracksProvider);
    ref.invalidate(artistTracksProvider);
    ref.invalidate(availableAudioQualitiesProvider);
    ref.invalidate(downloadedTracksServerMapProvider);
    // Reloading a list that works would throw the user back to its start.
    if (ref.exists(tracksProvider) && ref.read(tracksProvider).hasError) {
      ref.invalidate(tracksProvider);
    }
    if (ref.exists(currentTrackLyricsProvider) &&
        ref.read(currentTrackLyricsProvider).hasError) {
      ref.invalidate(currentTrackLyricsProvider);
    }
  }

  @override
  void dispose() {
    _appLinksSubscription?.cancel();
    WidgetsBinding.instance.removeObserver(this);
    ApiClient.onUnauthorized = null;
    _appRouter.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final themeMode = ref.watch(appThemeModeProvider);
    final locale = ref.watch(appLocaleProvider);

    ref.listen<String?>(playbackFailureProvider, (previous, next) {
      if (next == null || next == previous) return;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        final messenger = _scaffoldMessengerKey.currentState;
        if (messenger == null) return;
        messenger
          ..hideCurrentSnackBar()
          ..showSnackBar(SnackBar(content: Text(next)));
      });
    });

    ref.listen<bool>(serverOfflineProvider, (previous, offline) {
      if (previous == true && !offline) _refreshAfterReconnect();
      if (ref.exists(audioPlayerServiceProvider)) {
        ref
            .read(audioPlayerServiceProvider)
            .handleServerReachability(offline: offline);
      }
    });

    // Listen to auth state changes
    ref.listen<AuthState>(authProvider, (previous, next) {
      // The player restores the last queue as soon as it exists.
      if (next is AuthStateAuthenticated) ref.read(audioPlayerServiceProvider);
      // Navigate to login whenever the user becomes unauthenticated
      // This covers explicit logout, token expiration (401), etc.
      if (next is AuthStateUnauthenticated &&
          _appRouter.current.name != LoginRoute.name) {
        // Use replaceAll to clear the stack and prevent back navigation
        _appRouter.replaceAll([const LoginRoute()]);
      }
    });

    return MaterialApp.router(
      title: 'Follow Music',
      debugShowCheckedModeBanner: false,
      scaffoldMessengerKey: _scaffoldMessengerKey,
      theme: AppTheme.light,
      darkTheme: AppTheme.dark,
      themeMode: themeMode,
      locale: locale,
      supportedLocales: AppLocalizations.supportedLocales,
      localizationsDelegates: const [
        AppLocalizations.delegate,
        GlobalMaterialLocalizations.delegate,
        GlobalWidgetsLocalizations.delegate,
        GlobalCupertinoLocalizations.delegate,
      ],
      routerConfig: _appRouter.config(),
      builder: (context, child) => WindowBackground(
        color: context.followTokens.background,
        child: child ?? const SizedBox.shrink(),
      ),
    );
  }
}
