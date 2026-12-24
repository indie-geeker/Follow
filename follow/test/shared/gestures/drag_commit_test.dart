import 'package:flutter_test/flutter_test.dart';
import 'package:follow/shared/gestures/drag_commit.dart';

void main() {
  bool commit(double distance, double velocity) =>
      shouldCommitDrag(distance: distance, velocity: velocity, threshold: 88);

  test('slow drags commit on distance alone', () {
    expect(commit(90, 0), isTrue);
    expect(commit(-90, 0), isTrue);
    expect(commit(70, 0), isFalse);
  });

  test('release velocity is projected in the drag direction', () {
    expect(commit(60, 250), isTrue);
    expect(commit(-60, -250), isTrue);
    expect(commit(60, 50), isFalse);
  });

  test('micro flicks never commit however fast they are', () {
    expect(commit(20, 4000), isFalse);
  });

  test('flicking back towards the start cancels a long drag', () {
    expect(commit(200, -400), isFalse);
    expect(commit(-200, 400), isFalse);
  });
}
