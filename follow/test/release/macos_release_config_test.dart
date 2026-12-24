import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

void main() {
  test('macOS release targets macOS 13 and registers as a music app', () {
    final project = File(
      'macos/Runner.xcodeproj/project.pbxproj',
    ).readAsStringSync();
    final targets = RegExp(
      r'MACOSX_DEPLOYMENT_TARGET = ([0-9.]+);',
    ).allMatches(project).map((match) => match.group(1)!);

    expect(targets, isNotEmpty);
    expect(
      targets.every((value) => double.parse(value) >= 13),
      isTrue,
      reason: 'Every macOS build configuration must target macOS 13 or newer.',
    );
    expect(
      File('macos/Podfile').readAsStringSync(),
      contains("platform :osx, '13.0'"),
    );

    final info = _readPlist('macos/Runner/Info.plist');
    expect(info['LSApplicationCategoryType'], 'public.app-category.music');
    expect(_urlSchemes(info), contains('follow'));
  });

  test('macOS Runner embeds a valid, conservative privacy manifest', () {
    const manifestPath = 'macos/Runner/PrivacyInfo.xcprivacy';
    final manifest = _readPlist(manifestPath);
    final project = File(
      'macos/Runner.xcodeproj/project.pbxproj',
    ).readAsStringSync();

    expect(project, contains('PrivacyInfo.xcprivacy in Resources'));
    expect(project, contains('path = Runner/PrivacyInfo.xcprivacy;'));
    _expectPublisherOperatedServerManifest(manifest);
  });

  test('Mac App Store release uses only its required sandbox capabilities', () {
    final entitlements = _readPlist('macos/Runner/Release.entitlements');
    expect(entitlements, {
      'com.apple.security.app-sandbox': true,
      'com.apple.security.network.client': true,
      'com.apple.security.files.user-selected.read-write': true,
      'com.apple.security.files.bookmarks.app-scope': true,
      'keychain-access-groups': <dynamic>[],
    });

    final project = File(
      'macos/Runner.xcodeproj/project.pbxproj',
    ).readAsStringSync();
    expect(project, contains('ENABLE_HARDENED_RUNTIME = YES;'));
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
