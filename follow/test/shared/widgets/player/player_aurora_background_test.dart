import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:follow/core/network/cover_image_provider.dart';
import 'package:follow/core/theme/follow_theme_tokens.dart';
import 'package:follow/core/theme/player_palette.dart';
import 'package:follow/data/models/track.dart';
import 'package:follow/shared/widgets/player/player_aurora_background.dart';
import 'package:follow/shared/widgets/track_cover_image.dart';

const _firstTrack = Track(
  id: 'track-1',
  title: 'First',
  coverUrl: 'covers/first.jpg',
);
const _secondTrack = Track(
  id: 'track-2',
  title: 'Second',
  coverUrl: 'covers/second.jpg',
);
const _thirdTrack = Track(
  id: 'track-3',
  title: 'Third',
  coverUrl: 'covers/third.jpg',
);
const _fourthTrack = Track(
  id: 'track-4',
  title: 'Fourth',
  coverUrl: 'covers/fourth.jpg',
);
const _sameArtworkTrack = Track(
  id: 'track-same-artwork',
  title: 'Same artwork',
  coverUrl: 'covers/first.jpg',
);

const _alternatePalette = PlayerPalette(
  primaryControl: Color(0xFFB8F2E6),
  onPrimaryControl: Color(0xFF10201C),
  secondary: Color(0xFFFF8FA3),
  ambient: Color(0xFF72DDF7),
  progress: Color(0xFFFF8FA3),
  glow: Color(0xFF72DDF7),
  scrim: Color(0xFF181024),
);

PlayerPalette _fallbackPalette(Brightness brightness) => PlayerPalette.fallback(
  brightness: brightness,
  tokens: brightness == Brightness.dark
      ? FollowThemeTokens.dark
      : FollowThemeTokens.light,
);

String _identity(Track? track, Brightness brightness) =>
    '${brightness.name}|${coverImageIdentityForTrack(track) ?? 'missing'}';

Widget _harness({
  Track? track = _firstTrack,
  Brightness brightness = Brightness.dark,
  bool disableAnimations = false,
  ImageProvider<Object>? imageProviderOverride,
  PlayerPalette? palette,
  Widget child = const Text('content'),
}) {
  final tokens = brightness == Brightness.dark
      ? FollowThemeTokens.dark
      : FollowThemeTokens.light;
  return MaterialApp(
    theme: ThemeData(brightness: brightness, extensions: [tokens]),
    home: MediaQuery(
      data: MediaQueryData(disableAnimations: disableAnimations),
      child: SizedBox.expand(
        child: PlayerAuroraBackground(
          track: track,
          palette: palette ?? _fallbackPalette(brightness),
          imageProviderOverride: imageProviderOverride,
          imageReadyOverride: (_) => true,
          imageCacheReadyOverride: (_) => true,
          child: child,
        ),
      ),
    ),
  );
}

Finder _visual(Track? track, {Brightness brightness = Brightness.dark}) =>
    find.byKey(playerBackdropVisualKey(_identity(track, brightness)));

Finder _backdropDescendant(Finder matching) => find.descendant(
  of: find.byKey(playerBackdropVisualBoundaryKey),
  matching: matching,
);

Finder _baseDescendant(Finder matching) => find.descendant(
  of: find.byKey(playerBackdropBaseLayerKey),
  matching: matching,
);

Finder _incomingDescendant(Finder matching) => find.descendant(
  of: find.byKey(playerBackdropIncomingLayerKey),
  matching: matching,
);

void _expectAtMostTwoBlurredLayers() {
  expect(
    _backdropDescendant(find.byType(ImageFiltered)).evaluate().length,
    lessThanOrEqualTo(2),
  );
}

