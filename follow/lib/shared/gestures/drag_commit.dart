/// How far ahead (in seconds) a release velocity is projected when deciding
/// where a drag was heading.
const _projectionSeconds = 0.15;

/// A release moving against the drag faster than this always cancels it.
const _reverseVelocity = 300.0;

/// Shared release rule for every swipe in the player.
///
/// A drag commits when the place it was *heading to* passes [threshold], so a
/// slow deliberate drag and a shorter confident flick feel equivalent.
/// [minimumDistance] stops accidental micro-flicks, and flicking back towards
/// the start always cancels, whatever the travelled distance.
bool shouldCommitDrag({
  required double distance,
  required double velocity,
  required double threshold,
  double minimumDistance = 36,
}) {
  final travelled = distance.abs();
  if (travelled < minimumDistance) return false;
  final forwardVelocity = distance.isNegative ? -velocity : velocity;
  if (forwardVelocity <= -_reverseVelocity) return false;
  if (travelled >= threshold && forwardVelocity >= 0) return true;
  return travelled + forwardVelocity * _projectionSeconds >= threshold;
}
