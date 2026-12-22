# Follow self-hosted release checklist

This checklist separates automated code-path evidence from signing, physical-device, network, and store evidence. A checked row must link to an artifact or record that names the tested commit/build.

## Release identity

- Version: `TBD`
- Commit: `TBD`
- Server protocol version: `TBD`
- iOS/iPadOS build: `TBD`
- macOS build: `TBD`
- Android artifact SHA-256: `TBD`
- Windows artifact SHA-256: `TBD`

## Automated and disposable-environment evidence

- [ ] Server discovery, invitation, deletion, streaming, and redirect contract tests pass.
- [ ] Database migrations pass from an empty database and the oldest supported schema.
- [ ] Server tests pass against disposable PostgreSQL, Redis, and MinIO services.
- [ ] Administration tests and production build pass.
- [ ] Flutter analysis, unit tests, widget tests, and golden tests pass.
- [ ] Disposable trusted-HTTPS end-to-end lifecycle passes from discovery through account deletion.
- [ ] Cross-origin redirect, changed-instance-ID, expired invitation, token replay, full-disk, interrupted-download, and stale-revision cases pass.

## Physical-device evidence

- [ ] Physical iPhone: install, invite, stream, seek, offline cold start, background audio, interruptions, deletion.
- [ ] Physical iPad: complete lifecycle, adaptive layout, keyboard, Dynamic Type, VoiceOver.
- [ ] Physical Mac: sandbox, Keychain, custom link, offline storage, media keys, sleep/wake, upgrade.
- [ ] Physical Android: signed APK install/upgrade, QR, foreground playback, Bluetooth, offline startup, deletion.
- [ ] Physical Windows: signed MSIX install/upgrade/uninstall, protocol activation, Credential Manager, media keys, sleep/wake.

## Signing and packaging evidence

- [ ] iOS/iPadOS App Store archive is signed, validated, and installs through TestFlight.
- [ ] macOS Mac App Store archive is signed, sandboxed, validated, and installs through beta distribution.
- [ ] Android APK signature, certificate fingerprint, file size, and SHA-256 match the website manifest.
- [ ] Windows MSIX publisher, certificate chain, file size, and SHA-256 match the website manifest.
- [ ] Clean-install, upgrade, and uninstall behavior is recorded for every distribution channel.

## Privacy and store evidence

- [ ] [`privacy-data-map.md`](privacy-data-map.md) has been reviewed against the release commit and dependency lockfiles.
- [ ] Final iOS/iPadOS privacy report matches `PrivacyInfo.xcprivacy`, App Store Connect, and the public policy.
- [ ] Final macOS privacy report matches `PrivacyInfo.xcprivacy`, App Store Connect, and the public policy.
- [ ] Every third-party SDK privacy manifest/signature requirement is satisfied by the submitted archives.
- [ ] Product, support, privacy, terms, and download URLs are live over trusted HTTPS.
- [ ] App Store descriptions and screenshots accurately show the self-hosted client and contain no placeholder data.
- [ ] TestFlight processing completes without privacy, icon, entitlement, SDK, or export-compliance blockers.
- [ ] Mac App Store beta processing completes without sandbox, privacy, icon, or signing blockers.
- [ ] Final iOS/iPadOS App Store processing completes.
- [ ] Final macOS Mac App Store processing completes.

## Reviewer environment and rehearsal

- [ ] Reviewer server remains publicly reachable over a system-trusted HTTPS domain.
- [ ] Reviewer account and invitation work from a fresh external-network device.
- [ ] Demo audio, artwork, and lyrics are original, public-domain, or explicitly licensed, with rights evidence retained.
- [ ] Reviewer notes cover server URL, existing account, sample invitation, offline playback, deletion, and direct self-hosted data flow.
- [ ] A full reviewer rehearsal follows the written notes literally without VPN, LAN, certificate override, or hidden setup.

## Release authorization

- [ ] User explicitly authorizes merging the release branch.
- [ ] User explicitly authorizes deployment of the reviewer/product website environment.
- [ ] User explicitly authorizes Apple submission.
- [ ] User explicitly authorizes Android and Windows publication.

Unchecked rows are not implied by local tests or unsigned builds.
