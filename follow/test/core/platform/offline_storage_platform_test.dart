import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:follow/core/platform/offline_storage_platform.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  const channel = MethodChannel(OfflineStoragePlatform.channelName);
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;

  tearDown(() {
    messenger.setMockMethodCallHandler(channel, null);
  });

  test(
    'passes only the offline root to the Darwin backup exclusion API',
    () async {
      MethodCall? received;
      messenger.setMockMethodCallHandler(channel, (call) async {
        received = call;
        return true;
      });

      await const OfflineStoragePlatform().excludeFromBackup(
        '/app-support/offline',
        platform: TargetPlatform.iOS,
      );

      expect(received?.method, 'excludeFromBackup');
      expect(received?.arguments, <String, Object>{
        'path': '/app-support/offline',
      });
    },
  );

  test('rejects an empty offline root before crossing the channel', () async {
    var called = false;
    messenger.setMockMethodCallHandler(channel, (call) async {
      called = true;
      return true;
    });

    await expectLater(
      const OfflineStoragePlatform().excludeFromBackup(
        '  ',
        platform: TargetPlatform.macOS,
      ),
      throwsArgumentError,
    );
    expect(called, isFalse);
  });

  test('fails closed when native code cannot verify the attribute', () async {
    messenger.setMockMethodCallHandler(channel, (call) async => false);

    await expectLater(
      const OfflineStoragePlatform().excludeFromBackup(
        '/app-support/offline',
        platform: TargetPlatform.iOS,
      ),
      throwsStateError,
    );
  });

  test('does not invoke the Apple channel on other platforms', () async {
    var called = false;
    messenger.setMockMethodCallHandler(channel, (call) async {
      called = true;
      return true;
    });

    await const OfflineStoragePlatform().excludeFromBackup(
      r'C:\Follow\offline',
      platform: TargetPlatform.windows,
    );
    await const OfflineStoragePlatform().excludeFromBackup(
      '/data/follow/offline',
      platform: TargetPlatform.android,
    );

    expect(called, isFalse);
  });
}
