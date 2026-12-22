# Windows website release

Follow for Windows is distributed as a signed x64 MSIX from the product website. MSIX supplies a stable package identity for upgrades and registers the exact `follow://` invitation protocol without a custom installer writing registry keys.

## Publisher setup

Before the first public release, decide and retain these permanent values:

- A publisher-owned package identity name.
- The final product display name and publisher display name.
- A production code-signing certificate installed in `Cert:\CurrentUser\My`, with an accessible private key.
- An HTTPS RFC 3161 timestamp service supported by the certificate issuer.

The manifest Publisher must match the signing certificate Subject exactly, including field order, spaces, and punctuation. Prefer a certificate that chains to a Windows-trusted code-signing authority or Azure Artifact Signing. A private self-signed certificate makes every family device install and trust a public certificate manually; never place that certificate in Trusted Root unless it is actually a root CA.

Microsoft references:

- [Generate MSIX package components](https://learn.microsoft.com/windows/msix/desktop/desktop-to-uwp-manual-conversion)
- [Sign an app package with SignTool](https://learn.microsoft.com/windows/msix/package/sign-app-package-using-signtool)
- [MSIX troubleshooting and publisher matching](https://learn.microsoft.com/windows/msix/msix-troubleshooting-guide)

## Prepare artwork

Export the final approved icon master into every PNG named in `follow/windows/msix/Assets/README.md`. The build deliberately stops while those release assets are absent, so the placeholder runner icon cannot silently become the public package identity.

## Build and sign on Windows

On a Windows x64 machine with FVM, Visual Studio's Desktop development with C++ workload, and the Windows 10/11 SDK:

```powershell
.\scripts\release\build-windows-release.ps1 `
  -IdentityName 'YOUR.PERMANENT.IDENTITY' `
  -Publisher 'CN=EXACT CERTIFICATE SUBJECT' `
  -PublisherDisplayName 'YOUR PUBLISHER NAME' `
  -DisplayName 'YOUR APP NAME' `
  -CertificateThumbprint '40_HEX_SHA1_THUMBPRINT' `
  -TimestampUrl 'https://YOUR-ISSUER-TIMESTAMP-URL'
```

The script derives `0.1.0.1` from Flutter version `0.1.0+1`, builds the Windows release, creates the MSIX, signs by certificate thumbprint without putting a PFX password in argv, verifies the signature, and prints package and certificate SHA-256 values.

## Acceptance before publication

- Validate the manifest with `MakeAppx.exe` and the signature with `SignTool.exe` on the release machine.
- Install on a clean physical Windows 10 and Windows 11 device.
- Upgrade an older production-signed build without losing server selection, credentials, playlists, or offline metadata.
- Open an exact `follow://join#...` invitation and confirm the existing process receives it once.
- Verify login, streaming, background playback, media keys, sleep/wake, download, logout, uninstall, and reinstall against the public HTTPS family server.
- Record the certificate subject, issuer, validity, and SHA-256 fingerprint in the website release evidence file.
- Add the final HTTPS URL, byte size, and file SHA-256 to `follow-site/downloads.json`, then run the download-manifest verifier.

Do not publish when the final identity or artwork is missing, the certificate Subject differs, the timestamp is absent, signing or verification fails, the website digest differs, or clean-device install and upgrade evidence is missing.
