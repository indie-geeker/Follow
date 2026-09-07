import 'package:flutter/foundation.dart';
import 'package:follow/data/models/track.dart';
import 'package:follow/data/providers/audio_provider.dart';

@immutable
class PlayerTrackIntent {
  const PlayerTrackIntent({
    required this.committedTrackId,
    required this.displayedTrackId,
    required this.desiredTrackId,
    required this.generation,
    this.committedQueueIndex,
    this.displayedQueueIndex,
    this.desiredQueueIndex,
  });

  factory PlayerTrackIntent.initial(
    String committedTrackId, {
    int? queueIndex,
  }) {
    return PlayerTrackIntent(
      committedTrackId: committedTrackId,
      displayedTrackId: committedTrackId,
      desiredTrackId: committedTrackId,
      generation: 0,
      committedQueueIndex: queueIndex,
      displayedQueueIndex: queueIndex,
      desiredQueueIndex: queueIndex,
    );
  }

  final String committedTrackId;
  final String displayedTrackId;
  final String desiredTrackId;
  final int generation;
  final int? committedQueueIndex;
  final int? displayedQueueIndex;
  final int? desiredQueueIndex;

  bool get needsCommit {
    if (desiredTrackId != committedTrackId) return true;
    final committedIndex = committedQueueIndex;
    final desiredIndex = desiredQueueIndex;
    return committedIndex != null &&
        desiredIndex != null &&
        committedIndex != desiredIndex;
  }

  PlayerTrackIntent advance({
    required List<Track> queue,
    required PlayMode mode,
    required List<int> shuffledIndices,
    required int delta,
  }) {
    if (delta != -1 && delta != 1) {
      throw ArgumentError.value(delta, 'delta', 'must be -1 or 1');
    }

    final desiredIndex = resolveDesiredQueueIndex(queue);
    if (desiredIndex == null) return reset(queue: queue);

    final adjacentIndex = resolveAdjacentQueueIndex(
      queueLength: queue.length,
      currentIndex: desiredIndex,
      mode: mode,
      shuffledIndices: shuffledIndices,
      delta: delta,
    );
    if (adjacentIndex == null ||
        adjacentIndex < 0 ||
        adjacentIndex >= queue.length) {
      return reset(queue: queue);
    }

    final adjacentTrackId = queue[adjacentIndex].id;
    if (adjacentTrackId == desiredTrackId && adjacentIndex == desiredIndex) {
      return this;
    }

    return copyWith(
      desiredTrackId: adjacentTrackId,
      desiredQueueIndex: adjacentIndex,
      generation: generation + 1,
    );
  }

  PlayerTrackIntent display() {
    if (displayedTrackId == desiredTrackId &&
        displayedQueueIndex == desiredQueueIndex) {
      return this;
    }
    return PlayerTrackIntent(
      committedTrackId: committedTrackId,
      displayedTrackId: desiredTrackId,
      desiredTrackId: desiredTrackId,
      generation: generation,
      committedQueueIndex: committedQueueIndex,
      displayedQueueIndex: desiredQueueIndex,
      desiredQueueIndex: desiredQueueIndex,
    );
  }

  int? resolveDesiredQueueIndex(List<Track> queue) {
    final resolvedDesiredIndex = _resolveQueueIndex(
      queue: queue,
      trackId: desiredTrackId,
      hint: desiredQueueIndex,
    );
    final desiredIndex = desiredQueueIndex;
    final committedIndex = committedQueueIndex;
    final hasDistinctSameIdOccurrences =
        desiredTrackId == committedTrackId &&
        desiredIndex != null &&
        committedIndex != null &&
        desiredIndex != committedIndex;
    if (!hasDistinctSameIdOccurrences) return resolvedDesiredIndex;

    return _queueIndexMatches(queue, desiredIndex, desiredTrackId) &&
            _queueIndexMatches(queue, committedIndex, committedTrackId)
        ? desiredIndex
        : null;
  }

