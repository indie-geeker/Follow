import assert from 'node:assert/strict';
import { createHash } from 'node:crypto';
import { mkdtempSync, rmSync, symlinkSync, writeFileSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { join } from 'node:path';
import test from 'node:test';

import {
  DownloadManifestError,
  verifyDownloadManifest,
} from './verify-download-manifest.mjs';

test('verifies staged Android and Windows artifacts by size and SHA-256', async () => {
  await withFixture(async ({ root, writeArtifact, writeManifest }) => {
    const android = Buffer.from('signed-android-artifact');
    const windows = Buffer.from('signed-windows-artifact');
    writeArtifact('follow-1.2.3.apk', android);
    writeArtifact('follow-1.2.3.msix', windows);
    const manifestPath = writeManifest([
      release({
        platform: 'android',
        artifactUrl: 'https://downloads.example.com/follow-1.2.3.apk',
        bytes: android,
      }),
      release({
        platform: 'windows',
        artifactUrl: 'https://downloads.example.com/follow-1.2.3.msix',
        bytes: windows,
      }),
    ]);

    const result = await verifyDownloadManifest({
      manifestPath,
      artifactsDirectory: root,
    });

    assert.deepEqual(result, {
      releaseCount: 2,
      verified: [
        'android@1.2.3:follow-1.2.3.apk',
        'windows@1.2.3:follow-1.2.3.msix',
      ],
    });
  });
});

test('rejects insecure URLs and duplicate platform versions', async (t) => {
  await t.test('HTTP artifact URL', async () => {
    await withFixture(async ({ root, writeArtifact, writeManifest }) => {
      const bytes = Buffer.from('artifact');
      writeArtifact('follow.apk', bytes);
      const manifestPath = writeManifest([
        release({
          platform: 'android',
          artifactUrl: 'http://downloads.example.com/follow.apk',
          bytes,
        }),
      ]);

      await assert.rejects(
        verifyDownloadManifest({
          manifestPath,
          artifactsDirectory: root,
        }),
        errorWithCode('artifact_url_insecure'),
      );
    });
  });

  await t.test('duplicate platform and version', async () => {
    await withFixture(async ({ root, writeArtifact, writeManifest }) => {
      const first = Buffer.from('first');
      const second = Buffer.from('second');
      writeArtifact('one.apk', first);
      writeArtifact('two.apk', second);
      const manifestPath = writeManifest([
        release({
          platform: 'android',
          artifactUrl: 'https://downloads.example.com/one.apk',
          bytes: first,
        }),
        release({
          platform: 'android',
          artifactUrl: 'https://downloads.example.com/two.apk',
          bytes: second,
        }),
      ]);

      await assert.rejects(
        verifyDownloadManifest({
          manifestPath,
          artifactsDirectory: root,
        }),
        errorWithCode('duplicate_release'),
      );
    });
  });
});

test('rejects missing, size-mismatched, and hash-mismatched artifacts', async (t) => {
  for (const scenario of [
    {
      name: 'missing artifact',
      expectedCode: 'artifact_missing',
      mutate: () => {},
    },
    {
      name: 'wrong size',
      expectedCode: 'artifact_size_mismatch',
      mutate: ({ writeArtifact }) => writeArtifact('follow.apk', 'different'),
    },
    {
      name: 'wrong hash',
      expectedCode: 'artifact_hash_mismatch',
      mutate: ({ writeArtifact }) => writeArtifact('follow.apk', 'same-size'),
      manifestBytes: Buffer.from('bad-hash!'),
    },
  ]) {
    await t.test(scenario.name, async () => {
      await withFixture(async ({ root, writeArtifact, writeManifest }) => {
        const expected = scenario.manifestBytes ?? Buffer.from('expected');
        scenario.mutate({ writeArtifact });
        const manifestPath = writeManifest([
          release({
            platform: 'android',
            artifactUrl: 'https://downloads.example.com/follow.apk',
            bytes: expected,
          }),
        ]);

        await assert.rejects(
          verifyDownloadManifest({
            manifestPath,
            artifactsDirectory: root,
          }),
          errorWithCode(scenario.expectedCode),
        );
      });
    });
  }
});

test('downloads and verifies HTTPS artifacts when no staging directory is used', async () => {
  await withFixture(async ({ writeManifest }) => {
    const bytes = Buffer.from('remote-signed-artifact');
    const manifestPath = writeManifest([
      release({
        platform: 'android',
        artifactUrl: 'https://downloads.example.com/follow.apk',
        bytes,
      }),
    ]);
    const requested = [];

    const result = await verifyDownloadManifest({
      manifestPath,
      loadRemoteArtifact: async (url) => {
        requested.push(url);
        return { bytes, finalUrl: url };
      },
    });

    assert.deepEqual(requested, [
      'https://downloads.example.com/follow.apk',
    ]);
    assert.equal(result.releaseCount, 1);
  });
});

test('rejects a staged artifact symlink', async () => {
  await withFixture(async ({ root, writeArtifact, writeManifest }) => {
    const bytes = Buffer.from('signed-artifact');
    writeArtifact('real.apk', bytes);
    symlinkSync('real.apk', join(root, 'follow.apk'));
    const manifestPath = writeManifest([
      release({
        platform: 'android',
        artifactUrl: 'https://downloads.example.com/follow.apk',
        bytes,
      }),
    ]);

    await assert.rejects(
      verifyDownloadManifest({
        manifestPath,
        artifactsDirectory: root,
      }),
      errorWithCode('artifact_symlink'),
    );
  });
});

function release({ platform, artifactUrl, bytes }) {
  return {
    platform,
    version: '1.2.3',
    minimumOs: platform === 'android' ? 'Android 8.0' : 'Windows 10 1809',
    fileSize: bytes.length,
    sha256: createHash('sha256').update(bytes).digest('hex'),
    signingFingerprint: `SHA256:${'AB:'.repeat(31)}AB`,
    changelogUrl: 'https://downloads.example.com/changelog/1.2.3',
    artifactUrl,
  };
}

function errorWithCode(code) {
  return (error) =>
    error instanceof DownloadManifestError && error.code === code;
}

async function withFixture(callback) {
  const root = mkdtempSync(join(tmpdir(), 'follow-download-manifest-'));
  try {
    const writeArtifact = (name, bytes) =>
      writeFileSync(join(root, name), bytes);
    const writeManifest = (releases) => {
      const path = join(root, 'downloads.json');
      writeFileSync(
        path,
        `${JSON.stringify({ schemaVersion: 1, releases }, null, 2)}\n`,
      );
      return path;
    };
    await callback({ root, writeArtifact, writeManifest });
  } finally {
    rmSync(root, { recursive: true, force: true });
  }
}
