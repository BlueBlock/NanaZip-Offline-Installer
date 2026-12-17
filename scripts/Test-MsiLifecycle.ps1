<#
.SYNOPSIS
    End-to-end Windows MSI install, repair, optional upgrade, and uninstall verification script.

.DESCRIPTION
    Intended to be run in an elevated PowerShell session inside a test VM or Windows Sandbox.
    Exercises msiexec /i, /fa (repair), optional major upgrade, and /x (uninstall) with verbose
    logging, verifies offline DISM provisioning, CLI execution (NanaZipC / 7z), complete cleanup
    of both provisioned and per-user Appx registrations, and side-by-side channel isolation
    between Stable and Preview.

.EXAMPLE
    ./scripts/Test-MsiLifecycle.ps1 -MsiPath .\artifacts\NanaZip-Offline-7.0.1882-x64.msi

.EXAMPLE
    ./scripts/Test-MsiLifecycle.ps1 -MsiPath .\NanaZip-Offline-7.0.1800-x64.msi -UpgradeMsiPath .\NanaZip-Offline-7.0.1882-x64.msi
#>
[CmdletBinding()]
param(
    [Parameter(Mandatory)]
    [string]$MsiPath,

    [string]$UpgradeMsiPath = '',

    [ValidateSet('', 'Stable', 'Preview')]
    [string]$Channel = '',

    [string]$LogDir = (Join-Path $env:TEMP ('NanaZipOffline-LifecycleTest-' + (Get-Date -Format 'yyyyMMdd-HHmmss'))),

    [int]$AppxRegistrationTimeoutSeconds = 20
)

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

function Assert-Elevated {
    $identity = [Security.Principal.WindowsIdentity]::GetCurrent()
    $principal = [Security.Principal.WindowsPrincipal]::new($identity)
    if (-not $principal.IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)) {
        throw "Test-MsiLifecycle.ps1 must be run from an elevated (Administrator) PowerShell session."
    }
}

function Resolve-ChannelInfo {
    param(
        [string]$ExplicitChannel,
        [string]$PackageFilePath
    )

    $resolvedChannel = $ExplicitChannel
    if ([string]::IsNullOrWhiteSpace($resolvedChannel)) {
        $leaf = Split-Path -Leaf $PackageFilePath
        if ($leaf -match 'Preview') {
            $resolvedChannel = 'Preview'
        } else {
            $resolvedChannel = 'Stable'
        }
    }

    if ($resolvedChannel -eq 'Preview') {
        return [PSCustomObject]@{
            Channel             = 'Preview'
            PackageIdentityName = '40174MouriNaruto.NanaZipPreview'
            OtherChannel        = 'Stable'
            OtherIdentityName   = '40174MouriNaruto.NanaZip'
            InstallDir          = Join-Path $env:ProgramFiles 'NanaZip Preview Offline Installer'
            CliAliases          = @('NanaZipC.Preview.exe', 'NanaZipC.exe')
        }
    }

    return [PSCustomObject]@{
        Channel             = 'Stable'
        PackageIdentityName = '40174MouriNaruto.NanaZip'
        OtherChannel        = 'Preview'
        OtherIdentityName   = '40174MouriNaruto.NanaZipPreview'
        InstallDir          = Join-Path $env:ProgramFiles 'NanaZip Offline Installer'
        CliAliases          = @('NanaZipC.exe', '7z.exe')
    }
}

function Get-ChannelAppxSnapshot {
    param([Parameter(Mandatory)][string]$PackageIdentityName)

    $provisioned = @(Get-AppxProvisionedPackage -Online | Where-Object { $_.DisplayName -eq $PackageIdentityName })
    $installedAllUsers = @(Get-AppxPackage -AllUsers -Name $PackageIdentityName -ErrorAction SilentlyContinue)

    return [PSCustomObject]@{
        IdentityName      = $PackageIdentityName
        Provisioned       = $provisioned
        ProvisionedNames  = @($provisioned | ForEach-Object { $_.PackageName } | Sort-Object)
        InstalledAllUsers = $installedAllUsers
        InstalledNames    = @($installedAllUsers | ForEach-Object { $_.PackageFullName } | Sort-Object)
    }
}

