[CmdletBinding()]
param(
    [string]$StagingRoot = (Join-Path (Resolve-Path (Join-Path $PSScriptRoot '..')).Path 'staging'),
    [string]$ArtifactsDir = (Join-Path (Resolve-Path (Join-Path $PSScriptRoot '..')).Path 'artifacts'),
    [string[]]$Architectures = @('x64', 'arm64'),
    [string]$CertThumbprint = '',
    [string]$PfxPath = '',
    [SecureString]$PfxPassword = $null,
    [string]$TimestampUrl = 'http://timestamp.digicert.com',
    [string]$SignToolPath = '',
    [switch]$SkipDefenderScan
)

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

function Resolve-SignTool {
    param([string]$ExplicitPath)

    if (-not [string]::IsNullOrWhiteSpace($ExplicitPath)) {
        if (-not (Test-Path -LiteralPath $ExplicitPath)) {
            throw "Specified SignToolPath not found: $ExplicitPath"
        }
        return (Resolve-Path -LiteralPath $ExplicitPath).Path
    }

    $cmd = Get-Command -Name 'signtool.exe' -ErrorAction SilentlyContinue
    if ($null -ne $cmd) {
        return $cmd.Source
    }

    $kitsRoot = Join-Path ${env:ProgramFiles(x86)} 'Windows Kits\10\bin'
    if (Test-Path -LiteralPath $kitsRoot) {
        $candidates = Get-ChildItem -Path $kitsRoot -Directory |
            Where-Object { $_.Name -match '^\d+\.\d+\.\d+\.\d+$' } |
            Sort-Object { [version]$_.Name } -Descending

        foreach ($verDir in $candidates) {
            foreach ($archFolder in @('x64', 'arm64', 'x86')) {
                $candidate = Join-Path $verDir.FullName "$archFolder\signtool.exe"
                if (Test-Path -LiteralPath $candidate) {
                    return $candidate
                }
            }
        }
    }

    throw "signtool.exe was not found in PATH or Windows Kits 10. Install the Windows SDK Signing Tools or pass -SignToolPath."
}

$useThumbprint = -not [string]::IsNullOrWhiteSpace($CertThumbprint)
$usePfx = -not [string]::IsNullOrWhiteSpace($PfxPath)
if ($useThumbprint -and $usePfx) {
    throw "Specify either -CertThumbprint or -PfxPath, not both."
}
$signingEnabled = $useThumbprint -or $usePfx

$resolvedSignTool = ''
$normalizedThumbprint = ''
$useMachineStore = $false
$resolvedPfxPath = ''
$plainPfxPassword = ''

if ($signingEnabled) {
    $resolvedSignTool = Resolve-SignTool -ExplicitPath $SignToolPath

    if ($useThumbprint) {
        $normalizedThumbprint = ($CertThumbprint -replace '[^0-9A-Fa-f]', '').ToUpperInvariant()
        if ($normalizedThumbprint.Length -ne 40) {
            throw "Invalid certificate SHA-1 thumbprint '$CertThumbprint'. Expected 40 hex characters."
        }
        if (Test-Path -LiteralPath "Cert:\CurrentUser\My\$normalizedThumbprint") {
            $useMachineStore = $false
        } elseif (Test-Path -LiteralPath "Cert:\LocalMachine\My\$normalizedThumbprint") {
            $useMachineStore = $true
        } else {
            throw "Code-signing certificate '$normalizedThumbprint' was not found in Cert:\CurrentUser\My or Cert:\LocalMachine\My."
        }
    } else {
        if (-not (Test-Path -LiteralPath $PfxPath)) {
            throw "PFX certificate file not found: $PfxPath"
        }
        $resolvedPfxPath = (Resolve-Path -LiteralPath $PfxPath).Path
        if ($null -ne $PfxPassword) {
            $plainPfxPassword = [System.Net.NetworkCredential]::new('', $PfxPassword).Password
        } elseif (-not [string]::IsNullOrEmpty($env:SIGNING_PFX_PASSWORD)) {
            $plainPfxPassword = $env:SIGNING_PFX_PASSWORD
        }
    }

    if ([string]::IsNullOrWhiteSpace($TimestampUrl)) {
        Write-Warning "Authenticode signing enabled without a timestamp URL; signatures will expire when the signing certificate expires."
    }
}

