import 'dart:async';
import 'dart:math' as math;

import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:follow/core/network/cover_image_provider.dart';
import 'package:follow/core/theme/follow_theme_tokens.dart';
import 'package:follow/core/theme/player_palette.dart';
import 'package:follow/data/models/track.dart';
import 'package:follow/shared/widgets/player/player_aurora_background.dart';

const _trackA = Track(id: 'track-a', title: 'A', coverUrl: 'covers/a.jpg');
const _trackA2 = Track(id: 'track-a-2', title: 'A2', coverUrl: 'covers/a.jpg');
const _trackB = Track(id: 'track-b', title: 'B', coverUrl: 'covers/b.jpg');
const _trackC = Track(id: 'track-c', title: 'C', coverUrl: 'covers/c.jpg');

const _providerA = AssetImage('provider-a');
const _providerA2 = AssetImage('provider-a-2');
const _providerB = AssetImage('provider-b');
const _providerC = AssetImage('provider-c');

const _alternatePalette = PlayerPalette(
  primaryControl: Color(0xFFACE8DE),
  onPrimaryControl: Color(0xFF10201C),
  secondary: Color(0xFFFF8FA3),
  ambient: Color(0xFF72DDF7),
  progress: Color(0xFFFF8FA3),
  glow: Color(0xFF72DDF7),
  scrim: Color(0xFF191025),
);

PlayerPalette _palette(Brightness brightness) => PlayerPalette.fallback(
  brightness: brightness,
  tokens: brightness == Brightness.dark
      ? FollowThemeTokens.dark
      : FollowThemeTokens.light,
);

String _identity(Track track, Brightness brightness) =>
    '${brightness.name}|${coverImageIdentityForTrack(track)!}';

Finder _visual(Track track, {Brightness brightness = Brightness.dark}) =>
    find.byKey(playerBackdropVisualKey(_identity(track, brightness)));

Finder _baseDescendant(Finder matching) => find.descendant(
  of: find.byKey(playerBackdropBaseLayerKey),
  matching: matching,
);

Finder _incomingDescendant(Finder matching) => find.descendant(
  of: find.byKey(playerBackdropIncomingLayerKey),
  matching: matching,
);

String _providerName(ImageProvider<Object> provider) {
  final unwrapped = provider is ResizeImage ? provider.imageProvider : provider;
  return switch (unwrapped) {
    AssetImage(:final assetName) => assetName,
    _ => unwrapped.toString(),
  };
}

class _ControlledImageReadiness {
  final calls = <ImageProvider<Object>>[];
  final _pending = <String, Completer<bool>>{};

  Future<bool> call(ImageProvider<Object> provider) {
    calls.add(provider);
    final name = _providerName(provider);
    final completer = Completer<bool>();
    _pending[name] = completer;
    return completer.future;
  }

  int callsFor(String providerName) =>
      calls.where((provider) => _providerName(provider) == providerName).length;

  void succeed(String providerName) {
    _pending.remove(providerName)!.complete(true);
  }

  void fail(String providerName) {
    _pending
        .remove(providerName)!
        .completeError(StateError('$providerName failed'));
  }
}

class _PendingImageProvider extends ImageProvider<_PendingImageProvider> {
  _PendingImageProvider() : _firstFrame = Completer<ImageInfo>();

  final Completer<ImageInfo> _firstFrame;
  var loadCount = 0;

  void fail() {
    _firstFrame.completeError(StateError('first frame failed'));
  }

  @override
  Future<_PendingImageProvider> obtainKey(ImageConfiguration configuration) {
    return SynchronousFuture<_PendingImageProvider>(this);
  }

  @override
  ImageStreamCompleter loadImage(
    _PendingImageProvider key,
    ImageDecoderCallback decode,
  ) {
    loadCount++;
    return OneFrameImageStreamCompleter(_firstFrame.future);
  }
}

