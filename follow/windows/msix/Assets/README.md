# Windows MSIX artwork

Add the final rights-cleared PNG artwork here before a Windows release. The package builder deliberately stops when any required asset is absent:

- `StoreLogo.png` — 50 x 50 px
- `Square44x44Logo.png` — 44 x 44 px
- `Square150x150Logo.png` — 150 x 150 px
- `Wide310x150Logo.png` — 310 x 150 px
- `SplashScreen.png` — 620 x 300 px

Keep important artwork inside the Windows safe zone and test every tile against light and dark system themes. These files should be exported from the same approved master icon used by the mobile and macOS editions; do not ship the current placeholder icon by accident.
