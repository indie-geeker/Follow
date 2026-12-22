import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

void main() {
  test('iOS registers the follow scheme and truthful QR camera purpose', () {
    final plist = File('ios/Runner/Info.plist').readAsStringSync();
    expect(plist, contains('<string>follow</string>'));
    expect(plist, contains('<key>FlutterDeepLinkingEnabled</key>\n\t<false/>'));
    expect(plist, contains('<key>NSCameraUsageDescription</key>'));
    expect(plist, contains('invitation QR code'));
  });

  test('macOS registers links without requesting camera access', () {
    final plist = File('macos/Runner/Info.plist').readAsStringSync();
    expect(plist, contains('<string>follow</string>'));
    expect(plist, isNot(contains('NSCameraUsageDescription')));
  });

  test('Android handles only follow join links and requests camera', () {
    final manifest = File(
      'android/app/src/main/AndroidManifest.xml',
    ).readAsStringSync();
    expect(manifest, contains('android.permission.CAMERA'));
    expect(manifest, contains('android:name="flutter_deeplinking_enabled"'));
    expect(manifest, contains('android:value="false"'));
    expect(manifest, contains('android:scheme="follow"'));
    expect(manifest, contains('android:host="join"'));
    expect(manifest, contains('android:path=""'));
  });

  test('Windows forwards warm protocol activation to the running app', () {
    final main = File('windows/runner/main.cpp').readAsStringSync();
    expect(main, contains('app_links/app_links_plugin_c_api.h'));
    expect(main, contains('SendAppLinkToInstance()'));
  });

  test('server landing page keeps invitation secrets in the URL fragment', () {
    final html = File(
      '../follow-server/src/Follow.Api/wwwroot/invite/index.html',
    ).readAsStringSync();
    final script = File(
      '../follow-server/src/Follow.Api/wwwroot/invite/invite.js',
    ).readAsStringSync();

    expect(html, contains('name="referrer" content="no-referrer"'));
    expect(html, contains("connect-src 'none'"));
    expect(html, contains('src="/invite/invite.js"'));
    expect(script, contains('window.location.hash'));
    expect(script, contains('window.location.origin'));
    expect(script, contains('window.history.replaceState'));
    expect(script, isNot(contains('fetch(')));
    expect(script, isNot(contains('XMLHttpRequest')));
    expect(script, isNot(contains('console.')));
    expect(script, isNot(contains('analytics')));
    expect(
      script.indexOf('window.history.replaceState'),
      lessThan(script.indexOf("keys.some")),
      reason: 'the fragment must be cleared before validation can fail',
    );
  });
}