  PlayerTrackIntent commit({
    required int expectedGeneration,
    required String expectedTrackId,
    required int expectedQueueIndex,
    required List<Track> queue,
  }) {
    if (expectedGeneration != generation ||
        expectedTrackId != desiredTrackId ||
        expectedQueueIndex != desiredQueueIndex) {
      return this;
    }
    final resolvedDesiredIndex = resolveDesiredQueueIndex(queue);
    if (resolvedDesiredIndex == null) return this;
    if (!needsCommit &&
        displayedTrackId == desiredTrackId &&
        committedQueueIndex == resolvedDesiredIndex &&
        displayedQueueIndex == resolvedDesiredIndex &&
        desiredQueueIndex == resolvedDesiredIndex) {
      return this;
    }
    return PlayerTrackIntent(
      committedTrackId: desiredTrackId,
      displayedTrackId: desiredTrackId,
      desiredTrackId: desiredTrackId,
      generation: generation,
      committedQueueIndex: resolvedDesiredIndex,
      displayedQueueIndex: resolvedDesiredIndex,
      desiredQueueIndex: resolvedDesiredIndex,
    );
  }

  PlayerTrackIntent reset({List<Track>? queue}) {
    final resolvedCommittedIndex = queue == null
        ? committedQueueIndex
        : _resolveQueueIndex(
            queue: queue,
            trackId: committedTrackId,
            hint: committedQueueIndex,
          );
    if (!needsCommit &&
        displayedTrackId == committedTrackId &&
        committedQueueIndex == resolvedCommittedIndex &&
        displayedQueueIndex == resolvedCommittedIndex &&
        desiredQueueIndex == resolvedCommittedIndex) {
      return this;
    }
    return PlayerTrackIntent(
      committedTrackId: committedTrackId,
      displayedTrackId: committedTrackId,
      desiredTrackId: committedTrackId,
      generation: generation + 1,
      committedQueueIndex: resolvedCommittedIndex,
      displayedQueueIndex: resolvedCommittedIndex,
      desiredQueueIndex: resolvedCommittedIndex,
    );
  }

  PlayerTrackIntent copyWith({
    String? committedTrackId,
    String? displayedTrackId,
    String? desiredTrackId,
    int? generation,
    int? committedQueueIndex,
    int? displayedQueueIndex,
    int? desiredQueueIndex,
    bool clearCommittedQueueIndex = false,
    bool clearDisplayedQueueIndex = false,
    bool clearDesiredQueueIndex = false,
  }) {
    return PlayerTrackIntent(
      committedTrackId: committedTrackId ?? this.committedTrackId,
      displayedTrackId: displayedTrackId ?? this.displayedTrackId,
      desiredTrackId: desiredTrackId ?? this.desiredTrackId,
      generation: generation ?? this.generation,
      committedQueueIndex: clearCommittedQueueIndex
          ? null
          : committedQueueIndex ?? this.committedQueueIndex,
      displayedQueueIndex: clearDisplayedQueueIndex
          ? null
          : displayedQueueIndex ?? this.displayedQueueIndex,
      desiredQueueIndex: clearDesiredQueueIndex
          ? null
          : desiredQueueIndex ?? this.desiredQueueIndex,
    );
  }
}

bool _queueIndexMatches(List<Track> queue, int index, String trackId) {
  return index >= 0 && index < queue.length && queue[index].id == trackId;
}

int? _resolveQueueIndex({
  required List<Track> queue,
  required String trackId,
  required int? hint,
}) {
  if (hint != null && _queueIndexMatches(queue, hint, trackId)) {
    return hint;
  }
  int? uniqueMatch;
  for (var index = 0; index < queue.length; index++) {
    if (queue[index].id != trackId) continue;
    if (uniqueMatch != null) return null;
    uniqueMatch = index;
  }
  return uniqueMatch;
}