function Invoke-AuthenticodeSign {
    param(
        [Parameter(Mandatory)][string]$FilePath,
        [Parameter(Mandatory)][string]$Description
    )

    if (-not $signingEnabled) {
        return
    }

    $signArgs = @('sign', '/fd', 'SHA256', '/d', $Description)
    if ($useThumbprint) {
        $signArgs += @('/sha1', $normalizedThumbprint)
        if ($useMachineStore) {
            $signArgs += '/sm'
        }
    } else {
        $signArgs += @('/f', $resolvedPfxPath)
        if (-not [string]::IsNullOrEmpty($plainPfxPassword)) {
            $signArgs += @('/p', $plainPfxPassword)
        }
    }

    if (-not [string]::IsNullOrWhiteSpace($TimestampUrl)) {
        $signArgs += @('/tr', $TimestampUrl, '/td', 'SHA256')
    }

    $signArgs += $FilePath

    Write-Host "Signing $(Split-Path -Leaf $FilePath)..."
    & $resolvedSignTool @signArgs
    if ($LASTEXITCODE -ne 0) {
        throw "signtool.exe failed for '$FilePath' with exit code $LASTEXITCODE."
    }

    $sig = Get-AuthenticodeSignature -LiteralPath $FilePath
    if ($null -eq $sig.SignerCertificate) {
        throw "Authenticode signature verification failed: no signer certificate present on '$FilePath'."
    }
}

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

if ($signingEnabled) {
    Write-Host "=== 3b. Signing Helper Binaries Before MSI Packaging ==="
    Invoke-AuthenticodeSign -FilePath (Join-Path $helperBinDir 'NanaZipOffline.Core.dll') -Description 'NanaZip Offline Installer Core'
    Invoke-AuthenticodeSign -FilePath (Join-Path $helperBinDir 'NanaZipOffline.Helper.exe') -Description 'NanaZip Offline Installer Helper'
}

if (Test-Path $ArtifactsDir) {
    Remove-Item -Recurse -Force $ArtifactsDir
}
New-Item -ItemType Directory -Path $ArtifactsDir -Force | Out-Null

$builtMsis = @()

Write-Host "=== 4. Building WiX v5 MSI Packages ==="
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
        if ($signingEnabled) {
            $msiDesc = "NanaZip Offline Installer ($channel $arch) $($manifest.upstreamTag.TrimStart('v', 'V'))"
            Invoke-AuthenticodeSign -FilePath $destMsi -Description $msiDesc
        }
        $builtMsis += Get-Item $destMsi
    }
}

$checksumTargets = @($builtMsis)

if ($manifest.PSObject.Properties['policyDefinitions'] -and $null -ne $manifest.policyDefinitions -and -not [string]::IsNullOrWhiteSpace([string]$manifest.policyDefinitions.zipFileName)) {
    $policyZipSrc = Join-Path $StagingRoot ([string]$manifest.policyDefinitions.zipFileName)
    if (-not (Test-Path -LiteralPath $policyZipSrc)) {
        throw "Expected GPO PolicyDefinitions zip not found at '$policyZipSrc'."
    }
    $policyZipDest = Join-Path $ArtifactsDir ([string]$manifest.policyDefinitions.zipFileName)
    Copy-Item -LiteralPath $policyZipSrc -Destination $policyZipDest -Force
    $checksumTargets += Get-Item -LiteralPath $policyZipDest
    Write-Host "Copied GPO PolicyDefinitions bundle: $($manifest.policyDefinitions.zipFileName)"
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
foreach ($item in ($checksumTargets | Sort-Object Name)) {
    $hash = (Get-FileHash -Path $item.FullName -Algorithm SHA256).Hash.ToLowerInvariant()
    $checksumLines += "$hash  $($item.Name)"
}
$checksumPath = Join-Path $ArtifactsDir 'SHA256SUMS.txt'
$checksumLines | Set-Content -Path $checksumPath -Encoding ASCII

Write-Host "Build completed successfully. Artifacts in ${ArtifactsDir}:"
Get-ChildItem -Path $ArtifactsDir | ForEach-Object {
    $sizeMb = [Math]::Round($_.Length / 1MB, 2)
    Write-Host "  $($_.Name) ($sizeMb MB)"
}
