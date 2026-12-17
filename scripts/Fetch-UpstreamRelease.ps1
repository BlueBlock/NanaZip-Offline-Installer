[CmdletBinding()]
param(
    [string]$UpstreamRepo = 'M2Team/NanaZip',
    [string]$Tag = '',
    [string]$StagingRoot = (Join-Path (Resolve-Path (Join-Path $PSScriptRoot '..')).Path 'staging'),
    [switch]$IncludePrereleases
)

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

function Get-GitHubHeaders {
    $headers = @{
        'Accept'               = 'application/vnd.github+json'
        'User-Agent'           = 'NanaZip-Offline-Installer-Builder'
        'X-GitHub-Api-Version' = '2022-11-28'
    }
    if (-not [string]::IsNullOrWhiteSpace($env:GITHUB_TOKEN)) {
        $headers['Authorization'] = "Bearer $($env:GITHUB_TOKEN)"
    } elseif (-not [string]::IsNullOrWhiteSpace($env:GH_TOKEN)) {
        $headers['Authorization'] = "Bearer $($env:GH_TOKEN)"
    }
    return $headers
}

$headers = Get-GitHubHeaders

if ([string]::IsNullOrWhiteSpace($Tag)) {
    if ($IncludePrereleases) {
        $releases = Invoke-RestMethod -Uri "https://api.github.com/repos/$UpstreamRepo/releases?per_page=10" -Headers $headers
        $release = $releases | Where-Object { -not $_.draft } | Select-Object -First 1
    } else {
        $release = Invoke-RestMethod -Uri "https://api.github.com/repos/$UpstreamRepo/releases/latest" -Headers $headers
    }
} else {
    $release = Invoke-RestMethod -Uri "https://api.github.com/repos/$UpstreamRepo/releases/tags/$Tag" -Headers $headers
}

if ($null -eq $release) {
    throw "No matching release found in $UpstreamRepo."
}

$upstreamTag = [string]$release.tag_name
Write-Host "Selected upstream release: $($release.name) (tag: $upstreamTag, prerelease: $($release.prerelease))"

if (Test-Path $StagingRoot) {
    Remove-Item -Recurse -Force $StagingRoot
}
New-Item -ItemType Directory -Path $StagingRoot -Force | Out-Null

$channelDefinitions = @(
    @{ Name = 'Stable'; Prefix = 'NanaZip' },
    @{ Name = 'Preview'; Prefix = 'NanaZipPreview' }
)

$manifestChannels = @()

foreach ($channelDef in $channelDefinitions) {
    $prefix = $channelDef.Prefix
    $msixAsset = $release.assets | Where-Object { $_.name -match "^$([regex]::Escape($prefix))_.*\.msixbundle$" } | Select-Object -First 1
    $xmlAsset = $release.assets | Where-Object { $_.name -match "^$([regex]::Escape($prefix))_.*\.xml$" } | Select-Object -First 1

    if ($null -eq $msixAsset -or $null -eq $xmlAsset) {
        Write-Host "Channel $($channelDef.Name): paired .msixbundle + .xml not both present in $upstreamTag; skipping."
        continue
    }

    $channelDir = Join-Path $StagingRoot $channelDef.Name
    New-Item -ItemType Directory -Path $channelDir -Force | Out-Null

    $msixDest = Join-Path $channelDir "$prefix.msixbundle"
    $xmlDest = Join-Path $channelDir "$prefix.xml"

    Write-Host "Downloading $($msixAsset.name)..."
    Invoke-WebRequest -Uri $msixAsset.browser_download_url -OutFile $msixDest -Headers @{ 'User-Agent' = 'NanaZip-Offline-Installer-Builder' }

    Write-Host "Downloading $($xmlAsset.name)..."
    Invoke-WebRequest -Uri $xmlAsset.browser_download_url -OutFile $xmlDest -Headers @{ 'User-Agent' = 'NanaZip-Offline-Installer-Builder' }

    $msixHash = (Get-FileHash -Path $msixDest -Algorithm SHA256).Hash.ToLowerInvariant()
    $xmlHash = (Get-FileHash -Path $xmlDest -Algorithm SHA256).Hash.ToLowerInvariant()

    if ($msixAsset.PSObject.Properties['digest'] -and -not [string]::IsNullOrWhiteSpace($msixAsset.digest)) {
        $expectedDigest = ($msixAsset.digest -replace '^sha256:', '').ToLowerInvariant()
        if ($msixHash -ne $expectedDigest) {
            throw "SHA-256 mismatch for $($msixAsset.name)! Expected $expectedDigest, got $msixHash."
        }
    }

    if ($xmlAsset.PSObject.Properties['digest'] -and -not [string]::IsNullOrWhiteSpace($xmlAsset.digest)) {
        $expectedDigest = ($xmlAsset.digest -replace '^sha256:', '').ToLowerInvariant()
        if ($xmlHash -ne $expectedDigest) {
            throw "SHA-256 mismatch for $($xmlAsset.name)! Expected $expectedDigest, got $xmlHash."
        }
    }

    $manifestChannels += [ordered]@{
        channel        = $channelDef.Name
        assetPrefix    = $prefix
        msixAssetName  = $msixAsset.name
        msixUrl        = $msixAsset.browser_download_url
        msixSizeBytes  = (Get-Item $msixDest).Length
        msixSha256     = $msixHash
        xmlAssetName   = $xmlAsset.name
        xmlUrl         = $xmlAsset.browser_download_url
        xmlSizeBytes   = (Get-Item $xmlDest).Length
        xmlSha256      = $xmlHash
    }
}