void main() {
  testWidgets(
    'visible cover stays sharp while backdrop uses the same URI at 512px',
    (tester) async {
      await tester.pumpWidget(
        MaterialApp(
          theme: ThemeData(
            brightness: Brightness.dark,
            extensions: const [FollowThemeTokens.dark],
          ),
          home: Row(
            children: [
              const TrackCoverImage(track: _firstTrack, size: 72),
              Expanded(
                child: PlayerAuroraBackground(
                  track: _firstTrack,
                  palette: _fallbackPalette(Brightness.dark),
                  imageReadyOverride: (_) => true,
                  child: const SizedBox.expand(),
                ),
              ),
            ],
          ),
        ),
      );
      await tester.pump();

      final providers = tester
          .widgetList<Image>(find.byType(Image))
          .map((image) => image.image)
          .toList();
      final resized = providers.cast<ResizeImage>();
      final backdrop = resized.singleWhere(
        (image) => image.width == playerBackdropDecodeSize,
      );
      final visible = resized.singleWhere((image) => image != backdrop);
      expect(visible.imageProvider, coverImageProviderForTrack(_firstTrack));
      expect(visible.width, 72 * tester.view.devicePixelRatio);
      expect(backdrop.imageProvider, visible.imageProvider);
      expect(backdrop.height, playerBackdropDecodeSize);
    },
  );

  testWidgets('stable backdrop renders exactly one opaque blurred base', (
    tester,
  ) async {
    await tester.pumpWidget(
      _harness(imageProviderOverride: const AssetImage('test-cover')),
    );

    expect(find.byKey(playerBackdropBaseLayerKey), findsOneWidget);
    expect(find.byKey(playerBackdropIncomingLayerKey), findsNothing);
    expect(_baseDescendant(_visual(_firstTrack)), findsOneWidget);
    expect(_backdropDescendant(find.byType(ImageFiltered)), findsOneWidget);
    expect(_backdropDescendant(find.byType(FadeTransition)), findsNothing);
    expect(find.byType(AnimatedSwitcher), findsNothing);
    expect(find.byKey(playerBackdropScrimKey), findsOneWidget);
    expect(find.byKey(playerBackdropPrimaryGlowKey), findsOneWidget);
    expect(find.byKey(playerBackdropAmbientGlowKey), findsOneWidget);
  });

  testWidgets('keeps live player content outside the backdrop paint boundary', (
    tester,
  ) async {
    const liveContentKey = ValueKey('live-player-content');
    await tester.pumpWidget(
      _harness(
        imageProviderOverride: const AssetImage('test-cover'),
        child: const SizedBox(key: liveContentKey),
      ),
    );

    final backdropBoundary = find.byKey(playerBackdropVisualBoundaryKey);
    expect(backdropBoundary, findsOneWidget);
    expect(
      find.descendant(
        of: backdropBoundary,
        matching: find.byKey(playerBackdropScrimKey),
      ),
      findsOneWidget,
    );
    expect(
      find.descendant(
        of: backdropBoundary,
        matching: find.byKey(liveContentKey),
      ),
      findsNothing,
    );
  });

  testWidgets(
    'transition keeps only incoming faded and both layers in bounds',
    (tester) async {
      const fakeProvider = AssetImage('test-cover');
      await tester.pumpWidget(
        _harness(track: _firstTrack, imageProviderOverride: fakeProvider),
      );
      final viewport = tester.getRect(
        find.byKey(playerBackdropVisualBoundaryKey),
      );
      await tester.pumpWidget(
        _harness(track: _secondTrack, imageProviderOverride: fakeProvider),
      );

      expect(_baseDescendant(_visual(_firstTrack)), findsOneWidget);
      expect(_incomingDescendant(_visual(_secondTrack)), findsOneWidget);
      expect(
        find.descendant(
          of: find.byKey(playerBackdropBaseLayerKey),
          matching: find.byType(FadeTransition),
        ),
        findsNothing,
      );
      expect(
        find.descendant(
          of: find.byKey(playerBackdropIncomingLayerKey),
          matching: find.byType(FadeTransition),
        ),
        findsOneWidget,
      );
      expect(_backdropDescendant(find.byType(ImageFiltered)), findsNWidgets(2));
      expect(tester.getRect(find.byKey(playerBackdropBaseLayerKey)), viewport);
      expect(
        tester.getRect(find.byKey(playerBackdropIncomingLayerKey)),
        viewport,
      );

      await tester.pump();
      await tester.pump(const Duration(milliseconds: 239));
      expect(find.byKey(playerBackdropIncomingLayerKey), findsOneWidget);
      await tester.pump(const Duration(milliseconds: 1));
      await tester.pump();
      expect(
        tester
            .widget<FadeTransition>(
              _incomingDescendant(find.byType(FadeTransition)),
            )
            .opacity
            .value,
        1,
      );
      await tester.pumpAndSettle();
      expect(find.byKey(playerBackdropIncomingLayerKey), findsNothing);
      expect(_baseDescendant(_visual(_secondTrack)), findsOneWidget);
    },
  );

  testWidgets('palette atmosphere follows the eased incoming opacity', (
    tester,
  ) async {
    const fakeProvider = AssetImage('test-cover');
    final basePalette = _fallbackPalette(Brightness.dark);
    await tester.pumpWidget(
      _harness(
        track: _firstTrack,
        palette: basePalette,
        imageProviderOverride: fakeProvider,
      ),
    );
    await tester.pumpWidget(
      _harness(
        track: _secondTrack,
        palette: _alternatePalette,
        imageProviderOverride: fakeProvider,
      ),
    );
    await tester.pump(const Duration(milliseconds: 60));

    final fade = tester.widget<FadeTransition>(
      _incomingDescendant(find.byType(FadeTransition)),
    );
    final expected = PlayerPalette.lerp(
      basePalette,
      _alternatePalette,
      fade.opacity.value,
    );
    final scrim = tester.widget<DecoratedBox>(
      find.byKey(playerBackdropScrimKey),
    );
    final gradient = (scrim.decoration as BoxDecoration).gradient!;
    expect(gradient.colors.first, expected.scrim.withValues(alpha: 0.28));
  });

  testWidgets('early retarget replaces only the incoming visual', (
    tester,
  ) async {
    const fakeProvider = AssetImage('test-cover');
    await tester.pumpWidget(
      _harness(track: _firstTrack, imageProviderOverride: fakeProvider),
    );
    await tester.pumpWidget(
      _harness(track: _secondTrack, imageProviderOverride: fakeProvider),
    );
    await tester.pump(const Duration(milliseconds: 12));
    final opacity = tester
        .widget<FadeTransition>(
          _incomingDescendant(find.byType(FadeTransition)),
        )
        .opacity
        .value;
    expect(opacity, lessThanOrEqualTo(0.20));

    await tester.pumpWidget(
      _harness(track: _thirdTrack, imageProviderOverride: fakeProvider),
    );

    expect(_baseDescendant(_visual(_firstTrack)), findsOneWidget);
    expect(_incomingDescendant(_visual(_thirdTrack)), findsOneWidget);
    expect(_visual(_secondTrack), findsNothing);
    expect(_backdropDescendant(find.byType(ImageFiltered)), findsNWidgets(2));
  });

  testWidgets('late retarget fast-finishes current then starts only latest', (
    tester,
  ) async {
    const fakeProvider = AssetImage('test-cover');
    await tester.pumpWidget(
      _harness(track: _firstTrack, imageProviderOverride: fakeProvider),
    );
    await tester.pumpWidget(
      _harness(track: _secondTrack, imageProviderOverride: fakeProvider),
    );
    await tester.pump(const Duration(milliseconds: 100));
    final opacity = tester
        .widget<FadeTransition>(
          _incomingDescendant(find.byType(FadeTransition)),
        )
        .opacity
        .value;
    expect(opacity, greaterThan(0.20));

    await tester.pumpWidget(
      _harness(track: _thirdTrack, imageProviderOverride: fakeProvider),
    );
    await tester.pumpWidget(
      _harness(track: _fourthTrack, imageProviderOverride: fakeProvider),
    );

    expect(_baseDescendant(_visual(_firstTrack)), findsOneWidget);
    expect(_incomingDescendant(_visual(_secondTrack)), findsOneWidget);
    expect(_visual(_thirdTrack), findsNothing);
    expect(_visual(_fourthTrack), findsNothing);
    _expectAtMostTwoBlurredLayers();

    await tester.pump(const Duration(milliseconds: 79));
    expect(_baseDescendant(_visual(_firstTrack)), findsOneWidget);
    expect(_incomingDescendant(_visual(_secondTrack)), findsOneWidget);
    _expectAtMostTwoBlurredLayers();

    await tester.pump(const Duration(milliseconds: 2));
    expect(_baseDescendant(_visual(_secondTrack)), findsOneWidget);
    expect(_incomingDescendant(_visual(_fourthTrack)), findsOneWidget);
    expect(_visual(_thirdTrack), findsNothing);
    _expectAtMostTwoBlurredLayers();

    await tester.pumpAndSettle();
    expect(_baseDescendant(_visual(_fourthTrack)), findsOneWidget);
    expect(find.byKey(playerBackdropIncomingLayerKey), findsNothing);
  });

  testWidgets('retarget to base reverses without a third visual', (
    tester,
  ) async {
    const fakeProvider = AssetImage('test-cover');
    await tester.pumpWidget(
      _harness(track: _firstTrack, imageProviderOverride: fakeProvider),
    );
    await tester.pumpWidget(
      _harness(track: _secondTrack, imageProviderOverride: fakeProvider),
    );
    await tester.pump(const Duration(milliseconds: 100));
    await tester.pumpWidget(
      _harness(track: _firstTrack, imageProviderOverride: fakeProvider),
    );

    expect(_baseDescendant(_visual(_firstTrack)), findsOneWidget);
    expect(_incomingDescendant(_visual(_secondTrack)), findsOneWidget);
    _expectAtMostTwoBlurredLayers();

    await tester.pumpAndSettle();
    expect(_baseDescendant(_visual(_firstTrack)), findsOneWidget);
    expect(find.byKey(playerBackdropIncomingLayerKey), findsNothing);
    expect(_backdropDescendant(find.byType(ImageFiltered)), findsOneWidget);
  });

  testWidgets('twenty rapid targets never render more than two visuals', (
    tester,
  ) async {
    const fakeProvider = AssetImage('test-cover');
    final tracks = List.generate(
      20,
      (index) => Track(
        id: 'rapid-$index',
        title: 'Rapid $index',
        coverUrl: 'covers/rapid-$index.jpg',
      ),
    );
    await tester.pumpWidget(
      _harness(track: tracks.first, imageProviderOverride: fakeProvider),
    );

    for (final target in tracks.skip(1)) {
      await tester.pumpWidget(
        _harness(track: target, imageProviderOverride: fakeProvider),
      );
      await tester.pump(const Duration(milliseconds: 8));
      _expectAtMostTwoBlurredLayers();
    }

    await tester.pumpAndSettle();
    expect(_baseDescendant(_visual(tracks.last)), findsOneWidget);
    expect(find.byKey(playerBackdropIncomingLayerKey), findsNothing);
    expect(_backdropDescendant(find.byType(ImageFiltered)), findsOneWidget);
  });

  testWidgets('same artwork and brightness updates without a transition', (
    tester,
  ) async {
    const fakeProvider = AssetImage('test-cover');
    await tester.pumpWidget(
      _harness(track: _firstTrack, imageProviderOverride: fakeProvider),
    );
    await tester.pumpWidget(
      _harness(
        track: _sameArtworkTrack,
        palette: _alternatePalette,
        imageProviderOverride: fakeProvider,
      ),
    );

    expect(find.byKey(playerBackdropIncomingLayerKey), findsNothing);
    expect(_backdropDescendant(find.byType(FadeTransition)), findsNothing);
    expect(_backdropDescendant(find.byType(ImageFiltered)), findsOneWidget);
    final scrim = tester.widget<DecoratedBox>(
      find.byKey(playerBackdropScrimKey),
    );
    final gradient = (scrim.decoration as BoxDecoration).gradient!;
    expect(
      gradient.colors.first,
      _alternatePalette.scrim.withValues(alpha: 0.28),
    );
  });

  testWidgets('reduced motion atomically replaces an active transition', (
    tester,
  ) async {
    const fakeProvider = AssetImage('test-cover');
    await tester.pumpWidget(
      _harness(track: _firstTrack, imageProviderOverride: fakeProvider),
    );
    await tester.pumpWidget(
      _harness(track: _secondTrack, imageProviderOverride: fakeProvider),
    );
    await tester.pump(const Duration(milliseconds: 100));
    await tester.pumpWidget(
      _harness(
        track: _thirdTrack,
        disableAnimations: true,
        imageProviderOverride: fakeProvider,
      ),
    );

    expect(_visual(_firstTrack), findsNothing);
    expect(_visual(_secondTrack), findsNothing);
    expect(_baseDescendant(_visual(_thirdTrack)), findsOneWidget);
    expect(find.byKey(playerBackdropIncomingLayerKey), findsNothing);
    expect(_backdropDescendant(find.byType(FadeTransition)), findsNothing);
    expect(_backdropDescendant(find.byType(ImageFiltered)), findsOneWidget);
  });

  testWidgets(
    'enabling reduced motion promotes the same prepared target atomically',
    (tester) async {
      const fakeProvider = AssetImage('test-cover');
      await tester.pumpWidget(
        _harness(track: _firstTrack, imageProviderOverride: fakeProvider),
      );
      await tester.pumpWidget(
        _harness(track: _secondTrack, imageProviderOverride: fakeProvider),
      );
      await tester.pump(const Duration(milliseconds: 100));
      expect(find.byKey(playerBackdropIncomingLayerKey), findsOneWidget);

      await tester.pumpWidget(
        _harness(
          track: _secondTrack,
          disableAnimations: true,
          imageProviderOverride: fakeProvider,
        ),
      );

      expect(_visual(_firstTrack), findsNothing);
      expect(_baseDescendant(_visual(_secondTrack)), findsOneWidget);
      expect(find.byKey(playerBackdropIncomingLayerKey), findsNothing);
      expect(_backdropDescendant(find.byType(FadeTransition)), findsNothing);
      expect(_backdropDescendant(find.byType(ImageFiltered)), findsOneWidget);
      await tester.pump(const Duration(milliseconds: 300));
      expect(_baseDescendant(_visual(_secondTrack)), findsOneWidget);
    },
  );

  testWidgets(
    'reduced motion promotes latest pending and restored motion transitions',
    (tester) async {
      const fakeProvider = AssetImage('test-cover');
      await tester.pumpWidget(
        _harness(track: _firstTrack, imageProviderOverride: fakeProvider),
      );
      await tester.pumpWidget(
        _harness(track: _secondTrack, imageProviderOverride: fakeProvider),
      );
      await tester.pump(const Duration(milliseconds: 100));
      await tester.pumpWidget(
        _harness(track: _thirdTrack, imageProviderOverride: fakeProvider),
      );
      await tester.pumpWidget(
        _harness(track: _fourthTrack, imageProviderOverride: fakeProvider),
      );

      await tester.pumpWidget(
        _harness(
          track: _fourthTrack,
          disableAnimations: true,
          imageProviderOverride: fakeProvider,
        ),
      );
      expect(_baseDescendant(_visual(_fourthTrack)), findsOneWidget);
      expect(find.byKey(playerBackdropIncomingLayerKey), findsNothing);
      expect(_backdropDescendant(find.byType(ImageFiltered)), findsOneWidget);

      await tester.pumpWidget(
        _harness(
          track: _fourthTrack,
          disableAnimations: false,
          imageProviderOverride: fakeProvider,
        ),
      );
      await tester.pumpWidget(
        _harness(track: _firstTrack, imageProviderOverride: fakeProvider),
      );
      expect(_baseDescendant(_visual(_fourthTrack)), findsOneWidget);
      expect(_incomingDescendant(_visual(_firstTrack)), findsOneWidget);
      expect(_backdropDescendant(find.byType(FadeTransition)), findsOneWidget);

      await tester.pump(const Duration(milliseconds: 239));
      expect(find.byKey(playerBackdropIncomingLayerKey), findsOneWidget);
      await tester.pumpAndSettle();
      expect(_baseDescendant(_visual(_firstTrack)), findsOneWidget);
      expect(find.byKey(playerBackdropIncomingLayerKey), findsNothing);
    },
  );

  testWidgets('missing artwork renders brand fallback without an image', (
    tester,
  ) async {
    await tester.pumpWidget(_harness(track: null));

    expect(find.byKey(playerBackdropFallbackKey), findsOneWidget);
    expect(find.byType(Image), findsNothing);
    expect(find.text('content'), findsOneWidget);
  });

  testWidgets('image failure resolves to the branded backdrop fallback', (
    tester,
  ) async {
    await tester.pumpWidget(
      _harness(imageProviderOverride: const AssetImage('missing-test-cover')),
    );
    await tester.pump();

    expect(find.byKey(playerBackdropImageFallbackKey), findsOneWidget);
  });
}
