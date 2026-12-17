[CmdletBinding()]
param(
    [string]$StagingRoot = (Join-Path (Resolve-Path (Join-Path $PSScriptRoot '..')).Path 'staging'),
    [string]$ArtifactsDir = (Join-Path (Resolve-Path (Join-Path $PSScriptRoot '..')).Path 'artifacts'),
    [string[]]$Architectures = @('x64', 'arm64'),
    [switch]$SkipDefenderScan
)

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

$repoRoot = (Resolve-Path (Join-Path $PSScriptRoot '..')).Path
$solutionPath = Join-Path $repoRoot 'NanaZipOffline.slnx'
$wixProjPath = Join-Path $repoRoot 'src\NanaZipOffline.Installer\NanaZipOffline.Installer.wixproj'
$helperBinDir = Join-Path $repoRoot 'src\NanaZipOffline.Helper\bin\Release\net48'
$manifestPath = Join-Path $StagingRoot 'upstream-manifest.json'

if (-not (Test-Path $manifestPath)) {
    throw "Manifest not found at '$manifestPath'. Run scripts/Fetch-UpstreamRelease.ps1 first."
}

$manifest = Get-Content -Path $manifestPath -Raw | ConvertFrom-Json

Write-Host "=== 1. Building Core & Helper (Release) ==="
dotnet build $solutionPath -c Release
if ($LASTEXITCODE -ne 0) { throw "dotnet build failed with exit code $LASTEXITCODE" }

Write-Host "=== 2. Running Unit Tests ==="
dotnet test $solutionPath -c Release --no-build
if ($LASTEXITCODE -ne 0) { throw "dotnet test failed with exit code $LASTEXITCODE" }

Write-Host "=== 3. Checking NuGet Package Vulnerabilities ==="
$auditOutput = dotnet list $solutionPath package --vulnerable --include-transitive 2>&1 | Out-String
Write-Host $auditOutput
if ($LASTEXITCODE -ne 0) { throw "dotnet list package --vulnerable failed with exit code $LASTEXITCODE" }
if ($auditOutput -match 'has the following vulnerable packages') {
    throw "Vulnerable NuGet packages detected!"
}

if (Test-Path $ArtifactsDir) {
    Remove-Item -Recurse -Force $ArtifactsDir
}
New-Item -ItemType Directory -Path $ArtifactsDir -Force | Out-Null

$builtMsis = @()

Write-Host "=== 4. Building WiX v7 MSI Packages ==="
foreach ($channelInfo in $manifest.channels) {
    $channel = [string]$channelInfo.channel
    $payloadDir = Join-Path $StagingRoot $channel

    foreach ($arch in $Architectures) {
        Write-Host "Building MSI: Channel=$channel Arch=$arch Version=$($manifest.msiProductVersion) (Upstream: $($manifest.upstreamTag))"
        $msiOutDir = Join-Path $repoRoot "src\NanaZipOffline.Installer\bin\Release\$channel\$arch\"

        dotnet build $wixProjPath `
            -c Release `
            "-p:Channel=$channel" `
            "-p:InstallerPlatform=$arch" `
            "-p:ProductVersion=$($manifest.msiProductVersion)" `
            "-p:UpstreamVersion=$($manifest.upstreamTag.TrimStart('v', 'V'))" `
            "-p:PayloadDir=$payloadDir" `
            "-p:HelperDir=$helperBinDir" `
            "-p:OutputPath=$msiOutDir"

        if ($LASTEXITCODE -ne 0) {
            throw "WiX MSI build failed for Channel=$channel Arch=$arch (exit code $LASTEXITCODE)."
        }

        $msiFile = Get-ChildItem -Path $msiOutDir -Filter '*.msi' | Select-Object -First 1
        if ($null -eq $msiFile) {
            throw "Expected .msi output not found in $msiOutDir."
        }

        $destMsi = Join-Path $ArtifactsDir $msiFile.Name
        Copy-Item -Path $msiFile.FullName -Destination $destMsi -Force
        $builtMsis += Get-Item $destMsi
    }
}

Copy-Item -Path $manifestPath -Destination (Join-Path $ArtifactsDir 'upstream-manifest.json') -Force

if (-not $SkipDefenderScan) {
    $mpCmdRun = Join-Path $env:ProgramFiles 'Windows Defender\MpCmdRun.exe'
    if (Test-Path $mpCmdRun) {
        Write-Host "=== 5. Scanning Artifacts with Windows Defender ==="
        & $mpCmdRun -Scan -ScanType 3 -File $ArtifactsDir -DisableRemediation
        if ($LASTEXITCODE -ne 0) {
            throw "Windows Defender scan failed or detected threats (exit code $LASTEXITCODE)."
        }
    } else {
        Write-Host "Windows Defender CLI not found at $mpCmdRun; skipping local scan."
    }
}

Write-Host "=== 6. Generating SHA256SUMS.txt ==="
$checksumLines = @()
foreach ($msi in ($builtMsis | Sort-Object Name)) {
    $hash = (Get-FileHash -Path $msi.FullName -Algorithm SHA256).Hash.ToLowerInvariant()
    $checksumLines += "$hash  $($msi.Name)"
}
$checksumPath = Join-Path $ArtifactsDir 'SHA256SUMS.txt'
$checksumLines | Set-Content -Path $checksumPath -Encoding ASCII

Write-Host "Build completed successfully. Artifacts in ${ArtifactsDir}:"
Get-ChildItem -Path $ArtifactsDir | ForEach-Object {
    $sizeMb = [Math]::Round($_.Length / 1MB, 2)
    Write-Host "  $($_.Name) ($sizeMb MB)"
}
