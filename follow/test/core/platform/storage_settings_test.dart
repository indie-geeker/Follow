import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:follow/core/platform/download_locations.dart';
import 'package:follow/data/providers/download_provider.dart';
import 'package:path_provider_platform_interface/path_provider_platform_interface.dart';
import 'package:plugin_platform_interface/plugin_platform_interface.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _FakePaths extends PathProviderPlatform with MockPlatformInterfaceMixin {
  _FakePaths(this.root);

  final String root;

  @override
  Future<String?> getApplicationDocumentsPath() async => '$root/docs';

  @override
  Future<String?> getTemporaryPath() async => '$root/tmp';

  @override
  Future<List<String>?> getExternalStoragePaths({
    StorageDirectory? type,
  }) async => ['$root/shared', '$root/sd'];
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Directory root;

  setUp(() async {
    root = await Directory.systemTemp.createTemp('follow_storage_');
    PathProviderPlatform.instance = _FakePaths(root.path);
    SharedPreferences.setMockInitialValues({});
  });
  tearDown(() async {
    debugDefaultTargetPlatformOverride = null;
    await root.delete(recursive: true);
  });

  test('Android offers app, shared and SD card folders; iOS none', () async {
    debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
    expect(await listDownloadLocations(), isEmpty);

    debugDefaultTargetPlatformOverride = TargetPlatform.android;
    final locations = await listDownloadLocations();
    expect(locations.map((location) => location.kind), [
      DownloadLocationKind.appStorage,
      DownloadLocationKind.sharedStorage,
      DownloadLocationKind.sdCard,
    ]);
    expect(locations.last.contains('${root.path}/sd/server'), isTrue);
    expect(locations.last.contains('${root.path}/sd-other'), isFalse);
  });

  test('selecting a location persists it only when it is writable', () async {
    debugDefaultTargetPlatformOverride = TargetPlatform.android;
    final container = ProviderContainer();
    addTearDown(container.dispose);
    final initial = await container.read(downloadPathProvider.future);
    expect(initial, startsWith('${root.path}/docs/music'));
    final locations = await listDownloadLocations();
    final notifier = container.read(downloadPathProvider.notifier);

    expect(await notifier.selectLocation(locations[1]), isTrue);
    expect(
      locations[1].contains(container.read(downloadPathProvider).value!),
      isTrue,
    );
    expect(await Directory(locations[1].path).list().isEmpty, isTrue);

    // A file in place of the folder makes the location unusable.
    await File('${root.path}/sd').writeAsString('');
    expect(await notifier.selectLocation(locations[2]), isFalse);
    expect(
      locations[1].contains(container.read(downloadPathProvider).value!),
      isTrue,
    );

    expect(await notifier.selectLocation(locations[0]), isTrue);
    expect(container.read(downloadPathProvider).value, initial);
  });
}
