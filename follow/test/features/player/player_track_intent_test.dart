import 'package:flutter_test/flutter_test.dart';
import 'package:follow/data/models/track.dart';
import 'package:follow/data/providers/audio_provider.dart';
import 'package:follow/features/player/player_track_intent.dart';

const _trackA = Track(id: 'track-a', title: 'Track A');
const _trackB = Track(id: 'track-b', title: 'Track B');
const _trackC = Track(id: 'track-c', title: 'Track C');
const _trackD = Track(id: 'track-d', title: 'Track D');
const _queue = [_trackA, _trackB, _trackC, _trackD];

void main() {
  group('PlayerTrackIntent', () {
    test('A to B to C to D leaves D as the only desired commit', () {
      var intent = PlayerTrackIntent.initial(_trackA.id, queueIndex: 0);

      for (var index = 0; index < 3; index++) {
        intent = intent.advance(
          queue: _queue,
          mode: PlayMode.sequence,
          shuffledIndices: const [],
          delta: 1,
        );
      }

      expect(intent.committedTrackId, _trackA.id);
      expect(intent.displayedTrackId, _trackA.id);
      expect(intent.desiredTrackId, _trackD.id);
      expect(intent.desiredQueueIndex, 3);
      expect(intent.generation, 3);
      expect(intent.needsCommit, isTrue);

      final displayed = intent.display();
      expect(displayed.displayedTrackId, _trackD.id);
      expect(displayed.displayedQueueIndex, 3);
      expect(displayed.generation, intent.generation);

      final committed = displayed.commit(
        expectedGeneration: displayed.generation,
        expectedTrackId: displayed.desiredTrackId,
        expectedQueueIndex: displayed.desiredQueueIndex!,
        queue: _queue,
      );
      expect(committed.committedTrackId, _trackD.id);
      expect(committed.displayedTrackId, _trackD.id);
      expect(committed.desiredTrackId, _trackD.id);
      expect(committed.committedQueueIndex, 3);
      expect(committed.displayedQueueIndex, 3);
      expect(committed.desiredQueueIndex, 3);
      expect(committed.generation, displayed.generation);
      expect(committed.needsCommit, isFalse);
    });

    test('a stale completion cannot commit a newer desired track', () {
      final pendingB = PlayerTrackIntent.initial(_trackA.id, queueIndex: 0)
          .advance(
            queue: _queue,
            mode: PlayMode.sequence,
            shuffledIndices: const [],
            delta: 1,
          );
      final staleGeneration = pendingB.generation;
      final staleTrackId = pendingB.desiredTrackId;
      final pendingC = pendingB.advance(
        queue: _queue,
        mode: PlayMode.sequence,
        shuffledIndices: const [],
        delta: 1,
      );

      final ignored = pendingC.commit(
        expectedGeneration: staleGeneration,
        expectedTrackId: staleTrackId,
        expectedQueueIndex: pendingB.desiredQueueIndex!,
        queue: _queue,
      );

      expect(identical(ignored, pendingC), isTrue);
      expect(ignored.committedTrackId, _trackA.id);
      expect(ignored.desiredTrackId, _trackC.id);
      expect(ignored.needsCommit, isTrue);

      final committed = pendingC.commit(
        expectedGeneration: pendingC.generation,
        expectedTrackId: pendingC.desiredTrackId,
        expectedQueueIndex: pendingC.desiredQueueIndex!,
        queue: _queue,
      );
      expect(committed.committedTrackId, _trackC.id);
      expect(committed.committedQueueIndex, 2);
      expect(committed.generation, pendingC.generation);
      expect(committed.needsCommit, isFalse);
    });

    test('A to B to A does not need a commit', () {
      final intent = PlayerTrackIntent.initial(_trackA.id)
          .advance(
            queue: _queue,
            mode: PlayMode.sequence,
            shuffledIndices: const [],
            delta: 1,
          )
          .advance(
            queue: _queue,
            mode: PlayMode.sequence,
            shuffledIndices: const [],
            delta: -1,
          );

      expect(intent.desiredTrackId, _trackA.id);
      expect(intent.generation, 2);
      expect(intent.needsCommit, isFalse);
    });

    test(
      'shuffle advances from the desired track, not the committed track',
      () {
        final intent = PlayerTrackIntent.initial(_trackA.id)
            .advance(
              queue: _queue,
              mode: PlayMode.shuffle,
              shuffledIndices: const [2, 0, 3, 1],
              delta: 1,
            )
            .advance(
              queue: _queue,
              mode: PlayMode.shuffle,
              shuffledIndices: const [2, 0, 3, 1],
              delta: 1,
            );

        expect(intent.committedTrackId, _trackA.id);
        expect(intent.desiredTrackId, _trackB.id);
        expect(intent.desiredQueueIndex, 1);
        expect(intent.needsCommit, isTrue);
      },
    );

    test('duplicate track IDs advance from the hinted occurrence', () {
      const duplicateQueue = [_trackA, _trackB, _trackA, _trackC];
      final intent = PlayerTrackIntent.initial(_trackA.id, queueIndex: 2)
          .advance(
            queue: duplicateQueue,
            mode: PlayMode.sequence,
            shuffledIndices: const [],
            delta: 1,
          );

      expect(intent.desiredTrackId, _trackC.id);
      expect(intent.desiredQueueIndex, 3);
    });

    test('same track ID at a different queue occurrence needs a commit', () {
      const duplicateQueue = [_trackA, _trackA, _trackB];
      final pending = PlayerTrackIntent.initial(_trackA.id, queueIndex: 0)
          .advance(
            queue: duplicateQueue,
            mode: PlayMode.sequence,
            shuffledIndices: const [],
            delta: 1,
          );

      expect(pending.desiredTrackId, _trackA.id);
      expect(pending.committedQueueIndex, 0);
      expect(pending.desiredQueueIndex, 1);
      expect(pending.needsCommit, isTrue);

      final committed = pending.display().commit(
        expectedGeneration: pending.generation,
        expectedTrackId: pending.desiredTrackId,
        expectedQueueIndex: pending.desiredQueueIndex!,
        queue: duplicateQueue,
      );
      expect(committed.committedQueueIndex, 1);
      expect(committed.displayedQueueIndex, 1);
      expect(committed.desiredQueueIndex, 1);
      expect(committed.needsCommit, isFalse);
    });

    test('commit rejects a stale occurrence with the same track ID', () {
      const duplicateQueue = [_trackA, _trackA, _trackB];
      final pending = PlayerTrackIntent.initial(_trackA.id, queueIndex: 0)
          .advance(
            queue: duplicateQueue,
            mode: PlayMode.sequence,
            shuffledIndices: const [],
            delta: 1,
          );

      final ignored = pending.commit(
        expectedGeneration: pending.generation,
        expectedTrackId: pending.desiredTrackId,
        expectedQueueIndex: 0,
        queue: duplicateQueue,
      );

      expect(identical(ignored, pending), isTrue);
      expect(ignored.committedQueueIndex, 0);
      expect(ignored.desiredQueueIndex, 1);
    });

    test('advance resets when a distinct desired occurrence disappears', () {
      const duplicateQueue = [_trackA, _trackA, _trackB];
      final pending = PlayerTrackIntent.initial(_trackA.id, queueIndex: 0)
          .advance(
            queue: duplicateQueue,
            mode: PlayMode.sequence,
            shuffledIndices: const [],
            delta: 1,
          );

      final reset = pending.advance(
        queue: const [_trackA, _trackB],
        mode: PlayMode.sequence,
        shuffledIndices: const [],
        delta: 1,
      );

      expect(reset.committedTrackId, _trackA.id);
      expect(reset.displayedTrackId, _trackA.id);
      expect(reset.desiredTrackId, _trackA.id);
      expect(reset.committedQueueIndex, 0);
      expect(reset.displayedQueueIndex, 0);
      expect(reset.desiredQueueIndex, 0);
      expect(reset.generation, pending.generation + 1);
      expect(reset.needsCommit, isFalse);
    });

    test('commit rejects a distinct desired occurrence that disappeared', () {
      const duplicateQueue = [_trackA, _trackA, _trackB];
      final pending = PlayerTrackIntent.initial(_trackA.id, queueIndex: 0)
          .advance(
            queue: duplicateQueue,
            mode: PlayMode.sequence,
            shuffledIndices: const [],
            delta: 1,
          )
          .display();

      final ignored = pending.commit(
        expectedGeneration: pending.generation,
        expectedTrackId: pending.desiredTrackId,
        expectedQueueIndex: pending.desiredQueueIndex!,
        queue: const [_trackA, _trackB],
      );

      expect(identical(ignored, pending), isTrue);
      expect(ignored.committedQueueIndex, 0);
      expect(ignored.desiredQueueIndex, 1);
      expect(ignored.needsCommit, isTrue);
    });

    test('a stale desired hint cannot alias the committed occurrence', () {
      const duplicateQueue = [_trackA, _trackA, _trackB];
      final pending = PlayerTrackIntent.initial(_trackA.id, queueIndex: 0)
          .advance(
            queue: duplicateQueue,
            mode: PlayMode.sequence,
            shuffledIndices: const [],
            delta: 1,
          );
      const insertedQueue = [
        Track(id: 'track-x', title: 'Track X'),
        _trackA,
        _trackA,
        _trackB,
      ];

      expect(pending.resolveDesiredQueueIndex(insertedQueue), isNull);

      final ignored = pending.commit(
        expectedGeneration: pending.generation,
        expectedTrackId: pending.desiredTrackId,
        expectedQueueIndex: pending.desiredQueueIndex!,
        queue: insertedQueue,
      );
      expect(identical(ignored, pending), isTrue);
      expect(ignored.committedQueueIndex, 0);
      expect(ignored.desiredQueueIndex, 1);
      expect(ignored.needsCommit, isTrue);
    });

    test(
      'an invalid duplicate hint resets instead of guessing an occurrence',
      () {
        final intent = PlayerTrackIntent.initial(_trackA.id, queueIndex: 2);

        final reset = intent.advance(
          queue: const [_trackA, _trackA, _trackC],
          mode: PlayMode.sequence,
          shuffledIndices: const [],
          delta: 1,
        );

        expect(reset.committedTrackId, _trackA.id);
        expect(reset.displayedTrackId, _trackA.id);
        expect(reset.desiredTrackId, _trackA.id);
        expect(reset.committedQueueIndex, isNull);
        expect(reset.displayedQueueIndex, isNull);
        expect(reset.desiredQueueIndex, isNull);
        expect(reset.generation, 1);
        expect(reset.needsCommit, isFalse);
      },
    );

    test('commit rebases a uniquely relocated desired track', () {
      final pending = PlayerTrackIntent.initial(_trackA.id, queueIndex: 0)
          .advance(
            queue: const [_trackA, _trackB, _trackC],
            mode: PlayMode.sequence,
            shuffledIndices: const [],
            delta: 1,
          );

      final committed = pending.commit(
        expectedGeneration: pending.generation,
        expectedTrackId: pending.desiredTrackId,
        expectedQueueIndex: pending.desiredQueueIndex!,
        queue: const [
          Track(id: 'track-x', title: 'Track X'),
          _trackA,
          _trackB,
          _trackC,
        ],
      );

      expect(committed.committedTrackId, _trackB.id);
      expect(committed.displayedTrackId, _trackB.id);
      expect(committed.desiredTrackId, _trackB.id);
      expect(committed.committedQueueIndex, 2);
      expect(committed.displayedQueueIndex, 2);
      expect(committed.desiredQueueIndex, 2);
      expect(committed.generation, pending.generation);
      expect(committed.needsCommit, isFalse);
    });

    test('commit ignores an ambiguously relocated desired track', () {
      final pending = PlayerTrackIntent.initial(_trackA.id, queueIndex: 0)
          .advance(
            queue: const [_trackA, _trackB, _trackC],
            mode: PlayMode.sequence,
            shuffledIndices: const [],
            delta: 1,
          );

      final ignored = pending.commit(
        expectedGeneration: pending.generation,
        expectedTrackId: pending.desiredTrackId,
        expectedQueueIndex: pending.desiredQueueIndex!,
        queue: const [
          _trackB,
          Track(id: 'track-x', title: 'Track X'),
          _trackB,
          _trackC,
        ],
      );

      expect(identical(ignored, pending), isTrue);
      expect(ignored.committedTrackId, _trackA.id);
      expect(ignored.desiredTrackId, _trackB.id);
      expect(ignored.desiredQueueIndex, 1);
      expect(ignored.needsCommit, isTrue);
    });

    test('single mode leaves the complete intent unchanged', () {
      final intent = PlayerTrackIntent.initial(_trackA.id, queueIndex: 2);

      final unchanged = intent.advance(
        queue: const [_trackA, _trackB, _trackA, _trackC],
        mode: PlayMode.single,
        shuffledIndices: const [],
        delta: 1,
      );

      expect(identical(unchanged, intent), isTrue);
      expect(unchanged.committedTrackId, _trackA.id);
      expect(unchanged.displayedTrackId, _trackA.id);
      expect(unchanged.desiredTrackId, _trackA.id);
      expect(unchanged.committedQueueIndex, 2);
      expect(unchanged.displayedQueueIndex, 2);
      expect(unchanged.desiredQueueIndex, 2);
      expect(unchanged.generation, 0);
      expect(unchanged.needsCommit, isFalse);
    });

    test('advance rejects a delta other than one step', () {
      final intent = PlayerTrackIntent.initial(_trackA.id, queueIndex: 0);

      expect(
        () => intent.advance(
          queue: _queue,
          mode: PlayMode.sequence,
          shuffledIndices: const [],
          delta: 0,
        ),
        throwsArgumentError,
      );
    });

    test('queue mutation resets an intent whose target disappeared', () {
      final pending = PlayerTrackIntent.initial(_trackA.id).advance(
        queue: _queue,
        mode: PlayMode.sequence,
        shuffledIndices: const [],
        delta: 1,
      );

      final reset = pending.advance(
        queue: const [_trackA, _trackC, _trackD],
        mode: PlayMode.sequence,
        shuffledIndices: const [],
        delta: 1,
      );

      expect(reset.committedTrackId, _trackA.id);
      expect(reset.displayedTrackId, _trackA.id);
      expect(reset.desiredTrackId, _trackA.id);
      expect(reset.committedQueueIndex, 0);
      expect(reset.displayedQueueIndex, 0);
      expect(reset.desiredQueueIndex, 0);
      expect(reset.generation, 2);
      expect(reset.needsCommit, isFalse);
    });

    test('copyWith preserves unspecified immutable state', () {
      final initial = PlayerTrackIntent.initial(_trackA.id);

      final copied = initial.copyWith(
        displayedTrackId: _trackB.id,
        desiredTrackId: _trackC.id,
        desiredQueueIndex: 2,
      );

      expect(copied.committedTrackId, _trackA.id);
      expect(copied.displayedTrackId, _trackB.id);
      expect(copied.desiredTrackId, _trackC.id);
      expect(copied.desiredQueueIndex, 2);
      expect(copied.generation, initial.generation);
    });

    test('copyWith can explicitly clear a nullable queue hint', () {
      final initial = PlayerTrackIntent.initial(_trackA.id, queueIndex: 2);

      final cleared = initial.copyWith(clearDesiredQueueIndex: true);

      expect(cleared.committedQueueIndex, 2);
      expect(cleared.displayedQueueIndex, 2);
      expect(cleared.desiredQueueIndex, isNull);
    });
  });
}
