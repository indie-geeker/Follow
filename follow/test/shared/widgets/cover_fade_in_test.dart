import 'dart:async';
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:follow/shared/widgets/cover_fade_in.dart';

/// A cover that arrives when the test says so.
class _Cover extends ImageProvider<_Cover> {
  final _image = Completer<ImageInfo>();

  void arrive(ui.Image image) =>
      _image.complete(ImageInfo(image: image.clone()));

  @override
  Future<_Cover> obtainKey(ImageConfiguration configuration) =>
      SynchronousFuture(this);

  @override
  ImageStreamCompleter loadImage(_Cover key, ImageDecoderCallback decode) =>
      OneFrameImageStreamCompleter(_image.future);
}

const _placeholder = ValueKey('placeholder');

void main() {
  // Decoding needs the real clock, which a widget test does not run on.
  late ui.Image image;
  setUpAll(() async => image = await createTestImage(width: 8, height: 8));

  Widget page(ImageProvider cover, {bool reduceMotion = false}) => MaterialApp(
    home: MediaQuery(
      data: MediaQueryData(disableAnimations: reduceMotion),
      child: Center(
        child: Image(
          image: cover,
          width: 80,
          height: 80,
          frameBuilder: fadeInCover(
            placeholder: const ColoredBox(
              key: _placeholder,
              color: Colors.teal,
            ),
          ),
        ),
      ),
    ),
  );

  Finder fade() => find.descendant(
    of: find.byType(Image),
    matching: find.byType(FadeTransition),
  );
  double opacity(WidgetTester tester) =>
      tester.widget<FadeTransition>(fade()).opacity.value;

  testWidgets('a loaded cover fades in over its placeholder', (tester) async {
    final cover = _Cover();
    await tester.pumpWidget(page(cover));
    expect(find.byKey(_placeholder), findsOneWidget);
    expect(fade(), findsNothing);

    cover.arrive(image);
    await tester.pump();
    await tester.pump();
    expect(opacity(tester), 0);
    await tester.pump(const Duration(milliseconds: 100));
    expect(opacity(tester), inExclusiveRange(0, 1));
    // The same place throughout, so nothing around it moves.
    expect(tester.getSize(find.byKey(_placeholder)), const Size(80, 80));
    expect(tester.getSize(find.byType(Image)), const Size(80, 80));

    await tester.pumpAndSettle();
    expect(fade(), findsNothing);
    expect(find.byKey(_placeholder), findsNothing);
    expect(tester.getSize(find.byType(Image)), const Size(80, 80));
  });

  testWidgets('a cover in memory shows at once', (tester) async {
    final cover = _Cover()..arrive(image);
    await tester.pumpWidget(page(cover));
    await tester.pumpAndSettle();
    await tester.pumpWidget(const SizedBox());

    await tester.pumpWidget(page(cover));
    expect(find.byKey(_placeholder), findsNothing);
    expect(fade(), findsNothing);
    expect(find.byType(RawImage), findsOneWidget);
    expect(tester.hasRunningAnimations, isFalse);
  });

  testWidgets('another cover in the same place fades in again', (tester) async {
    final first = _Cover()..arrive(image);
    await tester.pumpWidget(page(first));
    await tester.pumpAndSettle();

    final second = _Cover();
    await tester.pumpWidget(page(second));
    expect(find.byKey(_placeholder), findsOneWidget);
    second.arrive(image);
    await tester.pump();
    await tester.pump();
    expect(opacity(tester), 0);
    await tester.pumpAndSettle();
    expect(fade(), findsNothing);
    expect(find.byType(RawImage), findsOneWidget);
  });

  testWidgets('reduced motion shows the cover without a fade', (tester) async {
    final cover = _Cover();
    await tester.pumpWidget(page(cover, reduceMotion: true));
    cover.arrive(image);
    await tester.pump();
    await tester.pump();
    expect(fade(), findsNothing);
    expect(find.byKey(_placeholder), findsNothing);
    expect(tester.hasRunningAnimations, isFalse);
  });
}