function Assert-MsiLogClean {
    param(
        [Parameter(Mandatory)][string]$LogPath,
        [Parameter(Mandatory)][string]$PhaseName,
        [switch]$ExpectNoUninstallAction
    )

    if (-not (Test-Path -LiteralPath $LogPath)) {
        throw "[$PhaseName] Expected MSI verbose log not found at '$LogPath'."
    }

    $lines = Get-Content -LiteralPath $LogPath
    $returnValue3 = @()
    $quietExecErrors = @()
    $mainEngineLine = $null
    $ranUninstallAction = $false

    for ($i = 0; $i -lt $lines.Count; $i++) {
        $line = $lines[$i]
        if ($line -match 'Return value 3\.') {
            $start = [Math]::Max(0, $i - 2)
            $end = [Math]::Min($lines.Count - 1, $i + 1)
            $snippet = ($lines[$start..$end] -join "`n")
            $returnValue3 += "Line $($i + 1):`n$snippet"
        }
        if ($line -match '(WixQuietExec|CAQuietExec):.*(Command line returned an error|Error 0x)') {
            $quietExecErrors += "Line $($i + 1): $line"
        }
        if ($line -match 'MainEngineThread is returning (\d+)') {
            $mainEngineLine = $line
        }
        if ($line -match 'Action start .* UninstallNanaZip\.') {
            $ranUninstallAction = $true
        }
    }

    if ($returnValue3.Count -gt 0) {
        throw "[$PhaseName] MSI log '$LogPath' reported fatal Return value 3:`n$($returnValue3 -join "`n---`n")"
    }

    if ($quietExecErrors.Count -gt 0) {
        throw "[$PhaseName] MSI log '$LogPath' reported WixQuietExec error(s):`n$($quietExecErrors -join "`n")"
    }

    if ($null -eq $mainEngineLine -or $mainEngineLine -notmatch 'returning (0|3010)\b') {
        throw "[$PhaseName] MSI log '$LogPath' did not report a clean MainEngineThread exit (found: '$mainEngineLine')."
    }

    if ($ExpectNoUninstallAction -and $ranUninstallAction) {
        throw "[$PhaseName] UninstallNanaZip custom action ran unexpectedly during upgrade (UPGRADINGPRODUCTCODE guard failed)."
    }

    Write-Host "  [OK] Verbose MSI log clean ($mainEngineLine)"
}

function Invoke-MsiPhase {
    param(
        [Parameter(Mandatory)][string]$PhaseName,
        [Parameter(Mandatory)][string[]]$MsiExecArgs,
        [Parameter(Mandatory)][string]$LogPath,
        [switch]$ExpectNoUninstallAction
    )

    Write-Host "`n=== $PhaseName ==="
    Write-Host "Command: msiexec.exe $($MsiExecArgs -join ' ')"

    $proc = Start-Process -FilePath 'msiexec.exe' -ArgumentList $MsiExecArgs -Wait -PassThru -NoNewWindow
    $exitCode = $proc.ExitCode
    Write-Host "  Exit code: $exitCode (Log: $LogPath)"

    if ($exitCode -ne 0 -and $exitCode -ne 3010) {
        throw "[$PhaseName] msiexec.exe failed with exit code $exitCode. Inspect log: $LogPath"
    }

    Assert-MsiLogClean -LogPath $LogPath -PhaseName $PhaseName -ExpectNoUninstallAction:$ExpectNoUninstallAction
    return $exitCode
}

function Assert-NanaZipProvisionedAndFunctional {
    param(
        [Parameter(Mandatory)][PSCustomObject]$ChannelInfo,
        [Parameter(Mandatory)][string]$PhaseName,
        [int]$TimeoutSeconds = 20
    )

    $snapshot = Get-ChannelAppxSnapshot -PackageIdentityName $ChannelInfo.PackageIdentityName
    if ($snapshot.Provisioned.Count -eq 0) {
        throw "[$PhaseName] Expected offline provisioned Appx package '$($ChannelInfo.PackageIdentityName)' was NOT found."
    }
    $provPkg = $snapshot.Provisioned | Select-Object -First 1
    Write-Host "  [OK] Provisioned offline: $($provPkg.PackageName) (Version $($provPkg.Version))"

    # Wait briefly for per-user Appx registration to settle in the current interactive session
    $deadline = (Get-Date).AddSeconds($TimeoutSeconds)
    $userPkg = $null
    while ((Get-Date) -lt $deadline) {
        $userPkg = Get-AppxPackage -Name $ChannelInfo.PackageIdentityName -ErrorAction SilentlyContinue | Select-Object -First 1
        if ($null -ne $userPkg) {
            break
        }
        Start-Sleep -Seconds 1
    }

    $allUserPkg = Get-AppxPackage -AllUsers -Name $ChannelInfo.PackageIdentityName -ErrorAction SilentlyContinue | Select-Object -First 1
    $activePkg = if ($null -ne $userPkg) { $userPkg } else { $allUserPkg }
    if ($null -eq $activePkg) {
        throw "[$PhaseName] Provisioned package exists, but no Appx registration was found via Get-AppxPackage."
    }
    Write-Host "  [OK] Registered Appx: $($activePkg.PackageFullName)"

    # Locate executable aliases in WindowsApps (prefer testing both NanaZipC and 7z when available)
    $windowsAppsDir = Join-Path $env:LOCALAPPDATA 'Microsoft\WindowsApps'
    $foundExecutables = @()

    foreach ($alias in $ChannelInfo.CliAliases) {
        $aliasPath = Join-Path $windowsAppsDir $alias
        if (Test-Path -LiteralPath $aliasPath) {
            $foundExecutables += $aliasPath
        } else {
            $cmd = Get-Command -Name $alias -ErrorAction SilentlyContinue
            if ($null -ne $cmd) {
                $foundExecutables += $cmd.Source
            }
        }
    }

    if ($foundExecutables.Count -eq 0 -and -not [string]::IsNullOrWhiteSpace($activePkg.InstallLocation)) {
        $consoleExe = Get-ChildItem -Path $activePkg.InstallLocation -Filter 'NanaZipC.exe' -Recurse -ErrorAction SilentlyContinue | Select-Object -First 1
        if ($null -ne $consoleExe) {
            Write-Warning "  WindowsApps execution alias not yet present for current session; falling back to InstallLocation binary: $($consoleExe.FullName)"
            $foundExecutables += $consoleExe.FullName
        }
    }

    if ($foundExecutables.Count -eq 0) {
        throw "[$PhaseName] Could not locate NanaZip CLI executable ($($ChannelInfo.CliAliases -join ', ')) after installation."
    }

    # Execute a real archive create + integrity verify round-trip for each discovered CLI
    $scratchDir = Join-Path $env:TEMP ('NanaZipCliTest-' + [Guid]::NewGuid().ToString('N'))
    New-Item -ItemType Directory -Path $scratchDir -Force | Out-Null
    try {
        $sampleFile = Join-Path $scratchDir 'hello.txt'
        Set-Content -Path $sampleFile -Value 'NanaZip offline MSI lifecycle verification payload' -Encoding UTF8

        foreach ($exePath in ($foundExecutables | Select-Object -Unique)) {
            $exeLeaf = Split-Path -Leaf $exePath
            $archivePath = Join-Path $scratchDir ("test-$($exeLeaf -replace '[^A-Za-z0-9]', '_').7z")

            & $exePath a -y $archivePath $sampleFile | Out-Null
            if ($LASTEXITCODE -ne 0 -or -not (Test-Path -LiteralPath $archivePath)) {
                throw "[$PhaseName] CLI '$exePath' failed to create test archive (exit code $LASTEXITCODE)."
            }

            & $exePath t -y $archivePath | Out-Null
            if ($LASTEXITCODE -ne 0) {
                throw "[$PhaseName] CLI '$exePath' failed to verify test archive (exit code $LASTEXITCODE)."
            }

            Write-Host "  [OK] CLI verified (pack + test archive): $exePath"
        }
    } finally {
        Remove-Item -LiteralPath $scratchDir -Recurse -Force -ErrorAction SilentlyContinue
    }
}

Assert-Elevated

if (-not (Test-Path -LiteralPath $MsiPath)) {
    throw "MSI file not found: $MsiPath"
}
$resolvedMsi = (Resolve-Path -LiteralPath $MsiPath).Path

$resolvedUpgradeMsi = ''
if (-not [string]::IsNullOrWhiteSpace($UpgradeMsiPath)) {
    if (-not (Test-Path -LiteralPath $UpgradeMsiPath)) {
        throw "Upgrade MSI file not found: $UpgradeMsiPath"
    }
    $resolvedUpgradeMsi = (Resolve-Path -LiteralPath $UpgradeMsiPath).Path
}

$channelInfo = Resolve-ChannelInfo -ExplicitChannel $Channel -PackageFilePath $resolvedMsi
New-Item -ItemType Directory -Path $LogDir -Force | Out-Null

Write-Host "NanaZip Offline Installer Lifecycle Verification"
Write-Host "  Target MSI     : $resolvedMsi"
if (-not [string]::IsNullOrWhiteSpace($resolvedUpgradeMsi)) {
    Write-Host "  Upgrade MSI    : $resolvedUpgradeMsi"
}
Write-Host "  Channel        : $($channelInfo.Channel) ($($channelInfo.PackageIdentityName))"
Write-Host "  Isolated Peer  : $($channelInfo.OtherChannel) ($($channelInfo.OtherIdentityName))"
Write-Host "  Log Directory  : $LogDir"

# Capture baseline of the peer channel so we can prove uninstall never touches it
$peerBaseline = Get-ChannelAppxSnapshot -PackageIdentityName $channelInfo.OtherIdentityName
Write-Host "  Peer Baseline  : Provisioned=$($peerBaseline.ProvisionedNames.Count), InstalledAllUsers=$($peerBaseline.InstalledNames.Count)"

$results = [System.Collections.Generic.List[PSCustomObject]]::new()
$activeMsi = $resolvedMsi

# Phase 1: Install
$installLog = Join-Path $LogDir '01-install.log'
$installExit = Invoke-MsiPhase -PhaseName 'Phase 1: Silent Install' -LogPath $installLog -MsiExecArgs @('/i', "`"$resolvedMsi`"", '/qn', '/norestart', '/l*v', "`"$installLog`"")
Assert-NanaZipProvisionedAndFunctional -ChannelInfo $channelInfo -PhaseName 'Phase 1: Silent Install' -TimeoutSeconds $AppxRegistrationTimeoutSeconds
$results.Add([PSCustomObject]@{ Phase = 'Install'; ExitCode = $installExit; Status = 'PASS'; Log = $installLog })

# Phase 2: Repair (exercises idempotent ProvisionNanaZip when same version is already provisioned)
$repairLog = Join-Path $LogDir '02-repair.log'
$repairExit = Invoke-MsiPhase -PhaseName 'Phase 2: Silent Repair' -LogPath $repairLog -MsiExecArgs @('/fa', "`"$resolvedMsi`"", '/qn', '/norestart', '/l*v', "`"$repairLog`"")
Assert-NanaZipProvisionedAndFunctional -ChannelInfo $channelInfo -PhaseName 'Phase 2: Silent Repair' -TimeoutSeconds $AppxRegistrationTimeoutSeconds
$results.Add([PSCustomObject]@{ Phase = 'Repair'; ExitCode = $repairExit; Status = 'PASS'; Log = $repairLog })

# Phase 3: Optional Major Upgrade
if (-not [string]::IsNullOrWhiteSpace($resolvedUpgradeMsi)) {
    $upgradeLog = Join-Path $LogDir '03-upgrade.log'
    $upgradeExit = Invoke-MsiPhase -PhaseName 'Phase 3: In-Place Major Upgrade' -LogPath $upgradeLog -ExpectNoUninstallAction -MsiExecArgs @('/i', "`"$resolvedUpgradeMsi`"", '/qn', '/norestart', '/l*v', "`"$upgradeLog`"")
    Assert-NanaZipProvisionedAndFunctional -ChannelInfo $channelInfo -PhaseName 'Phase 3: In-Place Major Upgrade' -TimeoutSeconds $AppxRegistrationTimeoutSeconds
    $activeMsi = $resolvedUpgradeMsi
    $results.Add([PSCustomObject]@{ Phase = 'Upgrade'; ExitCode = $upgradeExit; Status = 'PASS'; Log = $upgradeLog })
}

# Phase 4: Clean Silent Uninstall
$uninstallLog = Join-Path $LogDir '04-uninstall.log'
$uninstallExit = Invoke-MsiPhase -PhaseName 'Phase 4: Silent Uninstall' -LogPath $uninstallLog -MsiExecArgs @('/x', "`"$activeMsi`"", '/qn', '/norestart', '/l*v', "`"$uninstallLog`"")

$postUninstallTarget = Get-ChannelAppxSnapshot -PackageIdentityName $channelInfo.PackageIdentityName
if ($postUninstallTarget.Provisioned.Count -gt 0) {
    throw "[Phase 4: Silent Uninstall] Provisioned Appx package still present after uninstall: $($postUninstallTarget.ProvisionedNames -join ', ')"
}
if ($postUninstallTarget.InstalledAllUsers.Count -gt 0) {
    throw "[Phase 4: Silent Uninstall] Per-user Appx registration(s) still present after uninstall: $($postUninstallTarget.InstalledNames -join ', ')"
}
Write-Host "  [OK] Both provisioned and per-user Appx registrations removed for $($channelInfo.PackageIdentityName)."

if (Test-Path -LiteralPath $channelInfo.InstallDir) {
    $remainingFiles = @(Get-ChildItem -LiteralPath $channelInfo.InstallDir -Force -ErrorAction SilentlyContinue)
    if ($remainingFiles.Count -gt 0) {
        throw "[Phase 4: Silent Uninstall] Install directory '$($channelInfo.InstallDir)' still contains files: $(($remainingFiles | ForEach-Object { $_.Name }) -join ', ')"
    }
}
Write-Host "  [OK] Install directory cleaned up ($($channelInfo.InstallDir))."

# Verify peer channel isolation (Stable uninstall must not touch Preview, and vice versa)
$peerAfter = Get-ChannelAppxSnapshot -PackageIdentityName $channelInfo.OtherIdentityName
$provBeforeStr = $peerBaseline.ProvisionedNames -join ';'
$provAfterStr = $peerAfter.ProvisionedNames -join ';'
$instBeforeStr = $peerBaseline.InstalledNames -join ';'
$instAfterStr = $peerAfter.InstalledNames -join ';'

if ($provBeforeStr -ne $provAfterStr -or $instBeforeStr -ne $instAfterStr) {
    throw "[Phase 4: Silent Uninstall] Channel isolation violation! $($channelInfo.OtherChannel) changed during $($channelInfo.Channel) lifecycle test (Provisioned: '$provBeforeStr' -> '$provAfterStr', Installed: '$instBeforeStr' -> '$instAfterStr')."
}
Write-Host "  [OK] Channel isolation verified: $($channelInfo.OtherChannel) channel untouched."
$results.Add([PSCustomObject]@{ Phase = 'Uninstall'; ExitCode = $uninstallExit; Status = 'PASS'; Log = $uninstallLog })

Write-Host "`n=== Lifecycle Verification Summary ==="
$results | Format-Table -AutoSize
Write-Host "ALL PHASES PASSED. Verbose MSI logs saved in: $LogDir"
