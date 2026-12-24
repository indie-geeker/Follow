import 'dart:convert';
import 'dart:io';

import 'package:background_downloader/background_downloader.dart';
import 'package:dio/dio.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:follow/core/config/app_config.dart';
import 'package:follow/data/models/track.dart';
import 'package:follow/data/providers/api_provider.dart';
import 'package:follow/data/providers/download_provider.dart';
import 'package:follow/data/services/api/api_service.dart';
import 'package:follow/data/services/lyrics_service.dart';

class _TrackApi extends ApiService {
  _TrackApi() : super(dio: Dio(BaseOptions(baseUrl: AppConfig.apiBaseUrl)));

  int getTrackCalls = 0;
  int batchLookupCalls = 0;
  List<String>? lastBatchIds;

  @override
  Future<Track> getTrackById(String id) async {
    getTrackCalls++;
    return Track(id: id, title: 'Updated', audioVersion: 'v2');
  }

  @override
  Future<List<Track>> batchLookupTracks(List<String> ids) async {
    batchLookupCalls++;
    lastBatchIds = List<String>.of(ids);
    return [
      for (final id in ids)
        Track(id: id, title: 'Server $id', audioVersion: 'v2'),
    ];
  }
}

class _DownloadManager extends DownloadManager {
  Track? queued;

  @override
  Map<String, DownloadTaskInfo> build() => {
    'track': DownloadTaskInfo.fromTrack(
      const Track(id: 'track', title: 'Old', audioVersion: 'v1'),
      status: TaskStatus.failed,
    ),
  };

  @override
  Future<void> downloadTrack(Track track) async {
    queued = track;
  }
}

class _TestableDownloadManager extends DownloadManager {
  _TestableDownloadManager(
    this.initial, {
    this.backgroundTasks = const [],
  });

  final Map<String, DownloadTaskInfo> initial;
  final List<Task> backgroundTasks;
  final List<String> canceledTaskIds = [];

  @override
  Map<String, DownloadTaskInfo> build() => initial;

  @override
  Future<List<Task>> fetchAllDownloaderTasks() async => backgroundTasks;

  @override
  Future<void> cancelDownloaderTask(String taskId) async {
    canceledTaskIds.add(taskId);
  }
}

class _FakeDownloadedTracksList extends DownloadedTracks {
  _FakeDownloadedTracksList(this.tracks);

  final List<Track> tracks;