class _CountingPendingImageProvider
    extends ImageProvider<_CountingPendingImageProvider> {
  var loadCount = 0;
  var lastListenerRemovedCount = 0;

  @override
  Future<_CountingPendingImageProvider> obtainKey(
    ImageConfiguration configuration,
  ) => SynchronousFuture<_CountingPendingImageProvider>(this);

  @override
  ImageStreamCompleter loadImage(
    _CountingPendingImageProvider key,
    ImageDecoderCallback decode,
  ) {
    loadCount++;
    final completer = OneFrameImageStreamCompleter(
      Completer<ImageInfo>().future,
    );
    completer.addOnLastListenerRemovedCallback(
      () => lastListenerRemovedCount++,
    );
    return completer;
  }
}

class _CountingResizeImage extends ResizeImage {
  _CountingResizeImage(this.source)
    : super(
        source,
        width: playerBackdropDecodeSize,
        height: playerBackdropDecodeSize,
      );

  final _CountingPendingImageProvider source;
  final _resolveCounter = _MutableCounter();

  int get resolveCount => _resolveCounter.value;

  @override
  ImageStream createStream(ImageConfiguration configuration) {
    _resolveCounter.value++;
    return super.createStream(configuration);
  }
}

class _MutableCounter {
  var value = 0;
}

class _ControlledPreparations {
  final handles = <_ControlledPreparation>[];
  var activeCount = 0;
  var maxActiveCount = 0;

  PlayerBackdropImagePreparation call(ImageProvider<Object> provider) {
    final handle = _ControlledPreparation(this, provider);
    handles.add(handle);
    activeCount++;
    maxActiveCount = math.max(maxActiveCount, activeCount);
    return handle;
  }

  void finishActive() {
    activeCount--;
  }
}

class _ControlledPreparation implements PlayerBackdropImagePreparation {
  _ControlledPreparation(this.owner, this.provider);

  final _ControlledPreparations owner;
  final ImageProvider<Object> provider;
  final _completed = Completer<bool>();
  var active = true;
  var canceled = false;
  var completedAfterCancel = false;

  @override
  Future<bool> get completed => _completed.future;

  @override
  void cancel() {
    if (!active) return;
    active = false;
    canceled = true;
    owner.finishActive();
    _completed.complete(false);
  }

  void succeed() {
    if (!active) {
      completedAfterCancel = true;
      return;
    }
    active = false;
    owner.finishActive();
    _completed.complete(true);
  }
}

Widget _harness({
  required Track track,
  required bool paletteReady,
  required _ControlledImageReadiness readiness,
  ImageProvider<Object>? imageProviderOverride,
  Brightness brightness = Brightness.dark,
  PlayerPalette? palette,
  PlayerBackdropImageCacheReady? imageCacheReadyOverride,
  PlayerBackdropImagePreparationFactory? imagePreparationOverride,
}) {
  final tokens = brightness == Brightness.dark
      ? FollowThemeTokens.dark
      : FollowThemeTokens.light;
  return MaterialApp(
    theme: ThemeData(brightness: brightness, extensions: [tokens]),
    home: PlayerAuroraBackground(
      track: track,
      palette: palette ?? _palette(brightness),
      paletteReady: paletteReady,
      imageProviderOverride: imageProviderOverride,
      imageReadyOverride: readiness.call,
      imageCacheReadyOverride: imageCacheReadyOverride ?? (_) => true,
      imagePreparationOverride: imagePreparationOverride,
      child: const SizedBox.expand(),
    ),
  );
}

Widget _defaultReadinessHarness({
  required Track track,
  required ImageProvider<Object> imageProviderOverride,
  bool paletteReady = true,
}) {
  return MaterialApp(
    theme: ThemeData(
      brightness: Brightness.dark,
      extensions: const [FollowThemeTokens.dark],
    ),
    home: PlayerAuroraBackground(
      track: track,
      palette: _palette(Brightness.dark),
      paletteReady: paletteReady,
      imageProviderOverride: imageProviderOverride,
      child: const SizedBox.expand(),
    ),
  );
}

