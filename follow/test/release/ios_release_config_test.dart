import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

void main() {
  test('iOS release targets iOS 16 and keeps transport scoped', () {
    final project = File(
      'ios/Runner.xcodeproj/project.pbxproj',
    ).readAsStringSync();
    final targets = RegExp(
      r'IPHONEOS_DEPLOYMENT_TARGET = ([0-9.]+);',
    ).allMatches(project).map((match) => match.group(1)!);

    expect(targets, isNotEmpty);
    expect(
      targets.every((value) => double.parse(value) >= 16),
      isTrue,
      reason: 'Every iOS build configuration must target iOS 16 or newer.',
    );
    expect(
      File('ios/Podfile').readAsStringSync(),
      contains("platform :ios, '16.0'"),
    );

    final info = _readPlist('ios/Runner/Info.plist');
    expect(info, isNot(contains('NSAppTransportSecurity')));
    expect(info['NSCameraUsageDescription'], contains('invitation QR code'));
    expect(info['UIBackgroundModes'], contains('audio'));
    expect(_urlSchemes(info), contains('follow'));
  });

  test('iOS Runner embeds a valid, conservative privacy manifest', () {
    const manifestPath = 'ios/Runner/PrivacyInfo.xcprivacy';
    final manifest = _readPlist(manifestPath);
    final project = File(
      'ios/Runner.xcodeproj/project.pbxproj',
    ).readAsStringSync();

    expect(project, contains('PrivacyInfo.xcprivacy in Resources'));
    expect(project, contains('path = PrivacyInfo.xcprivacy;'));
    _expectPublisherOperatedServerManifest(manifest);
  });

  test('iOS release entitlements contain no unused capabilities', () {
    expect(_readPlist('ios/Runner/Release.entitlements'), {
      'keychain-access-groups': <dynamic>[],
    });
  });

  test('App Store export example uses automatic upload without secrets', () {
    final options = _readPlist('ios/ExportOptions-AppStore.plist.example');
    expect(options, {
      'destination': 'upload',
      'manageAppVersionAndBuildNumber': false,
      'method': 'app-store-connect',
      'signingStyle': 'automatic',
      'stripSwiftSymbols': true,
      'uploadSymbols': true,
    });
  });
}

Map<String, dynamic> _readPlist(String path) {
  final result = Process.runSync('/usr/bin/plutil', [
    '-convert',
    'json',
    '-o',
    '-',
    path,
  ]);
  expect(result.exitCode, 0, reason: '${result.stderr}');
  return Map<String, dynamic>.from(jsonDecode(result.stdout as String) as Map);
}

Iterable<String> _urlSchemes(Map<String, dynamic> info) sync* {
  for (final entry in info['CFBundleURLTypes'] as List<dynamic>? ?? const []) {
    final values = (entry as Map)['CFBundleURLSchemes'] as List<dynamic>?;
    if (values != null) yield* values.cast<String>();
  }
}

void _expectPublisherOperatedServerManifest(Map<String, dynamic> manifest) {
  expect(manifest['NSPrivacyTracking'], isFalse);
  expect(manifest['NSPrivacyTrackingDomains'], isEmpty);
  expect(manifest['NSPrivacyAccessedAPITypes'], isEmpty);

  final collected = (manifest['NSPrivacyCollectedDataTypes'] as List<dynamic>)
      .cast<Map<dynamic, dynamic>>();
  final byType = {
    for (final item in collected) item['NSPrivacyCollectedDataType']: item,
  };
  expect(byType.keys, {
    'NSPrivacyCollectedDataTypeEmailAddress',
    'NSPrivacyCollectedDataTypeUserID',
    'NSPrivacyCollectedDataTypeProductInteraction',
    'NSPrivacyCollectedDataTypeOtherUserContent',
  });
  for (final item in byType.values) {
    expect(item['NSPrivacyCollectedDataTypeLinked'], isTrue);
    expect(item['NSPrivacyCollectedDataTypeTracking'], isFalse);
    expect(item['NSPrivacyCollectedDataTypePurposes'], [
      'NSPrivacyCollectedDataTypePurposeAppFunctionality',
    ]);
  }
}
