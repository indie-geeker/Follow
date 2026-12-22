import { createHash } from 'node:crypto';
import { lstat, readFile } from 'node:fs/promises';
import { basename, isAbsolute, resolve, sep } from 'node:path';
import { pathToFileURL } from 'node:url';

const supportedPlatforms = new Set(['android', 'windows']);
const semanticVersion = /^\d+\.\d+\.\d+(?:-[0-9A-Za-z.-]+)?$/;
const sha256 = /^[0-9a-f]{64}$/;
const signingFingerprint = /^SHA256:(?:[0-9A-F]{2}:){31}[0-9A-F]{2}$/;

export class DownloadManifestError extends Error {
  constructor(code, message) {
    super(message);
    this.name = 'DownloadManifestError';
    this.code = code;
  }
}

export async function verifyDownloadManifest({
  manifestPath,
  artifactsDirectory,
  loadRemoteArtifact = fetchRemoteArtifact,
}) {
  if (typeof manifestPath !== 'string' || manifestPath.length === 0) {
    throw invalid('A manifest path is required.');
  }

  const manifest = await readManifest(manifestPath);
  validateManifestShape(manifest);

  const seen = new Set();
  const verified = [];
  for (const entry of manifest.releases) {
    validateRelease(entry);
    const identity = `${entry.platform}@${entry.version}`;
    if (seen.has(identity)) {
      throw new DownloadManifestError(
        'duplicate_release',
        `Duplicate release: ${identity}.`,
      );
    }
    seen.add(identity);

    const artifactName = artifactFileName(entry.artifactUrl);
    const artifact = artifactsDirectory
      ? await readStagedArtifact(artifactsDirectory, artifactName)
      : await readRemoteArtifact(entry.artifactUrl, loadRemoteArtifact);
    verifyBytes(entry, artifact.bytes);
    verified.push(`${identity}:${artifactName}`);
  }

  return { releaseCount: manifest.releases.length, verified };
}

async function readManifest(path) {
  let encoded;
  try {
    encoded = await readFile(path, 'utf8');
  } catch (error) {
    throw new DownloadManifestError(
      'manifest_unreadable',
      `Cannot read manifest: ${error.message}`,
    );
  }

  try {
    return JSON.parse(encoded);
  } catch (error) {
    throw invalid(`Manifest is not valid JSON: ${error.message}`);
  }
}

function validateManifestShape(manifest) {
  if (
    manifest === null ||
    typeof manifest !== 'object' ||
    Array.isArray(manifest) ||
    manifest.schemaVersion !== 1 ||
    !Array.isArray(manifest.releases)
  ) {
    throw invalid('Expected schemaVersion 1 and a releases array.');
  }
}

function validateRelease(entry) {
  if (entry === null || typeof entry !== 'object' || Array.isArray(entry)) {
    throw invalid('Every release must be an object.');
  }
  if (!supportedPlatforms.has(entry.platform)) {
    throw invalid(`Unsupported platform: ${entry.platform}.`);
  }
  if (typeof entry.version !== 'string' || !semanticVersion.test(entry.version)) {
    throw invalid(`Invalid version for ${entry.platform}.`);
  }
  if (typeof entry.minimumOs !== 'string' || entry.minimumOs.trim() === '') {
    throw invalid(`Missing minimumOs for ${entry.platform}@${entry.version}.`);
  }
  if (!Number.isSafeInteger(entry.fileSize) || entry.fileSize <= 0) {
    throw invalid(`Invalid fileSize for ${entry.platform}@${entry.version}.`);
  }
  if (typeof entry.sha256 !== 'string' || !sha256.test(entry.sha256)) {
    throw invalid(`Invalid sha256 for ${entry.platform}@${entry.version}.`);
  }
  if (
    typeof entry.signingFingerprint !== 'string' ||
    !signingFingerprint.test(entry.signingFingerprint)
  ) {
    throw invalid(
      `Invalid signingFingerprint for ${entry.platform}@${entry.version}.`,
    );
  }
  validateHttpsUrl(entry.artifactUrl, 'artifact_url_insecure');
  validateHttpsUrl(entry.changelogUrl, 'changelog_url_insecure');
}

function validateHttpsUrl(value, code) {
  let url;
  try {
    url = new URL(value);
  } catch {
    throw new DownloadManifestError(code, `Invalid HTTPS URL: ${value}.`);
  }
  if (
    url.protocol !== 'https:' ||
    url.username !== '' ||
    url.password !== '' ||
    url.hash !== ''
  ) {
    throw new DownloadManifestError(code, `Invalid HTTPS URL: ${value}.`);
  }
  return url;
}

