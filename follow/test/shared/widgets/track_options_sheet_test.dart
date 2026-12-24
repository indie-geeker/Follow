import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:follow/data/models/track.dart';
import 'package:follow/data/providers/audio_provider.dart';
import 'package:follow/data/providers/download_provider.dart';
import 'package:follow/shared/widgets/track_options_sheet.dart';

class _NoopDownloadManager extends DownloadManager {
  @override
  Map<String, DownloadTaskInfo> build() => {};
}

class _FakeIsFavorite extends IsFavorite {
  @override
  Future<bool> build(String? trackId) async => false;
}

void main() {
  testWidgets(
    'hides Play Next, Add to Queue, and Download for an un-downloaded missing track',
    (tester) async {
      final missingTrack = Track(
        id: 'missing-track',
        title: 'Missing Song',
        missingSince: DateTime.utc(2026, 6, 1),
      );

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            isFavoriteProvider.overrideWith2((_) => _FakeIsFavorite()),
            isTrackDownloadedProvider(missingTrack.id)
                .overrideWithValue(const AsyncData(false)),
            downloadManagerProvider.overrideWith(_NoopDownloadManager.new),
          ],
          child: MaterialApp(
            home: Scaffold(body: TrackOptionsSheet(track: missingTrack)),
          ),
        ),
      );
      await tester.pump();

      expect(find.text('下一首播放'), findsNothing);
      expect(find.text('加入播放队列'), findsNothing);
      expect(find.text('下载'), findsNothing);
      expect(find.text('已下载'), findsNothing);
      // Still keeps non-playback metadata actions.
      expect(find.text('收藏'), findsOneWidget);
      expect(find.text('加入歌单'), findsOneWidget);
      expect(find.text('分享'), findsOneWidget);
    },
  );

  testWidgets(
    'keeps queue and downloaded actions when a missing track is downloaded locally',
    (tester) async {
      final downloadedMissingTrack = Track(
        id: 'missing-downloaded',
        title: 'Offline Missing Song',
        missingSince: DateTime.utc(2026, 6, 1),
        isDownloaded: true,
      );

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            isFavoriteProvider.overrideWith2((_) => _FakeIsFavorite()),
            isTrackDownloadedProvider(downloadedMissingTrack.id)
                .overrideWithValue(const AsyncData(true)),
            downloadManagerProvider.overrideWith(_NoopDownloadManager.new),
          ],
          child: MaterialApp(
            home: Scaffold(
              body: TrackOptionsSheet(track: downloadedMissingTrack),
            ),
          ),
        ),
      );
      await tester.pump();

      expect(find.text('下一首播放'), findsOneWidget);
      expect(find.text('加入播放队列'), findsOneWidget);
      expect(find.text('已下载'), findsOneWidget);
    },
  );
}
