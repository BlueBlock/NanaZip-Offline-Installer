[CmdletBinding()]
param(
    [string]$ArtifactsDir = (Join-Path (Resolve-Path (Join-Path $PSScriptRoot '..')).Path 'artifacts')
)

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

$manifestPath = Join-Path $ArtifactsDir 'upstream-manifest.json'
$sumsPath = Join-Path $ArtifactsDir 'SHA256SUMS.txt'
$outputPath = Join-Path $ArtifactsDir 'release-notes.md'

$manifest = Get-Content -Path $manifestPath -Raw | ConvertFrom-Json
$sums = Get-Content -Path $sumsPath
$bt = [char]96
$fence = "$bt$bt$bt"

$notes = @(
    "## Offline & Active Directory GPO MSI Installers for $($manifest.upstreamName)"
    ""
    "These Windows Installer (${bt}.msi${bt}) packages wrap the **unmodified, official Microsoft Store-signed** ${bt}.msixbundle${bt} and offline ${bt}.xml${bt} license files from [$($manifest.upstreamRepo) $($manifest.upstreamTag)]($($manifest.upstreamUrl))."
    ""
    "### Quick Usage"
    "- **Interactive:** Double-click the ${bt}.msi${bt} for your architecture (${bt}x64${bt} or ${bt}arm64${bt})."
    "- **Silent / Scripted:** ${bt}msiexec /i NanaZip-Offline-$($manifest.msiProductVersion)-x64.msi /qn${bt}"
    "- **Active Directory GPO:** Assign under *Computer Configuration -> Policies -> Software Settings -> Software installation*."
)

if ($manifest.PSObject.Properties['policyDefinitions'] -and $null -ne $manifest.policyDefinitions) {
    $notes += "- **ADMX / ADML Templates:** Extract ${bt}$($manifest.policyDefinitions.zipFileName)${bt} directly into ${bt}\\<domain>\SYSVOL\<domain>\Policies\PolicyDefinitions\${bt}."
}

$notes += @(
    ""
    "### Embedded Upstream Payloads & GPO Templates (SHA-256 Verification)"
    "| Channel / Scope | Upstream Asset | SHA-256 |"
    "|---|---|---|"
)

foreach ($ch in $manifest.channels) {
    $notes += "| $($ch.channel) | [$($ch.msixAssetName)]($($ch.msixUrl)) | ${bt}$($ch.msixSha256)${bt} |"
    $notes += "| $($ch.channel) | [$($ch.xmlAssetName)]($($ch.xmlUrl)) | ${bt}$($ch.xmlSha256)${bt} |"
}

if ($manifest.PSObject.Properties['policyDefinitions'] -and $null -ne $manifest.policyDefinitions) {
    $pd = $manifest.policyDefinitions
    $notes += "| GPO Policy | [NanaZip.admx]($($pd.admxUrl)) | ${bt}$($pd.admxSha256)${bt} |"
    $notes += "| GPO Policy | [en-US/NanaZip.adml]($($pd.admlUrl)) | ${bt}$($pd.admlSha256)${bt} |"
}

$notes += ""
$notes += "### Release Asset Checksums (SHA-256)"
$notes += "${fence}text"
$notes += $sums
$notes += $fence

$notes | Set-Content -Path $outputPath -Encoding UTF8
Write-Host "Wrote release notes to $outputPath"