function artifactFileName(value) {
  const url = validateHttpsUrl(value, 'artifact_url_insecure');
  let name;
  try {
    name = decodeURIComponent(url.pathname.split('/').at(-1) ?? '');
  } catch {
    throw invalid(`Artifact URL has an invalid file name: ${value}.`);
  }
  if (
    name === '' ||
    name === '.' ||
    name === '..' ||
    name.includes('/') ||
    name.includes('\\') ||
    basename(name) !== name
  ) {
    throw invalid(`Artifact URL has an unsafe file name: ${value}.`);
  }
  return name;
}

async function readStagedArtifact(directory, name) {
  const root = resolve(directory);
  const path = resolve(root, name);
  if (isAbsolute(name) || (path !== root && !path.startsWith(`${root}${sep}`))) {
    throw invalid(`Artifact path escapes staging directory: ${name}.`);
  }
  let stats;
  try {
    stats = await lstat(path);
  } catch (error) {
    if (error.code === 'ENOENT') {
      throw new DownloadManifestError(
        'artifact_missing',
        `Staged artifact is missing: ${name}.`,
      );
    }
    throw new DownloadManifestError(
      'artifact_unreadable',
      `Cannot read staged artifact ${name}: ${error.message}`,
    );
  }
  if (stats.isSymbolicLink()) {
    throw new DownloadManifestError(
      'artifact_symlink',
      `Staged artifact must not be a symbolic link: ${name}.`,
    );
  }
  try {
    return { bytes: await readFile(path), finalUrl: null };
  } catch (error) {
    throw new DownloadManifestError(
      'artifact_unreadable',
      `Cannot read staged artifact ${name}: ${error.message}`,
    );
  }
}

async function readRemoteArtifact(url, loader) {
  let artifact;
  try {
    artifact = await loader(url);
  } catch (error) {
    if (error instanceof DownloadManifestError) throw error;
    throw new DownloadManifestError(
      'artifact_download_failed',
      `Cannot download ${url}: ${error.message}`,
    );
  }
  if (
    artifact === null ||
    typeof artifact !== 'object' ||
    !Buffer.isBuffer(artifact.bytes)
  ) {
    throw new DownloadManifestError(
      'artifact_download_failed',
      `Downloader returned invalid bytes for ${url}.`,
    );
  }
  validateHttpsUrl(artifact.finalUrl, 'artifact_redirect_insecure');
  return artifact;
}

function verifyBytes(entry, bytes) {
  const identity = `${entry.platform}@${entry.version}`;
  if (bytes.length !== entry.fileSize) {
    throw new DownloadManifestError(
      'artifact_size_mismatch',
      `${identity} expected ${entry.fileSize} bytes but received ${bytes.length}.`,
    );
  }
  const actualHash = createHash('sha256').update(bytes).digest('hex');
  if (actualHash !== entry.sha256) {
    throw new DownloadManifestError(
      'artifact_hash_mismatch',
      `${identity} SHA-256 does not match the manifest.`,
    );
  }
}

async function fetchRemoteArtifact(url) {
  const response = await fetch(url, { redirect: 'follow' });
  if (!response.ok) {
    throw new DownloadManifestError(
      'artifact_download_failed',
      `${url} returned HTTP ${response.status}.`,
    );
  }
  return {
    bytes: Buffer.from(await response.arrayBuffer()),
    finalUrl: response.url,
  };
}

function invalid(message) {
  return new DownloadManifestError('manifest_invalid', message);
}

async function main(arguments_) {
  const [manifestPath, flag, directory, ...extra] = arguments_;
  if (
    !manifestPath ||
    extra.length > 0 ||
    (flag !== undefined && flag !== '--artifacts-dir') ||
    (flag === '--artifacts-dir' && !directory)
  ) {
    throw new DownloadManifestError(
      'usage',
      'Usage: node verify-download-manifest.mjs <downloads.json> [--artifacts-dir <directory>]',
    );
  }
  const result = await verifyDownloadManifest({
    manifestPath,
    artifactsDirectory: directory,
  });
  process.stdout.write(
    `Verified ${result.releaseCount} release artifact(s).\n${result.verified.join('\n')}\n`,
  );
}

if (process.argv[1] && import.meta.url === pathToFileURL(process.argv[1]).href) {
  main(process.argv.slice(2)).catch((error) => {
    const message =
      error instanceof DownloadManifestError ? error.message : String(error);
    process.stderr.write(`${message}\n`);
    process.exitCode = 1;
  });
}
