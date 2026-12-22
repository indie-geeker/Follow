# Follow security policy

## Supported releases

Only versions currently listed in `downloads.json` are supported public Android or Windows releases. The manifest is intentionally empty until signed artifacts, checksums, certificate fingerprints, installation tests, and publication authorization all exist.

## Reporting a vulnerability

The public security contact and HTTPS support URL are not yet configured. Do not publish this draft website until both values are replaced with monitored destinations owned by the publisher.

When reporting a vulnerability, include the affected version and platform, reproduction steps, observed impact, and whether credentials or invitation links may have been exposed. Do not include passwords, access tokens, refresh tokens, live invitation tokens, private music, private keys, or production database contents.

The project does not promise a response deadline until a monitored security contact is published. Security reports must not be sent to a family member's Follow Server operator unless that operator separately provides a reporting channel.

## Release integrity

Android APK and Windows MSIX files must be verified before publication with:

```bash
node scripts/release/verify-download-manifest.mjs follow-site/downloads.json \
  --artifacts-dir follow-site/releases/<version>
```

The verifier rejects insecure artifact/changelog URLs, duplicate platform versions, missing artifacts, symbolic links, file-size mismatches, and SHA-256 mismatches. Platform signature verification remains a separate mandatory step; a matching hash does not prove an APK or MSIX has a valid trusted signature.