Widget _productionBackdropHarness({
  required Track track,
  required ImageProvider<Object> backdropProvider,
  bool paletteReady = true,
}) {
  return MaterialApp(
    theme: ThemeData(
      brightness: Brightness.dark,
      extensions: const [FollowThemeTokens.dark],
    ),
    home: PlayerAuroraBackground(
      track: track,
      palette: _palette(Brightness.dark),
      paletteReady: paletteReady,
      backdropImageProviderOverride: backdropProvider,
      child: const SizedBox.expand(),
    ),
  );
}

void _clearGlobalImageCacheAfterTest() {
  addTearDown(() {
    PaintingBinding.instance.imageCache.clear();
    PaintingBinding.instance.imageCache.clearLiveImages();
  });
}

Future<void> _pumpReadyA(
  WidgetTester tester,
  _ControlledImageReadiness readiness, {
  PlayerBackdropImageCacheReady? imageCacheReadyOverride,
}) async {
  await tester.pumpWidget(
    _harness(
      track: _trackA,
      paletteReady: true,
      readiness: readiness,
      imageProviderOverride: _providerA,
      imageCacheReadyOverride: imageCacheReadyOverride,
    ),
  );
  expect(readiness.callsFor('provider-a'), 1);
  readiness.succeed('provider-a');
  await tester.pump();
  await tester.pumpAndSettle();
  expect(_baseDescendant(_visual(_trackA)), findsOneWidget);
}

Future<void> _flushReadinessCompletion(WidgetTester tester) async {
  await tester.pump();
  await tester.pump();
}

