import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:follow/core/theme/app_theme.dart';
import 'package:follow/shared/widgets/loading/app_loading_view.dart';
import 'package:follow/shared/widgets/orbit/spinning.dart';

void main() {
  testWidgets('the record turns in the middle and is announced', (
    tester,
  ) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(390, 800);
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      MaterialApp(theme: AppTheme.light, home: const AppLoadingView()),
    );
    expect(
      tester.getCenter(find.byType(RecordSpinner)),
      const Offset(195, 400),
    );
    expect(find.bySemanticsLabel('加载中'), findsOneWidget);
  });
}
