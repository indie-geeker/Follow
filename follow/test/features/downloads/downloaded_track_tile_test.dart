import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:follow/data/providers/download_provider.dart';
import 'package:follow/data/models/track.dart';
import 'package:follow/features/downloads/downloads_page.dart';

void main() {
  testWidgets('shows one-click update for a newer audio version', (
    tester,
  ) async {
    const downloaded = Track(
      id: 'track-2',
      title: 'Saved song',
      audioVersion: 'v1',
      isDownloaded: true,
    );
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          downloadedTracksServerMapProvider.overrideWithValue(
            AsyncData({downloaded.id: downloaded.copyWith(audioVersion: 'v2')}),
          ),
        ],
        child: MaterialApp(
          home: Scaffold(
            body: DownloadedTrackTile(
              track: downloaded,
              isDark: false,
              showRevealAction: false,
              onPlay: () async {},
            ),
          ),
        ),
      ),
    );
    expect(find.byIcon(Icons.update_rounded), findsOneWidget);
    expect(find.text('音频有新版'), findsOneWidget);
  });

  testWidgets('downloaded track tile plays from its row', (tester) async {
    var playCalls = 0;
    const track = Track(
      id: 'track-1',
      title: 'Offline song',
      artist: Artist(id: 'artist-1', name: 'Artist'),
      isDownloaded: true,
      localPath: '/app/music/track-1.mp3',
    );

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          downloadedTracksServerMapProvider.overrideWithValue(
            const AsyncData({}),
          ),
        ],
        child: MaterialApp(
          home: Scaffold(
            body: DownloadedTrackTile(
              track: track,
              isDark: false,
              showRevealAction: false,
              onPlay: () async {
                playCalls++;
              },
            ),
          ),
        ),
      ),
    );

    expect(find.byIcon(Icons.folder_open_rounded), findsNothing);
    await tester.tap(find.text('Offline song'));
    await tester.pump();

    expect(playCalls, 1);
  });
}
