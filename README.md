# NanaZip Offline Installer (MSI & Active Directory GPO)

Automated, single-file Windows Installer (`.msi`) packages wrapping the **official, unmodified Microsoft Store-signed** `.msixbundle` and offline `.xml` license files published by [M2Team/NanaZip](https://github.com/M2Team/NanaZip).

## Why This Exists

Installing NanaZip offline from upstream GitHub Releases normally requires downloading two separate files (`.msixbundle` + `.xml` offline license) and running elevated `DISM` or PowerShell provisioning commands manually. Double-clicking the `.msixbundle` offline fails to launch until the machine connects to the Microsoft Store.

This project wraps upstream's official Store-signed assets into standard per-machine `.msi` packages so you get:

- **Single-click offline installation** for Windows 10 (2004+, Build 19041+), Windows 11, and Windows Server 2022/2025.
- **Native Active Directory GPO Software Installation** (Computer Configuration -> Software Settings -> Software installation) running cleanly as `SYSTEM`.
- **Both architectures:** `x64` and `arm64`.
- **Both channels side-by-side:** Stable (`NanaZip`) and Preview (`NanaZip Preview`) use distinct MSI `UpgradeCode`s and package identities so they install, upgrade, and uninstall independently.
- **Zero PowerShell dependency:** Uses native `%SystemRoot%\System32\dism.exe` and Windows Runtime `PackageManager` APIs so it works on locked-down AD machines with AppLocker or Constrained Language Mode.
- **Full NanaZip Modern experience:** Keeps Microsoft's Store signature, Windows 11 File Explorer context menu, file associations, and `7z` / `NanaZipC` execution aliases intact.
- **Transparent supply chain:** Every release publishes SHA-256 checksums for both the `.msi` files and the exact unmodified upstream `.msixbundle` + `.xml` payloads embedded inside them.

## Installation

### 1. Interactive (Double-Click)
Download the `.msi` matching your channel and CPU architecture from [GitHub Releases](https://github.com/BlueBlock/NanaZip-Offline-Installer/releases) and double-click it:

- `NanaZip-Offline-<version>-x64.msi` / `NanaZip-Offline-<version>-arm64.msi`
- `NanaZipPreview-Offline-<version>-x64.msi` / `NanaZipPreview-Offline-<version>-arm64.msi`

### 2. Silent / Scripted (`msiexec`)
```cmd
msiexec /i NanaZip-Offline-7.0.1882-x64.msi /qn /l*v %TEMP%\NanaZip-Offline-Install.log
```

Uninstall cleanly (removes both the provisioned package and all per-user registrations for that channel):
```cmd
msiexec /x NanaZip-Offline-7.0.1882-x64.msi /qn
```

### 3. Active Directory Group Policy (GPO) Deployment Checklist

Use this production checklist to deploy and govern NanaZip across domain-joined Windows machines with zero Microsoft Store dependency:

- [ ] **1. Stage & verify release assets on a domain share**
  - Download the `.msi` package(s), `NanaZip-GPO-PolicyDefinitions-<version>.zip`, and `SHA256SUMS.txt` from [GitHub Releases](https://github.com/BlueBlock/NanaZip-Offline-Installer/releases).
  - Verify checksums (`Get-FileHash <file> -Algorithm SHA256`) against `SHA256SUMS.txt`.
  - Copy the `.msi` file(s) to a domain-accessible DFS or SMB share (e.g. `\\<domain>\Software\NanaZip\`) with **Domain Computers -> Read** (and NTFS Read & Execute) permissions.
- [ ] **2. Assign via Computer Software Installation**
  - Open **Group Policy Management** (`gpmc.msc`) and create or edit a GPO linked to the target computer OU.
  - Navigate to **Computer Configuration -> Policies -> Software Settings -> Software installation**.
  - Right-click -> **New -> Package...** -> select the UNC path to `NanaZip-Offline-<version>-x64.msi` (and/or `-arm64.msi` with a WMI filter if mixing architectures).
  - Choose **Assigned**.
  - *Upgrades:* When a new upstream NanaZip version is released, add the new `.msi` to the same GPO. Windows Installer automatically detects the matching `UpgradeCode` and upgrades NanaZip in place without removing user settings. Stable and Preview use separate `UpgradeCode`s and coexist independently.
- [ ] **3. Copy official ADMX / ADML templates into SYSVOL Central Store**
  - Extract `NanaZip-GPO-PolicyDefinitions-<version>.zip` directly into `\\<domain>\SYSVOL\<domain>\Policies\PolicyDefinitions\` so that:
    - `NanaZip.admx` lands in `...\PolicyDefinitions\NanaZip.admx`
    - `NanaZip.adml` lands in `...\PolicyDefinitions\en-US\NanaZip.adml`
  - Open your GPO -> **Computer Configuration -> Policies -> Administrative Templates -> NanaZip** to configure allowed/blocked archive codecs and security policies.
- [ ] **4. Disable Microsoft Store auto-updates (keep updates strictly GPO-controlled)**
  - In the GPO, navigate to **Computer Configuration -> Policies -> Administrative Templates -> Windows Components -> Store**.
  - Enable **Turn off Automatic Download and Install of updates** (registry equivalent: `HKLM\SOFTWARE\Policies\Microsoft\WindowsStore\AutoDownload` = `REG_DWORD` `2`).
  - This prevents the Microsoft Store from silently updating NanaZip outside your GPO change-management window.
- [ ] **5. Suppress the first-launch Sponsor Edition Store check via GPO Preferences**
  - Navigate to **User Configuration -> Preferences -> Windows Settings -> Registry**.
  - Right-click -> **New -> Registry Item**:
    - **Action:** `Update`
    - **Hive:** `HKEY_CURRENT_USER`
    - **Key Path:** `Software\NanaZip`
    - **Value Name:** `SponsorEdition`
    - **Value Type:** `REG_DWORD`
    - **Value Data:** `0` (Decimal)
- [ ] **6. Validate on a pilot VM / Windows Sandbox**
  - Run `./scripts/Test-MsiLifecycle.ps1 -MsiPath .\NanaZip-Offline-<version>-x64.msi` in an elevated Windows Sandbox or test VM to verify silent install, CLI execution (`7z` / `NanaZipC`), repair, clean uninstall, and channel isolation before linking the GPO broadly.

## Notes & Caveats

- **SmartScreen on public downloads:** The embedded NanaZip `.msixbundle` is Microsoft Store-signed, while the outer `.msi` wrapper is unsigned unless you sign it with your own certificate (e.g., an internal AD CS code-signing certificate or a public Authenticode certificate). Active Directory GPO Computer deployments run as `SYSTEM` without SmartScreen prompts.
- **System requirements:** Windows 10 version 2004 (Build 19041) or later, Windows 11, or Windows Server 2022/2025.

## Building & Signing Locally

Prerequisites: [.NET 10 SDK](https://dotnet.microsoft.com/) (WiX Toolset v5 SDK restores automatically via NuGet). For optional Authenticode code signing, install the Windows SDK (`signtool.exe`).

```powershell
# 1. Download official M2Team/NanaZip release assets (.msixbundle + .xml + ADMX/ADML)
./scripts/Fetch-UpstreamRelease.ps1

# 2. Build Core/Helper, run unit tests, audit NuGet packages, and build x64 + arm64 MSIs
./scripts/Build-Installers.ps1
```

### Optional Authenticode Code Signing

`scripts/Build-Installers.ps1` signs both the embedded helper binaries (`NanaZipOffline.Helper.exe`, `NanaZipOffline.Core.dll`) before WiX packaging and every output `.msi` before generating `SHA256SUMS.txt`:

```powershell
# Option A: Local / internal AD CS certificate from Windows Certificate Store (CurrentUser\My or LocalMachine\My)
./scripts/Build-Installers.ps1 -CertThumbprint "<SHA1_THUMBPRINT>"

# Option B: Air-gapped AD CS signing without an external timestamp server
./scripts/Build-Installers.ps1 -CertThumbprint "<SHA1_THUMBPRINT>" -TimestampUrl ""

# Option C: PFX certificate file (reads password from -PfxPassword or $env:SIGNING_PFX_PASSWORD)
./scripts/Build-Installers.ps1 -PfxPath ".\codesign.pfx" -TimestampUrl "http://timestamp.digicert.com"
```

In GitHub Actions (`.github/workflows/release.yml`), signing is enabled automatically when the optional repository secret `SIGNING_PFX_BASE64` (plus optional `SIGNING_PFX_PASSWORD` secret and `SIGNING_TIMESTAMP_URL` variable) is configured, and skipped cleanly when unset.

### End-to-End MSI Verification (Elevated VM / Windows Sandbox)

```powershell
# Run in an elevated PowerShell session on a test VM or Windows Sandbox:
./scripts/Test-MsiLifecycle.ps1 -MsiPath .\artifacts\NanaZip-Offline-7.0.1882-x64.msi
```

Outputs from `Build-Installers.ps1` are written to `artifacts\` along with `NanaZip-GPO-PolicyDefinitions-<version>.zip`, `SHA256SUMS.txt`, and `upstream-manifest.json`.

## License

This installer wrapper is licensed under the [MIT License](LICENSE). The packaged NanaZip binaries remain the work of M2-Team and Contributors under [NanaZip's license](https://github.com/M2Team/NanaZip/blob/main/License.md).
