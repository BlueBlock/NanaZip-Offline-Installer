# AGENTS.md

Architecture map for `NanaZip-Offline-Installer`.

## Purpose
Wraps official, unmodified Microsoft Store-signed `M2Team/NanaZip` `.msixbundle` + `.xml` offline license release assets into per-machine Windows Installer (`.msi`) packages (`x64` and `arm64`, Stable and Preview channels) suitable for interactive offline installs and Active Directory GPO Software Installation.

## Layout
- `Directory.Build.props` / `Directory.Packages.props` / `.editorconfig` / `nuget.config`: Centralized .NET build, analyzer, NuGet audit, and Central Package Management settings.
- `src/NanaZipOffline.Core/` (`netstandard2.0`, zero NuGet dependencies): Pure domain logic — channel metadata (`UpgradeCode`, package identity prefixes), locale-independent `DISM` output parsing, exit code classification, MSI 3-part version mapping, and CLI option parsing.
- `src/NanaZipOffline.Helper/` (`net48`, `AnyCPU`, zero external runtime DLLs): Thin Windows host invoked silently by MSI deferred `WixQuietExec` (`Impersonate="no"` / `SYSTEM`). Calls `%SystemRoot%\System32\dism.exe` for offline provisioning and WinRT `Windows.Management.Deployment.PackageManager` for all-user removal on true uninstall.
- `src/NanaZipOffline.Installer/` (`WixToolset.Sdk/5.0.2`): WiX v5 MSI project emitting per-channel, per-architecture single-file `.msi` packages (`EmbedCab="yes"`). Schedules `ProvisionNanaZip` `After="InstallFiles"` (`NOT REMOVE="ALL"`) and `UninstallNanaZip` `Before="RemoveFiles"` (`REMOVE="ALL" AND NOT UPGRADINGPRODUCTCODE`).
- `tests/NanaZipOffline.Core.Tests/` (`net10.0`, xUnit): Fast deterministic unit tests for `NanaZipOffline.Core`.
- `scripts/Fetch-UpstreamRelease.ps1`: Downloads official `.msixbundle` + `.xml` assets from `M2Team/NanaZip`, verifies digests, and emits `staging/upstream-manifest.json`.
- `scripts/Build-Installers.ps1`: Builds Release binaries, runs unit tests, gates on `dotnet list package --vulnerable --include-transitive`, builds `x64` + `arm64` MSIs for each channel, scans with Windows Defender CLI when available, and generates `artifacts/SHA256SUMS.txt`.
- `.github/workflows/ci.yml`: PR/push build, unit tests, NuGet audit, and WiX smoke build.
- `.github/workflows/release.yml`: Daily cron + manual workflow that detects new `M2Team/NanaZip` releases (Stable & Preview), builds all MSIs, verifies hashes, and publishes matching GitHub Releases.

## Key Invariants
- Never modify upstream `.msixbundle` or `.xml` files (doing so invalidates Microsoft Store signatures).
- Stable (`8C9F2A14-6E3B-4B71-9D4A-2F81E5C03A11`) and Preview (`3E7B4D92-1A6C-4F08-B5E2-9C40D7A61F22`) MUST retain distinct `UpgradeCode`s and exact package name prefixes (`40174MouriNaruto.NanaZip_` vs `40174MouriNaruto.NanaZipPreview_`).
- Never depend on PowerShell at target-machine install/uninstall time.