if ($manifestChannels.Count -eq 0) {
    throw "Upstream release $upstreamTag does not contain any paired .msixbundle + .xml offline license assets."
}

$cleanVersion = $upstreamTag.TrimStart('v', 'V')
$verParts = $cleanVersion.Split('.')
if ($verParts.Length -lt 3) {
    throw "Cannot derive 3-part MSI ProductVersion from upstream tag '$upstreamTag'."
}
$msiProductVersion = "$($verParts[0]).$($verParts[1]).$($verParts[2])"

$policyDefinitions = $null
$policyDir = Join-Path $StagingRoot 'PolicyDefinitions'
$policyEnUsDir = Join-Path $policyDir 'en-US'
$admxUrl = "https://raw.githubusercontent.com/$UpstreamRepo/$upstreamTag/Documents/PolicyDefinitions/NanaZip.admx"
$admlUrl = "https://raw.githubusercontent.com/$UpstreamRepo/$upstreamTag/Documents/PolicyDefinitions/en-US/NanaZip.adml"

New-Item -ItemType Directory -Path $policyEnUsDir -Force | Out-Null
$admxDest = Join-Path $policyDir 'NanaZip.admx'
$admlDest = Join-Path $policyEnUsDir 'NanaZip.adml'

Write-Host "Downloading GPO policy template NanaZip.admx from tag $upstreamTag..."
Invoke-WebRequest -Uri $admxUrl -OutFile $admxDest -Headers @{ 'User-Agent' = 'NanaZip-Offline-Installer-Builder' }

Write-Host "Downloading GPO policy language file en-US/NanaZip.adml from tag $upstreamTag..."
Invoke-WebRequest -Uri $admlUrl -OutFile $admlDest -Headers @{ 'User-Agent' = 'NanaZip-Offline-Installer-Builder' }

# Validate downloaded ADMX/ADML are well-formed XML
[void]([xml](Get-Content -Path $admxDest -Raw))
[void]([xml](Get-Content -Path $admlDest -Raw))

$admxHash = (Get-FileHash -Path $admxDest -Algorithm SHA256).Hash.ToLowerInvariant()
$admlHash = (Get-FileHash -Path $admlDest -Algorithm SHA256).Hash.ToLowerInvariant()

$policyZipName = "NanaZip-GPO-PolicyDefinitions-$cleanVersion.zip"
$policyZipPath = Join-Path $StagingRoot $policyZipName
if (Test-Path $policyZipPath) {
    Remove-Item -LiteralPath $policyZipPath -Force
}

Add-Type -AssemblyName System.IO.Compression.FileSystem
$zipArchive = [System.IO.Compression.ZipFile]::Open($policyZipPath, [System.IO.Compression.ZipArchiveMode]::Create)
try {
    [void][System.IO.Compression.ZipFileExtensions]::CreateEntryFromFile(
        $zipArchive, $admxDest, 'NanaZip.admx', [System.IO.Compression.CompressionLevel]::Optimal)
    [void][System.IO.Compression.ZipFileExtensions]::CreateEntryFromFile(
        $zipArchive, $admlDest, 'en-US/NanaZip.adml', [System.IO.Compression.CompressionLevel]::Optimal)
} finally {
    $zipArchive.Dispose()
}

$policyZipHash = (Get-FileHash -Path $policyZipPath -Algorithm SHA256).Hash.ToLowerInvariant()
$policyDefinitions = [ordered]@{
    zipFileName  = $policyZipName
    zipSizeBytes = (Get-Item $policyZipPath).Length
    zipSha256    = $policyZipHash
    admxUrl      = $admxUrl
    admxSha256   = $admxHash
    admlUrl      = $admlUrl
    admlSha256   = $admlHash
}
Write-Host "Packaged GPO policy templates: $policyZipName ($($policyDefinitions.zipSizeBytes) bytes)"

$manifest = [ordered]@{
    upstreamRepo      = $UpstreamRepo
    upstreamTag       = $upstreamTag
    upstreamName      = [string]$release.name
    upstreamUrl       = [string]$release.html_url
    prerelease        = [bool]$release.prerelease
    publishedAt       = [string]$release.published_at
    msiProductVersion = $msiProductVersion
    channels          = $manifestChannels
    policyDefinitions = $policyDefinitions
}

$manifestPath = Join-Path $StagingRoot 'upstream-manifest.json'
$manifest | ConvertTo-Json -Depth 6 | Set-Content -Path $manifestPath -Encoding UTF8
Write-Host "Wrote manifest to $manifestPath (MSI ProductVersion: $msiProductVersion, Channels: $(($manifestChannels | ForEach-Object { $_.channel }) -join ', '))"
