import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:follow/core/cache/disk_cache.dart';
import 'package:follow/core/cache/song_cache.dart';
import 'package:follow/core/network/audio_quality.dart';
import 'package:follow/data/models/track.dart';

void main() {
  late Directory root;
  late SongCache songs;
  const track = Track(id: 'song-1', title: 'Song', audioVersion: 'v1');

  setUp(() async {
    root = await Directory.systemTemp.createTemp('follow_song_cache_');
    songs = SongCache(DiskCache(root: () async => root));
  });
  tearDown(() => root.delete(recursive: true));

  Future<void> store(
    Track track,
    AudioQuality requested, {
    AudioQuality? actual,
  }) => songs.store(
    track,
    requested,
    extensionFor: (_) => '.m4a',
    download: (path) async {
      await File(path).writeAsBytes([1, 2, 3]);
      return (quality: actual ?? requested, contentType: 'audio/mp4');
    },
  );

  List<File> files() =>
      root.listSync(recursive: true).whereType<File>().toList();

  test('finds a song by the quality that was asked for', () async {
    // The server answers with the original when transcoding gains nothing.
    await store(track, AudioQuality.high, actual: AudioQuality.original);
    final found = await songs.find(track, quality: AudioQuality.high);
    expect(found?.quality, AudioQuality.original);
    expect(found?.path, endsWith('.m4a'));
    expect(await songs.find(track, quality: AudioQuality.low), isNull);
    expect((await songs.find(track))?.quality, AudioQuality.original);
    expect(await songs.storedTrackIds(), {'song-1'});
  });

  test('a replaced recording only matches when outdated is allowed', () async {
    await store(track, AudioQuality.low);
    final replaced = track.copyWith(audioVersion: 'v2');
    expect(await songs.find(replaced), isNull);
    expect(await songs.find(replaced, allowOutdated: true), isNotNull);

    await store(replaced, AudioQuality.low);
    expect(await songs.find(replaced), isNotNull);
    expect(files(), hasLength(1), reason: 'the old recording is replaced');
  });

  test('an interrupted transfer leaves nothing behind', () async {
    await expectLater(
      songs.store(
        track,
        AudioQuality.low,
        extensionFor: (_) => '.m4a',
        download: (path) async {
          await File(path).writeAsBytes([1]);
          throw const SocketException('gone');
        },
      ),
      throwsA(isA<SocketException>()),
    );
    expect(files(), isEmpty);
    expect(await songs.find(track), isNull);
  });

  test('ids that are unsafe in a file name are refused', () async {
    const hostile = Track(id: '../../escape', title: 'x');
    await store(hostile, AudioQuality.low);
    expect(files(), isEmpty);
    expect(await songs.find(hostile), isNull);
  });
}
