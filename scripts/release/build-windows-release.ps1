[CmdletBinding()]
param(
    [Parameter(Mandatory = $true)]
    [ValidatePattern('^[A-Za-z0-9.-]{3,50}$')]
    [string]$IdentityName,

    [Parameter(Mandatory = $true)]
    [string]$Publisher,

    [Parameter(Mandatory = $true)]
    [string]$PublisherDisplayName,

    [Parameter(Mandatory = $true)]
    [string]$DisplayName,

    [Parameter(Mandatory = $true)]
    [ValidatePattern('^(?:[A-Fa-f0-9]{2}\s*){20}$')]
    [string]$CertificateThumbprint,

    [Parameter(Mandatory = $true)]
    [ValidatePattern('^https://')]
    [string]$TimestampUrl,

    [ValidatePattern('^\d+\.\d+\.\d+\.\d+$')]
    [string]$Version
)

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

if ($env:OS -ne 'Windows_NT') {
    throw 'Windows release packages must be built and signed on Windows.'
}

function Resolve-WindowsSdkTool {
    param([Parameter(Mandatory = $true)][string]$Name)

    $command = Get-Command $Name -ErrorAction SilentlyContinue
    if ($null -ne $command) {
        return $command.Source
    }

    $kitsRoot = Join-Path ${env:ProgramFiles(x86)} 'Windows Kits\10\bin'
    $matches = @(Get-ChildItem -Path (Join-Path $kitsRoot "*\x64\$Name") `
        -File -ErrorAction SilentlyContinue | Sort-Object FullName)
    if ($matches.Count -eq 0) {
        throw "Unable to locate $Name. Install the Windows 10/11 SDK."
    }
    return $matches[-1].FullName
}

function Escape-XmlValue {
    param([Parameter(Mandatory = $true)][string]$Value)
    return [Security.SecurityElement]::Escape($Value)
}

$repositoryDirectory = (Resolve-Path (Join-Path $PSScriptRoot '..\..')).Path
$flutterDirectory = Join-Path $repositoryDirectory 'follow'
$manifestTemplatePath = Join-Path $flutterDirectory 'windows\msix\AppxManifest.xml.template'
$assetDirectory = Join-Path $flutterDirectory 'windows\msix\Assets'
$releaseDirectory = Join-Path $flutterDirectory 'build\windows\x64\runner\Release'
$outputDirectory = Join-Path $flutterDirectory 'build\windows\msix'

$requiredAssets = @(
    'StoreLogo.png',
    'Square44x44Logo.png',
    'Square150x150Logo.png',
    'Wide310x150Logo.png',
    'SplashScreen.png'
)
foreach ($asset in $requiredAssets) {
    $assetPath = Join-Path $assetDirectory $asset
    if (-not (Test-Path -LiteralPath $assetPath -PathType Leaf)) {
        throw "Missing approved Windows MSIX artwork: $assetPath"
    }
}

if ([string]::IsNullOrWhiteSpace($Version)) {
    $pubspecPath = Join-Path $flutterDirectory 'pubspec.yaml'
    $pubspecLine = Select-String -Path $pubspecPath `
        -Pattern '^version:\s*(\d+)\.(\d+)\.(\d+)\+(\d+)\s*$' |
        Select-Object -First 1
    if ($null -eq $pubspecLine) {
        throw 'pubspec.yaml must use a numeric version with an explicit build number.'
    }
    $Version = '{0}.{1}.{2}.{3}' -f `
        $pubspecLine.Matches[0].Groups[1].Value,
        $pubspecLine.Matches[0].Groups[2].Value,
        $pubspecLine.Matches[0].Groups[3].Value,
        $pubspecLine.Matches[0].Groups[4].Value
}

$versionParts = $Version.Split('.')
if ($versionParts.Where({ [int64]$_ -gt 65535 }).Count -gt 0) {
    throw 'Every MSIX version component must be between 0 and 65535.'
}

$normalizedThumbprint = $CertificateThumbprint.Replace(' ', '').ToUpperInvariant()
$certificatePath = "Cert:\CurrentUser\My\$normalizedThumbprint"
if (-not (Test-Path -LiteralPath $certificatePath)) {
    throw "Signing certificate is missing from Cert:\CurrentUser\My: $normalizedThumbprint"
}
$certificate = Get-Item -LiteralPath $certificatePath
if (-not $certificate.HasPrivateKey) {
    throw 'The selected signing certificate has no accessible private key.'
}
if (-not [string]::Equals(
        $certificate.Subject,
        $Publisher,
        [StringComparison]::Ordinal
    )) {
    throw "Manifest Publisher must exactly match certificate Subject: $($certificate.Subject)"
}
if ($certificate.NotAfter -le (Get-Date)) {
    throw "The signing certificate expired at $($certificate.NotAfter.ToUniversalTime())."
}

$makeAppx = Resolve-WindowsSdkTool -Name 'MakeAppx.exe'
$signTool = Resolve-WindowsSdkTool -Name 'SignTool.exe'

Push-Location $flutterDirectory
try {
    & fvm flutter build windows --release --no-pub
    if ($LASTEXITCODE -ne 0) {
        throw "Flutter Windows release build failed with exit code $LASTEXITCODE."
    }
}
finally {
    Pop-Location
}

if (-not (Test-Path -LiteralPath $releaseDirectory -PathType Container)) {
    throw "Flutter release directory was not produced: $releaseDirectory"
}

New-Item -ItemType Directory -Path $outputDirectory -Force | Out-Null
$outputPackage = Join-Path $outputDirectory "$IdentityName-$Version-x64.msix"
if (Test-Path -LiteralPath $outputPackage) {
    throw "Refusing to overwrite an existing release package: $outputPackage"
}

$stagingDirectory = Join-Path $env:TEMP ("follow-msix-" + [IO.Path]::GetRandomFileName())
New-Item -ItemType Directory -Path $stagingDirectory | Out-Null
try {
    Copy-Item -Path (Join-Path $releaseDirectory '*') `
        -Destination $stagingDirectory -Recurse
    $stagingAssets = Join-Path $stagingDirectory 'Assets'
    New-Item -ItemType Directory -Path $stagingAssets | Out-Null
    foreach ($asset in $requiredAssets) {
        Copy-Item -LiteralPath (Join-Path $assetDirectory $asset) `
            -Destination (Join-Path $stagingAssets $asset)
    }

    $manifest = Get-Content -LiteralPath $manifestTemplatePath -Raw
    $manifest = $manifest.Replace('__IDENTITY_NAME__', (Escape-XmlValue $IdentityName))
    $manifest = $manifest.Replace('__PUBLISHER__', (Escape-XmlValue $Publisher))
    $manifest = $manifest.Replace(
        '__PUBLISHER_DISPLAY_NAME__',
        (Escape-XmlValue $PublisherDisplayName)
    )
    $manifest = $manifest.Replace('__DISPLAY_NAME__', (Escape-XmlValue $DisplayName))
    $manifest = $manifest.Replace('__VERSION__', $Version)
    Set-Content -LiteralPath (Join-Path $stagingDirectory 'AppxManifest.xml') `
        -Value $manifest -Encoding UTF8

    & $makeAppx pack /d $stagingDirectory /p $outputPackage /o
    if ($LASTEXITCODE -ne 0) {
        throw "MakeAppx.exe failed with exit code $LASTEXITCODE."
    }
}
finally {
    Remove-Item -LiteralPath $stagingDirectory -Recurse -Force
}

& $signTool sign /fd SHA256 /sha1 $normalizedThumbprint `
    /tr $TimestampUrl /td SHA256 $outputPackage
if ($LASTEXITCODE -ne 0) {
    throw "SignTool.exe signing failed with exit code $LASTEXITCODE."
}

& $signTool verify /pa /all /v $outputPackage
if ($LASTEXITCODE -ne 0) {
    throw "SignTool.exe verification failed with exit code $LASTEXITCODE."
}

$sha256 = Get-FileHash -LiteralPath $outputPackage -Algorithm SHA256
$certificateHasher = [Security.Cryptography.SHA256]::Create()
try {
    $certificateFingerprint = [BitConverter]::ToString(
        $certificateHasher.ComputeHash($certificate.RawData)
    ).Replace('-', '')
}
finally {
    $certificateHasher.Dispose()
}

Write-Output "Verified signed MSIX: $outputPackage"
Write-Output "MSIX SHA-256: $($sha256.Hash)"
Write-Output "Certificate Subject: $($certificate.Subject)"
Write-Output "Certificate SHA-256: $certificateFingerprint"
