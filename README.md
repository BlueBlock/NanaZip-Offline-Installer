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

### 3. Active Directory Group Policy (GPO)

1. Copy the `.msi` file(s) to a domain-accessible DFS or SMB share (e.g. `\\domain.local\Software\NanaZip\`) with **Domain Computers -> Read** permissions.
2. Open **Group Policy Management** and edit your target GPO:
   - Navigate to **Computer Configuration -> Policies -> Software Settings -> Software installation**.
   - Right-click -> **New -> Package...** -> select the UNC path to `NanaZip-Offline-<version>-x64.msi`.
   - Choose **Assigned**.
3. **Upgrades:** When a new upstream NanaZip version is released, add the new `.msi` to the same GPO; Windows Installer automatically detects the matching `UpgradeCode` and upgrades NanaZip in place without removing user settings.
4. **Optional Enterprise GPO Policies:**
   - **Manage NanaZip security/codec policies:** Copy upstream's official [NanaZip.admx / NanaZip.adml](https://github.com/M2Team/NanaZip/tree/main/Documents/PolicyDefinitions) into your AD Central Store (`\\<domain>\SYSVOL\<domain>\Policies\PolicyDefinitions`).
   - **Keep updates strictly GPO-controlled (prevent Microsoft Store auto-updates):** Enable *Computer Configuration -> Administrative Templates -> Windows Components -> Store -> Turn off Automatic Download and Install of updates*.
   - **Suppress the one-time first-launch Sponsor Edition Store API check:** Deploy a Group Policy Preference Registry item setting `HKCU\Software\NanaZip\SponsorEdition` (`REG_DWORD` = `0`).

## Notes & Caveats

- **SmartScreen on public downloads:** The embedded NanaZip `.msixbundle` is Microsoft Store-signed, while the outer `.msi` wrapper is unsigned unless you sign it with your own certificate (e.g., an internal AD CS code-signing certificate). Active Directory GPO Computer deployments run as `SYSTEM` without SmartScreen prompts.
- **System requirements:** Windows 10 version 2004 (Build 19041) or later, Windows 11, or Windows Server 2022/2025.

## Building Locally

Prerequisites: [.NET 10 SDK](https://dotnet.microsoft.com/) (WiX Toolset v5 SDK restores automatically via NuGet).

```powershell
# 1. Download official M2Team/NanaZip release assets (.msixbundle + .xml)
./scripts/Fetch-UpstreamRelease.ps1

# 2. Build Core/Helper, run unit tests, audit NuGet packages, and build x64 + arm64 MSIs
./scripts/Build-Installers.ps1
```

Outputs are written to `artifacts\` along with `SHA256SUMS.txt` and `upstream-manifest.json`.

## License

This installer wrapper is licensed under the [MIT License](LICENSE). The packaged NanaZip binaries remain the work of M2-Team and Contributors under [NanaZip's license](https://github.com/M2Team/NanaZip/blob/main/License.md).
