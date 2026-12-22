import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

void main() {
  test(
    'Windows MSIX declares one full-trust desktop app and invite protocol',
    () {
      final manifest = File(
        'windows/msix/AppxManifest.xml.template',
      ).readAsStringSync();

      expect(manifest, contains('ProcessorArchitecture="x64"'));
      expect(manifest, contains('Name="Windows.Desktop"'));
      expect(manifest, contains('EntryPoint="windows.fullTrustApplication"'));
      expect(manifest, contains('Executable="follow.exe"'));
      expect(manifest, contains('rescap:Capability Name="runFullTrust"'));
      expect(manifest, contains('Category="windows.protocol"'));
      expect(manifest, contains('Name="follow"'));
      expect(manifest, contains('Parameters="&quot;%1&quot;"'));

      for (final placeholder in [
        '__IDENTITY_NAME__',
        '__PUBLISHER__',
        '__PUBLISHER_DISPLAY_NAME__',
        '__DISPLAY_NAME__',
        '__VERSION__',
      ]) {
        expect(manifest, contains(placeholder));
      }
    },
  );

  test('Windows package builder signs by certificate thumbprint', () {
    final script = File(
      '../scripts/release/build-windows-release.ps1',
    ).readAsStringSync();

    expect(script, contains('flutter build windows --release --no-pub'));
    expect(script, contains('Cert:\\CurrentUser\\My'));
    expect(script, contains('[StringComparison]::Ordinal'));
    expect(script, contains('MakeAppx.exe'));
    expect(script, contains('pack'));
    expect(script, contains('SignTool.exe'));
    expect(script, contains('/fd'));
    expect(script, contains('SHA256'));
    expect(script, contains('/sha1'));
    expect(script, contains('/tr'));
    expect(script, contains('/td'));
    expect(script, contains('verify'));
    expect(script, contains('Get-FileHash'));
    expect(script, isNot(contains('CertificatePassword')));
    expect(script, isNot(contains(' /f ')));
    expect(script, isNot(contains('.pfx')));
  });

  test('Windows packaging assets are an explicit release prerequisite', () {
    final readme = File('windows/msix/Assets/README.md').readAsStringSync();
    final script = File(
      '../scripts/release/build-windows-release.ps1',
    ).readAsStringSync();

    for (final asset in [
      'StoreLogo.png',
      'Square44x44Logo.png',
      'Square150x150Logo.png',
    ]) {
      expect(readme, contains(asset));
      expect(script, contains(asset));
    }
    expect(readme, contains('rights-cleared'));
  });
}
