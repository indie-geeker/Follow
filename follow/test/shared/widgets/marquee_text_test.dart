import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:follow/shared/widgets/marquee_text.dart';

void main() {
  const long = 'A very long song title that does not fit in the top bar';

  Future<void> pump(
    WidgetTester tester,
    String text, {
    bool reduceMotion = false,
  }) => tester.pumpWidget(
    MaterialApp(
      home: MediaQuery(
        data: MediaQueryData(disableAnimations: reduceMotion),
        child: Scaffold(
          body: Center(child: SizedBox(width: 200, child: MarqueeText(text))),
        ),
      ),
    ),
  );

  testWidgets('text that fits stays still', (tester) async {
    await pump(tester, 'Short');
    expect(find.text('Short'), findsOneWidget);
    expect(tester.hasRunningAnimations, isFalse);
  });

  testWidgets('long text rests, then scrolls inside its own width', (
    tester,
  ) async {
    await pump(tester, long);
    expect(tester.getSize(find.byType(MarqueeText)).width, 200);
    final start = tester.getTopLeft(find.text(long).first).dx;

    await tester.pump(const Duration(milliseconds: 1900));
    expect(tester.getTopLeft(find.text(long).first).dx, start);

    await tester.pump(const Duration(milliseconds: 2100));
    expect(tester.getTopLeft(find.text(long).first).dx, lessThan(start - 40));
    expect(find.bySemanticsLabel(long), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('a new text starts over', (tester) async {
    await pump(tester, long);
    await tester.pump(const Duration(seconds: 4));
    await pump(tester, '$long, part two');
    expect(
      tester.getTopLeft(find.text('$long, part two').first).dx,
      tester.getTopLeft(find.byType(MarqueeText)).dx,
    );
    await pump(tester, 'Short');
    expect(tester.hasRunningAnimations, isFalse);
  });

  testWidgets('reduced motion ellipsizes instead', (tester) async {
    await pump(tester, long, reduceMotion: true);
    expect(tester.hasRunningAnimations, isFalse);
    expect(
      tester.widget<Text>(find.text(long)).overflow,
      TextOverflow.ellipsis,
    );
  });
}
