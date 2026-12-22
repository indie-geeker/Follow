import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

void main() {
  test('Android release requires a dedicated external signing key', () {
    final gradle = File('android/app/build.gradle.kts').readAsStringSync();

    expect(gradle, contains('rootProject.file("key.properties")'));
    expect(gradle, contains('create("release")'));
    expect(gradle, contains('signingConfigs.getByName("release")'));
    expect(gradle, contains('Release signing configuration is missing'));
    expect(gradle, isNot(contains('signingConfigs.getByName("debug")')));
    expect(gradle, isNot(contains('TODO: Add your own signing config')));

    final example = File('android/key.properties.example').readAsStringSync();
    for (final key in [
      'storeFile',
      'storePassword',
      'keyAlias',
      'keyPassword',
    ]) {
      expect(example, contains('$key='));
    }
    expect(example, contains('<outside-repository-keystore-path>'));

    final ignore = File('.gitignore').readAsStringSync();
    expect(ignore, contains('/android/key.properties'));
    expect(ignore, contains('/android/*.jks'));
    expect(ignore, contains('/android/*.keystore'));
  });

  test('Android publication version has an explicit version code', () {
    final pubspec = File('pubspec.yaml').readAsStringSync();
    expect(pubspec, contains('version: 0.1.0+1'));

    final gradle = File('android/app/build.gradle.kts').readAsStringSync();
    expect(gradle, contains('versionCode = flutter.versionCode'));
    expect(gradle, contains('versionName = flutter.versionName'));
  });

  test('Android release permits only system-trusted HTTPS transport', () {
    final manifest = File(
      'android/app/src/main/AndroidManifest.xml',
    ).readAsStringSync();
    final network = File(
      'android/app/src/main/res/xml/network_security_config.xml',
    ).readAsStringSync();

    expect(manifest, contains('android:networkSecurityConfig'));
    expect(network, contains('cleartextTrafficPermitted="false"'));
    expect(network, contains('<certificates src="system"'));
    expect(network, isNot(contains('<certificates src="user"')));
    expect(network, isNot(contains('<domain-config')));
  });

  test('Android invitation and media service declarations stay exact', () {
    final manifest = File(
      'android/app/src/main/AndroidManifest.xml',
    ).readAsStringSync();

    expect(manifest, contains('android:scheme="follow"'));
    expect(manifest, contains('android:host="join"'));
    expect(manifest, contains('android:path=""'));
    expect(manifest, contains('android.permission.CAMERA'));
    expect(
      manifest,
      contains('android.permission.FOREGROUND_SERVICE_MEDIA_PLAYBACK'),
    );
    expect(manifest, contains('android:foregroundServiceType="mediaPlayback"'));
    expect(
      manifest,
      contains('com.ryanheise.audioservice.MediaButtonReceiver'),
    );
  });
}