  @override
  Future<List<Track>> build() async => tracks;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    SharedPreferences.setMockInitialValues({});
  });

  test('retry queues the refreshed audio version', () async {
    final manager = _DownloadManager();
    final scope = ProviderContainer(
      overrides: [
        apiServiceProvider.overrideWithValue(_TrackApi()),
        downloadManagerProvider.overrideWith(() => manager),
      ],
    );
    addTearDown(scope.dispose);

    await scope.read(downloadManagerProvider.notifier).retryDownload('track');

    expect(manager.queued?.audioVersion, 'v2');
    expect(manager.queued?.title, 'Updated');
  });

  test(
    'canceled status removes task from state instead of leaving a zombie row, and status transitions preserve progress',
    () async {
      final info = DownloadTaskInfo.fromTrack(
        const Track(id: 't1', title: 'Track 1'),
        progress: 0.65,
        status: TaskStatus.running,
      );
      final manager = _TestableDownloadManager({'t1': info});
      final scope = ProviderContainer(
        overrides: [downloadManagerProvider.overrideWith(() => manager)],
      );
      addTearDown(scope.dispose);

      final task = DownloadTask(
        taskId: 't1',
        url: '${AppConfig.apiBaseUrl}/api/tracks/t1/stream',
        filename: 't1.mp3',
        metaData: jsonEncode(info.toJson()),
      );

      // Transitioning from running to paused must preserve existing 65% progress.
      await scope
          .read(downloadManagerProvider.notifier)
          .handleStatusUpdateForTest(TaskStatusUpdate(task, TaskStatus.paused));
      expect(scope.read(downloadManagerProvider)['t1']?.status, TaskStatus.paused);
      expect(scope.read(downloadManagerProvider)['t1']?.progress, 0.65);

      // Canceled status removes task completely instead of re-inserting canceled row.
      await scope
          .read(downloadManagerProvider.notifier)
          .handleStatusUpdateForTest(
            TaskStatusUpdate(task, TaskStatus.canceled),
          );
      expect(scope.read(downloadManagerProvider).containsKey('t1'), isFalse);
    },
  );

  test(
    'clearForLogout cancels all background tasks, clears pending metadata, and suppresses canceled callbacks',
    () async {
      SharedPreferences.setMockInitialValues({
        'pending_download_tasks_metadata': jsonEncode({
          't1': {'title': 'Track 1'},
        }),
      });
      final info = DownloadTaskInfo.fromTrack(
        const Track(id: 't1', title: 'Track 1'),
        status: TaskStatus.running,
      );
      final bgTask = DownloadTask(
        taskId: 'bg-orphan',
        url: '${AppConfig.apiBaseUrl}/api/tracks/bg-orphan/stream',
        filename: 'bg-orphan.mp3',
      );
      final manager = _TestableDownloadManager(
        {'t1': info},
        backgroundTasks: [bgTask],
      );
      final scope = ProviderContainer(
        overrides: [downloadManagerProvider.overrideWith(() => manager)],
      );
      addTearDown(scope.dispose);

      await scope.read(downloadManagerProvider.notifier).clearForLogout();

      expect(manager.canceledTaskIds, contains('bg-orphan'));
      expect(scope.read(downloadManagerProvider), isEmpty);
      final prefs = await SharedPreferences.getInstance();
      expect(prefs.getString('pending_download_tasks_metadata'), isNull);

      // Late canceled callback after clearForLogout does not re-populate state.
      final task = DownloadTask(
        taskId: 't1',
        url: '${AppConfig.apiBaseUrl}/api/tracks/t1/stream',
        filename: 't1.mp3',
        metaData: jsonEncode(info.toJson()),
      );
      await scope
          .read(downloadManagerProvider.notifier)
          .handleStatusUpdateForTest(
            TaskStatusUpdate(task, TaskStatus.canceled),
          );
      expect(scope.read(downloadManagerProvider), isEmpty);
    },
  );

  test('duplicate-download guard ignores already active tracks', () async {
    final info = DownloadTaskInfo.fromTrack(
      const Track(id: 'dup-1', title: 'Already Running'),
      progress: 0.4,
      status: TaskStatus.running,
    );
    final manager = _TestableDownloadManager({'dup-1': info});
    final scope = ProviderContainer(
      overrides: [downloadManagerProvider.overrideWith(() => manager)],
    );
    addTearDown(scope.dispose);

    await scope
        .read(downloadManagerProvider.notifier)
        .downloadTrack(const Track(id: 'dup-1', title: 'Already Running'));

    expect(scope.read(downloadManagerProvider)['dup-1']?.progress, 0.4);
    expect(
      scope.read(downloadManagerProvider)['dup-1']?.status,
      TaskStatus.running,
    );
  });

  test(
    '409 status triggers single getTrackById auto-refresh before retrying',
    () async {
      final api = _TrackApi();
      final info = DownloadTaskInfo.fromTrack(
        const Track(id: 'conflict-1', title: 'Old Version', audioVersion: 'v1'),
        status: TaskStatus.running,
      );
      final manager = _TestableDownloadManager({'conflict-1': info});
      final scope = ProviderContainer(
        overrides: [
          apiServiceProvider.overrideWithValue(api),
          downloadManagerProvider.overrideWith(() => manager),
        ],
      );
      addTearDown(scope.dispose);

      final task = DownloadTask(
        taskId: 'conflict-1',
        url: '${AppConfig.apiBaseUrl}/api/tracks/conflict-1/stream',
        filename: 'conflict-1.mp3',
        metaData: jsonEncode(info.toJson()),
      );

      await scope
          .read(downloadManagerProvider.notifier)
          .handleStatusUpdateForTest(
            TaskStatusUpdate(
              task,
              TaskStatus.failed,
              TaskHttpException('Conflict', 409),
              null,
              null,
              409,
            ),
          );
      expect(api.getTrackCalls, 1);

      // A second 409 for the same task does NOT infinitely loop getTrackById.
      await scope
          .read(downloadManagerProvider.notifier)
          .handleStatusUpdateForTest(
            TaskStatusUpdate(
              task,
              TaskStatus.failed,
              TaskHttpException('Conflict', 409),
              null,
              null,
              409,
            ),
          );
      expect(api.getTrackCalls, 1);
    },
  );

  test(
    'downloadedTracksServerMapProvider fetches all downloaded tracks in ONE batch request',
    () async {
      final api = _TrackApi();
      final scope = ProviderContainer(
        overrides: [
          apiServiceProvider.overrideWithValue(api),
          downloadedTracksProvider.overrideWith(
            () => _FakeDownloadedTracksList(const [
              Track(id: 'd1', title: 'D1', isDownloaded: true),
              Track(id: 'd2', title: 'D2', isDownloaded: true),
              Track(id: 'd3', title: 'D3', isDownloaded: true),
            ]),
          ),
        ],
      );
      addTearDown(scope.dispose);

      final serverMap = await scope.read(
        downloadedTracksServerMapProvider.future,
      );

      expect(api.batchLookupCalls, 1);
      expect(api.getTrackCalls, 0);
      expect(api.lastBatchIds, ['d1', 'd2', 'd3']);
      expect(serverMap.keys, containsAll(['d1', 'd2', 'd3']));
      expect(serverMap['d2']?.audioVersion, 'v2');
    },
  );

  test(
    'offline lyrics persist to per-track JSON file in download directory and delete cleanly',
    () async {
      final tempDir = await Directory.systemTemp.createTemp('follow_lyrics_');
      addTearDown(() async {
        if (await tempDir.exists()) await tempDir.delete(recursive: true);
      });

      const payload = LyricsPayload('synced', '[00:05.00]Saved on disk');
      await writeDownloadedLyricsToDirectory(tempDir.path, 'track-disk', payload);

      final filePath = resolveDownloadedLyricsFilePath(
        tempDir.path,
        'track-disk',
      );
      expect(filePath, isNotNull);
      expect(await File(filePath!).exists(), isTrue);

      final readBack = await readDownloadedLyricsFromDirectory(
        tempDir.path,
        'track-disk',
      );
      expect(readBack?.format, 'synced');
      expect(readBack?.text, '[00:05.00]Saved on disk');

      // Writing null deletes the lyrics file.
      await writeDownloadedLyricsToDirectory(tempDir.path, 'track-disk', null);
      expect(await File(filePath).exists(), isFalse);
    },
  );

  test(
    'DownloadTaskInfo preserves Direct-mode lyrics and audio quality metadata and supports .aiff/.aif/.opus',
    () {
      const track = Track(
        id: 'hi-res',
        title: 'AIFF Master',
        externalLyrics: true,
        lyricsInstrumental: true,
        lyricsFormat: 'instrumental',
        codec: 'PCM',
        isLossless: true,
        sampleRateHz: 48000,
        bitDepth: 24,
        bitRateKbps: 2304,
        format: 'aiff',
      );

      final info = DownloadTaskInfo.fromTrack(track);
      final roundTrip = DownloadTaskInfo.fromJson(track.id, info.toJson())
          .toTrack(isDownloaded: true);

      expect(roundTrip.externalLyrics, isTrue);
      expect(roundTrip.lyricsInstrumental, isTrue);
      expect(roundTrip.lyricsFormat, 'instrumental');
      expect(roundTrip.codec, 'PCM');
      expect(roundTrip.isLossless, isTrue);
      expect(roundTrip.sampleRateHz, 48000);
      expect(roundTrip.bitDepth, 24);
      expect(roundTrip.bitRateKbps, 2304);

      expect(supportedAudioExtensions, containsAll(['.opus', '.aiff', '.aif']));
      expect(resolveAudioExtension(track), '.aiff');
      expect(
        resolveAudioExtension(const Track(id: 'a2', title: 'A', format: 'aif')),
        '.aif',
      );
      expect(
        resolveAudioExtension(
          const Track(id: 'o1', title: 'O', format: 'opus'),
        ),
        '.opus',
      );
    },
  );

  test(
    'runPendingOfflineDataPurge removes offline audio, lyrics, metadata, and image cache while preserving other servers',
    () async {
      final docsDir = await Directory.systemTemp.createTemp('follow_purge_');
      addTearDown(() async {
        if (await docsDir.exists()) await docsDir.delete(recursive: true);
      });

      final origin = AppConfig.apiBaseUri.origin;
      final otherOrigin = 'https://other-family.example.com';
      final otherNs = base64Url.encode(utf8.encode(otherOrigin));

      final musicDir = Directory('${docsDir.path}/music');
      final lyricsDir = Directory('${musicDir.path}/lyrics');
      final otherDir = Directory('${musicDir.path}/$otherNs');
      await lyricsDir.create(recursive: true);
      await otherDir.create(recursive: true);

      final trackFile = File('${musicDir.path}/t-del.flac');
      await trackFile.writeAsBytes([1, 2, 3]);
      final lyricFile = File('${lyricsDir.path}/t-del.json');
      await lyricFile.writeAsString('{"format":"synced","text":"[00:01.00]Hi"}');
      final otherFile = File('${otherDir.path}/keep.flac');
      await otherFile.writeAsBytes([9, 9, 9]);

      SharedPreferences.setMockInitialValues({
        'follow.downloads.legacyOrigin': origin,
        'follow.downloads.pendingAccountPurgeOrigins.v1': [origin],
        'downloaded_tracks_metadata': jsonEncode({
          't-del': {
            'title': 'Delete Me',
            'localPath': trackFile.path,
            'relativePath': 'music/t-del.flac',
          },
        }),
        'pending_download_tasks_metadata': jsonEncode({
          't-pending': {'title': 'Pending'},
        }),
        'downloaded_tracks_metadata.$otherNs': jsonEncode({
          'keep': {'title': 'Keep Me', 'localPath': otherFile.path},
        }),
      });
      final prefs = await SharedPreferences.getInstance();
      var imageCachesCleared = false;

      final done = await runPendingOfflineDataPurge(
        prefsOverride: prefs,
        documentsDirProvider: () async => docsDir.path,
        clearImageCaches: () async {
          imageCachesCleared = true;
        },
      );

      expect(done, isTrue);
      expect(imageCachesCleared, isTrue);
      expect(await trackFile.exists(), isFalse);
      expect(await lyricFile.exists(), isFalse);
      expect(prefs.getString('downloaded_tracks_metadata'), isNull);
      expect(prefs.getString('pending_download_tasks_metadata'), isNull);
      expect(
        prefs.getStringList('follow.downloads.pendingAccountPurgeOrigins.v1'),
        isNull,
      );
      // Other server namespace remains untouched.
      expect(await otherFile.exists(), isTrue);
      expect(prefs.getString('downloaded_tracks_metadata.$otherNs'), isNotNull);
    },
  );
}