void main() {
  testWidgets('rapid targets resolve only the latest after the debounce', (
    tester,
  ) async {
    _clearGlobalImageCacheAfterTest();
    final providerB = _CountingResizeImage(_CountingPendingImageProvider());
    final providerC = _CountingResizeImage(_CountingPendingImageProvider());
    final providerD = _CountingResizeImage(_CountingPendingImageProvider());

    await tester.pumpWidget(
      _defaultReadinessHarness(
        track: _trackB,
        imageProviderOverride: providerB,
      ),
    );
    await tester.pump(const Duration(milliseconds: 10));
    await tester.pumpWidget(
      _defaultReadinessHarness(
        track: _trackC,
        imageProviderOverride: providerC,
      ),
    );
    await tester.pump(const Duration(milliseconds: 10));
    await tester.pumpWidget(
      _defaultReadinessHarness(
        track: _trackA,
        imageProviderOverride: providerD,
      ),
    );

    await tester.pump(const Duration(milliseconds: 47));
    expect(providerB.resolveCount, 0);
    expect(providerC.resolveCount, 0);
    expect(providerD.resolveCount, 0);

    await tester.pump(const Duration(milliseconds: 1));
    expect(providerB.resolveCount, 0);
    expect(providerB.source.loadCount, 0);
    expect(providerC.resolveCount, 0);
    expect(providerC.source.loadCount, 0);
    expect(providerD.resolveCount, 1);
    expect(providerD.source.loadCount, 1);
  });

  testWidgets('dispose cancels a pending debounce before resolve', (
    tester,
  ) async {
    _clearGlobalImageCacheAfterTest();
    final provider = _CountingResizeImage(_CountingPendingImageProvider());
    await tester.pumpWidget(
      _defaultReadinessHarness(track: _trackB, imageProviderOverride: provider),
    );

    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump(const Duration(milliseconds: 60));

    expect(provider.resolveCount, 0);
    expect(provider.source.loadCount, 0);
  });

  testWidgets('palette not ready cancels a pending debounce before resolve', (
    tester,
  ) async {
    _clearGlobalImageCacheAfterTest();
    final provider = _CountingResizeImage(_CountingPendingImageProvider());
    await tester.pumpWidget(
      _defaultReadinessHarness(track: _trackB, imageProviderOverride: provider),
    );

    await tester.pumpWidget(
      _defaultReadinessHarness(
        track: _trackB,
        imageProviderOverride: provider,
        paletteReady: false,
      ),
    );
    await tester.pump(const Duration(milliseconds: 60));

    expect(provider.resolveCount, 0);
    expect(provider.source.loadCount, 0);
  });

  testWidgets('cancel evicts a production backdrop while it is still pending', (
    tester,
  ) async {
    _clearGlobalImageCacheAfterTest();
    final providerB = _CountingResizeImage(_CountingPendingImageProvider());
    final providerC = _CountingResizeImage(_CountingPendingImageProvider());
    final keyB = await providerB.obtainKey(ImageConfiguration.empty);

    await tester.pumpWidget(
      _productionBackdropHarness(track: _trackB, backdropProvider: providerB),
    );
    await tester.pump(playerBackdropImagePrepareDebounce);
    expect(providerB.resolveCount, 1);
    expect(providerB.source.loadCount, 1);
    expect(
      PaintingBinding.instance.imageCache.statusForKey(keyB).pending,
      isTrue,
    );

    await tester.pumpWidget(
      _productionBackdropHarness(track: _trackC, backdropProvider: providerC),
    );

    expect(
      PaintingBinding.instance.imageCache.statusForKey(keyB).pending,
      isFalse,
    );
    expect(providerB.source.lastListenerRemovedCount, 1);
    expect(providerC.resolveCount, 0);
  });

  testWidgets('cancel never globally evicts a shared override provider', (
    tester,
  ) async {
    _clearGlobalImageCacheAfterTest();
    final providerB = _CountingResizeImage(_CountingPendingImageProvider());
    final providerC = _CountingResizeImage(_CountingPendingImageProvider());
    final keyB = await providerB.obtainKey(ImageConfiguration.empty);

    await tester.pumpWidget(
      _defaultReadinessHarness(
        track: _trackB,
        imageProviderOverride: providerB,
      ),
    );
    await tester.pump(playerBackdropImagePrepareDebounce);
    expect(
      PaintingBinding.instance.imageCache.statusForKey(keyB).pending,
      isTrue,
    );

    await tester.pumpWidget(
      _defaultReadinessHarness(
        track: _trackC,
        imageProviderOverride: providerC,
      ),
    );

    expect(
      PaintingBinding.instance.imageCache.statusForKey(keyB).pending,
      isTrue,
    );
    expect(providerB.source.lastListenerRemovedCount, 0);
    expect(providerC.resolveCount, 0);
  });

  testWidgets('passes an override provider to readiness without resizing it', (
    tester,
  ) async {
    final readiness = _ControlledImageReadiness();
    await tester.pumpWidget(
      _harness(
        track: _trackA,
        paletteReady: true,
        readiness: readiness,
        imageProviderOverride: _providerA,
      ),
    );

    expect(readiness.calls, hasLength(1));
    expect(readiness.calls.single, same(_providerA));
    expect(readiness.calls.single, isNot(isA<ResizeImage>()));
  });

  testWidgets('default readiness keeps an override pending until first frame', (
    tester,
  ) async {
    final provider = _PendingImageProvider();
    addTearDown(() {
      PaintingBinding.instance.imageCache.clear();
      PaintingBinding.instance.imageCache.clearLiveImages();
    });

    await tester.pumpWidget(
      MaterialApp(
        theme: ThemeData(
          brightness: Brightness.dark,
          extensions: const [FollowThemeTokens.dark],
        ),
        home: PlayerAuroraBackground(
          track: _trackA,
          palette: _palette(Brightness.dark),
          paletteReady: true,
          imageProviderOverride: provider,
          child: const SizedBox.expand(),
        ),
      ),
    );
    await tester.pump();

    expect(provider.loadCount, 0);
    expect(_visual(_trackA), findsNothing);
    expect(find.byKey(playerBackdropIncomingLayerKey), findsNothing);
    expect(find.byKey(playerBackdropFallbackKey), findsOneWidget);

    await tester.pump(const Duration(milliseconds: 47));
    expect(provider.loadCount, 0);
    await tester.pump(const Duration(milliseconds: 1));
    expect(provider.loadCount, 1);

    provider.fail();
    await tester.pump();
    await tester.pump();
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('publishes only after palette and first image frame are ready', (
    tester,
  ) async {
    final readiness = _ControlledImageReadiness();
    await _pumpReadyA(tester, readiness);

    await tester.pumpWidget(
      _harness(
        track: _trackB,
        paletteReady: false,
        readiness: readiness,
        imageProviderOverride: _providerB,
      ),
    );
    expect(readiness.callsFor('provider-b'), 0);
    expect(_visual(_trackB), findsNothing);
    expect(_baseDescendant(_visual(_trackA)), findsOneWidget);

    await tester.pumpWidget(
      _harness(
        track: _trackB,
        paletteReady: true,
        readiness: readiness,
        imageProviderOverride: _providerB,
      ),
    );
    expect(readiness.callsFor('provider-b'), 1);
    expect(_visual(_trackB), findsNothing);

    readiness.succeed('provider-b');
    await _flushReadinessCompletion(tester);
    expect(_baseDescendant(_visual(_trackA)), findsOneWidget);
    expect(_incomingDescendant(_visual(_trackB)), findsOneWidget);
    await tester.pumpAndSettle();
    expect(_baseDescendant(_visual(_trackB)), findsOneWidget);
  });

  testWidgets('stale B completion cannot overwrite ready C', (tester) async {
    final readiness = _ControlledImageReadiness();
    await _pumpReadyA(tester, readiness);

    await tester.pumpWidget(
      _harness(
        track: _trackB,
        paletteReady: true,
        readiness: readiness,
        imageProviderOverride: _providerB,
      ),
    );
    await tester.pumpWidget(
      _harness(
        track: _trackC,
        paletteReady: true,
        readiness: readiness,
        imageProviderOverride: _providerC,
      ),
    );

    readiness.succeed('provider-c');
    await _flushReadinessCompletion(tester);
    expect(_baseDescendant(_visual(_trackA)), findsOneWidget);
    expect(_incomingDescendant(_visual(_trackC)), findsOneWidget);
    expect(_visual(_trackB), findsNothing);

    readiness.succeed('provider-b');
    await _flushReadinessCompletion(tester);
    expect(_visual(_trackB), findsNothing);
    expect(_incomingDescendant(_visual(_trackC)), findsOneWidget);

    await tester.pumpAndSettle();
    expect(_baseDescendant(_visual(_trackC)), findsOneWidget);
    expect(_visual(_trackB), findsNothing);
  });

  testWidgets('rapid B to C cancels B before C starts and keeps one active', (
    tester,
  ) async {
    final readiness = _ControlledImageReadiness();
    final preparations = _ControlledPreparations();
    await _pumpReadyA(tester, readiness);

    await tester.pumpWidget(
      _harness(
        track: _trackB,
        paletteReady: true,
        readiness: readiness,
        imageProviderOverride: _providerB,
        imagePreparationOverride: preparations.call,
      ),
    );
    final preparingB = preparations.handles.single;
    expect(preparingB.provider, same(_providerB));
    expect(preparations.activeCount, 1);

    await tester.pumpWidget(
      _harness(
        track: _trackC,
        paletteReady: true,
        readiness: readiness,
        imageProviderOverride: _providerC,
        imagePreparationOverride: preparations.call,
      ),
    );
    final preparingC = preparations.handles.last;

    expect(preparingB.canceled, isTrue);
    expect(preparations.activeCount, 1);
    expect(preparations.maxActiveCount, 1);
    expect(preparingC.provider, same(_providerC));

    preparingB.succeed();
    await tester.pump();
    expect(preparingB.completedAfterCancel, isTrue);
    expect(_visual(_trackB), findsNothing);

    preparingC.succeed();
    await _flushReadinessCompletion(tester);
    expect(_incomingDescendant(_visual(_trackC)), findsOneWidget);
    expect(_visual(_trackB), findsNothing);
  });

  testWidgets('dispose cancels the active image preparation', (tester) async {
    final readiness = _ControlledImageReadiness();
    final preparations = _ControlledPreparations();
    await tester.pumpWidget(
      _harness(
        track: _trackB,
        paletteReady: true,
        readiness: readiness,
        imageProviderOverride: _providerB,
        imagePreparationOverride: preparations.call,
      ),
    );
    final preparingB = preparations.handles.single;
    expect(preparations.activeCount, 1);

    await tester.pumpWidget(const SizedBox.shrink());

    expect(preparingB.canceled, isTrue);
    expect(preparations.activeCount, 0);
  });

  testWidgets('palette not ready cancels the active image preparation', (
    tester,
  ) async {
    final readiness = _ControlledImageReadiness();
    final preparations = _ControlledPreparations();
    await tester.pumpWidget(
      _harness(
        track: _trackB,
        paletteReady: true,
        readiness: readiness,
        imageProviderOverride: _providerB,
        imagePreparationOverride: preparations.call,
      ),
    );
    final preparingB = preparations.handles.single;

    await tester.pumpWidget(
      _harness(
        track: _trackB,
        paletteReady: false,
        readiness: readiness,
        imageProviderOverride: _providerB,
        imagePreparationOverride: preparations.call,
      ),
    );

    expect(preparingB.canceled, isTrue);
    expect(preparations.activeCount, 0);
    expect(preparations.handles, hasLength(1));
    expect(_visual(_trackB), findsNothing);
  });

  testWidgets('pending latest image leaves the opaque base untouched', (
    tester,
  ) async {
    final readiness = _ControlledImageReadiness();
    await _pumpReadyA(tester, readiness);

    await tester.pumpWidget(
      _harness(
        track: _trackB,
        paletteReady: true,
        readiness: readiness,
        imageProviderOverride: _providerB,
      ),
    );

    expect(_baseDescendant(_visual(_trackA)), findsOneWidget);
    expect(find.byKey(playerBackdropIncomingLayerKey), findsNothing);
    expect(_visual(_trackB), findsNothing);
    expect(
      find.descendant(
        of: find.byKey(playerBackdropBaseLayerKey),
        matching: find.byType(FadeTransition),
      ),
      findsNothing,
    );
    expect(find.byType(ImageFiltered), findsOneWidget);
  });

  testWidgets('image failure publishes one branded fallback bundle', (
    tester,
  ) async {
    final readiness = _ControlledImageReadiness();
    await _pumpReadyA(tester, readiness);

    await tester.pumpWidget(
      _harness(
        track: _trackB,
        paletteReady: true,
        readiness: readiness,
        imageProviderOverride: _providerB,
      ),
    );
    readiness.fail('provider-b');
    await _flushReadinessCompletion(tester);

    expect(_baseDescendant(_visual(_trackA)), findsOneWidget);
    expect(_incomingDescendant(_visual(_trackB)), findsOneWidget);
    expect(
      _incomingDescendant(find.byKey(playerBackdropFallbackKey)),
      findsOneWidget,
    );
    expect(
      find.descendant(
        of: find.byKey(playerBackdropBaseLayerKey),
        matching: find.byType(FadeTransition),
      ),
      findsNothing,
    );

    await tester.pumpAndSettle();
    expect(_baseDescendant(_visual(_trackB)), findsOneWidget);
    expect(find.byKey(playerBackdropIncomingLayerKey), findsNothing);
    expect(find.byKey(playerBackdropFallbackKey), findsOneWidget);
  });

  testWidgets('same ready cover identity reuses its prepared image', (
    tester,
  ) async {
    final readiness = _ControlledImageReadiness();
    await _pumpReadyA(tester, readiness);

    await tester.pumpWidget(
      _harness(
        track: _trackA2,
        paletteReady: true,
        readiness: readiness,
        imageProviderOverride: _providerA,
        palette: _alternatePalette,
      ),
    );

    expect(readiness.calls, hasLength(1));
    expect(find.byKey(playerBackdropIncomingLayerKey), findsNothing);
    expect(_baseDescendant(_visual(_trackA2)), findsOneWidget);
    final scrim = tester.widget<DecoratedBox>(
      find.byKey(playerBackdropScrimKey),
    );
    final gradient = (scrim.decoration as BoxDecoration).gradient!;
    expect(
      gradient.colors.first,
      _alternatePalette.scrim.withValues(alpha: 0.28),
    );
  });

  testWidgets('same identity with a new provider prepares and renders it', (
    tester,
  ) async {
    final readiness = _ControlledImageReadiness();
    await _pumpReadyA(tester, readiness);

    await tester.pumpWidget(
      _harness(
        track: _trackA2,
        paletteReady: true,
        readiness: readiness,
        imageProviderOverride: _providerA2,
      ),
    );

    expect(readiness.callsFor('provider-a-2'), 1);
    expect(_baseDescendant(_visual(_trackA2)), findsOneWidget);
    readiness.succeed('provider-a-2');
    await _flushReadinessCompletion(tester);

    final rendered = tester.widget<Image>(
      _baseDescendant(find.byKey(playerBackdropBlurKey)),
    );
    expect(rendered.image, same(_providerA2));
  });

  testWidgets('evicted ready cover waits for image readiness again', (
    tester,
  ) async {
    final readiness = _ControlledImageReadiness();
    var cacheResident = true;
    bool cacheReady(ImageProvider<Object> _) => cacheResident;
    await _pumpReadyA(tester, readiness, imageCacheReadyOverride: cacheReady);

    await tester.pumpWidget(
      _harness(
        track: _trackB,
        paletteReady: true,
        readiness: readiness,
        imageProviderOverride: _providerB,
        imageCacheReadyOverride: cacheReady,
      ),
    );
    readiness.succeed('provider-b');
    await _flushReadinessCompletion(tester);
    await tester.pumpAndSettle();
    expect(_baseDescendant(_visual(_trackB)), findsOneWidget);

    cacheResident = false;
    await tester.pumpWidget(
      _harness(
        track: _trackA2,
        paletteReady: true,
        readiness: readiness,
        imageProviderOverride: _providerA2,
        imageCacheReadyOverride: cacheReady,
      ),
    );

    expect(readiness.callsFor('provider-a-2'), 1);
    expect(_baseDescendant(_visual(_trackB)), findsOneWidget);
    expect(_visual(_trackA2), findsNothing);

    readiness.succeed('provider-a-2');
    await _flushReadinessCompletion(tester);
    expect(_incomingDescendant(_visual(_trackA2)), findsOneWidget);
  });

  testWidgets('cached image still waits for a new brightness palette', (
    tester,
  ) async {
    final readiness = _ControlledImageReadiness();
    await _pumpReadyA(tester, readiness);

    await tester.pumpWidget(
      _harness(
        track: _trackA2,
        paletteReady: false,
        readiness: readiness,
        imageProviderOverride: _providerA,
        brightness: Brightness.light,
      ),
    );
    await tester.pumpAndSettle();
    expect(readiness.calls, hasLength(1));
    expect(_visual(_trackA2, brightness: Brightness.light), findsNothing);
    expect(_baseDescendant(_visual(_trackA)), findsOneWidget);

    await tester.pumpWidget(
      _harness(
        track: _trackA2,
        paletteReady: true,
        readiness: readiness,
        imageProviderOverride: _providerA,
        brightness: Brightness.light,
      ),
    );
    await tester.pump();
    expect(readiness.calls, hasLength(1));
    expect(
      _incomingDescendant(_visual(_trackA2, brightness: Brightness.light)),
      findsOneWidget,
    );
  });

  testWidgets('backdrop prepares the decode-bounded provider', (tester) async {
    final readiness = _ControlledImageReadiness();
    await tester.pumpWidget(
      _harness(track: _trackA, paletteReady: true, readiness: readiness),
    );

    expect(readiness.calls, hasLength(1));
    final provider = readiness.calls.single;
    expect(provider, isA<ResizeImage>());
    final resized = provider as ResizeImage;
    expect(resized.width, playerBackdropDecodeSize);
    expect(resized.height, playerBackdropDecodeSize);
    expect(resized.imageProvider, coverImageProviderForTrack(_trackA));

    final visibleCoverProvider = coverImageProviderForTrack(_trackA);
    expect(visibleCoverProvider, isA<CachedNetworkImageProvider>());
    expect(visibleCoverProvider, isNot(isA<ResizeImage>()));
  });
}
