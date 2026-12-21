import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:follow/data/providers/download_provider.dart';

void main() {
  group('download relative path resolution and iOS UUID migration', () {
    test('toRelativeDocumentsPath extracts relative path under Documents', () {
      expect(
        toRelativeDocumentsPath(
          '/var/mobile/Containers/Data/Application/OLD-UUID/Documents/music/track-1.abcd.m4a',
          '/var/mobile/Containers/Data/Application/OLD-UUID/Documents',
        ),
        'music/track-1.abcd.m4a',
      );
      expect(
        toRelativeDocumentsPath(
          '/Users/tester/ExternalMusic/track-1.m4a',
          '/Users/tester/Library/Documents',
        ),
        isNull,
      );
    });

    test('resolveStoredDownloadPath resolves relativePath after container UUID change', () async {
      final tempDir = await Directory.systemTemp.createTemp('follow_dl_rel_');
      try {
        final musicDir = Directory('${tempDir.path}/music');
        await musicDir.create(recursive: true);
        final fileName =
            'track-1.${List.filled(64, 'a').join()}.m4a';
        final file = File('${musicDir.path}/$fileName');
        await file.writeAsBytes([1, 2, 3]);

        final resolved = await resolveStoredDownloadPath({
          'localPath':
              '/var/mobile/Containers/Data/Application/OLD-UUID/Documents/music/$fileName',
          'relativePath': 'music/$fileName',
        }, tempDir.path);

        expect(resolved, file.path);
      } finally {
        await tempDir.delete(recursive: true);
      }
    });

    test('resolveStoredDownloadPath migrates legacy iOS absolute path without relativePath', () async {
      final tempDir = await Directory.systemTemp.createTemp('follow_dl_ios_');
      try {
        final musicDir = Directory('${tempDir.path}/music');
        await musicDir.create(recursive: true);
        final fileName =
            'track-2.${List.filled(64, 'b').join()}.flac';
        final file = File('${musicDir.path}/$fileName');
        await file.writeAsBytes([4, 5, 6]);

        final resolved = await resolveStoredDownloadPath({
          'localPath':
              '/var/mobile/Containers/Data/Application/OLD-UUID/Documents/music/$fileName',
        }, tempDir.path);

        expect(resolved, file.path);
      } finally {
        await tempDir.delete(recursive: true);
      }
    });

    test('resolveStoredDownloadPath rejects path traversal in relativePath', () async {
      final tempDir = await Directory.systemTemp.createTemp('follow_dl_trav_');
      try {
        final resolved = await resolveStoredDownloadPath({
          'relativePath': '../../etc/passwd',
        }, tempDir.path);

        expect(resolved, isNull);
      } finally {
        await tempDir.delete(recursive: true);
      }
    });
  });
}
