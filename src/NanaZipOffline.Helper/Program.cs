using Microsoft.Win32;
using NanaZipOffline.Core;

namespace NanaZipOffline.Helper;

internal static class Program
{
    private const int MinimumSupportedWindowsBuild = 19041;

    public static int Main(string[] args)
    {
        if (!HelperOptions.TryParse(args, out HelperOptions? options, out string? parseError) || options is null)
        {
            Console.Error.WriteLine(parseError ?? "Invalid arguments.");
            Console.Error.WriteLine(
                "Usage: NanaZipOffline.Helper.exe <install|uninstall> --channel <Stable|Preview> " +
                "[--package <msixbundle>] [--license <xml>] [--version <ver>]");
            return 2;
        }

        try
        {
            return options.Command switch
            {
                HelperCommand.Install => ExecuteInstall(options),
                HelperCommand.Uninstall => ExecuteUninstall(options),
                _ => 2,
            };
        }
        catch (Exception ex)
        {
            Console.Error.WriteLine($"Unhandled error: {ex}");
            return ex.HResult != 0 ? ex.HResult : 1;
        }
    }

    private static int ExecuteInstall(HelperOptions options)
    {
        if (!CheckMinimumWindowsBuild(out int currentBuild))
        {
            Console.Error.WriteLine(
                $"{options.Channel.DisplayName} requires Windows 10 version 2004 (Build {MinimumSupportedWindowsBuild}) " +
                $"or Windows Server 2022 or later. Detected build: {currentBuild}.");
            return 1;
        }

        string packagePath = Path.GetFullPath(options.PackagePath!);
        string licensePath = Path.GetFullPath(options.LicensePath!);

        if (!File.Exists(packagePath))
        {
            Console.Error.WriteLine($"Package file not found: {packagePath}");
            return 2;
        }

        if (!File.Exists(licensePath))
        {
            Console.Error.WriteLine($"License XML file not found: {licensePath}");
            return 2;
        }

        Console.WriteLine($"Provisioning {options.Channel.DisplayName} offline for all users...");
        string addArgs = DismCommandBuilder.BuildAddProvisionedPackageArguments(packagePath, licensePath);
        ProcessResult result = DismRunner.Run(addArgs);

        DismInstallOutcome outcome = DismCommandBuilder.ClassifyInstallResult(result.ExitCode, result.CombinedOutput);
        switch (outcome)
        {
            case DismInstallOutcome.Succeeded:
                Console.WriteLine($"{options.Channel.DisplayName} provisioned successfully.");
                return 0;

            case DismInstallOutcome.SucceededRebootRequired:
                Console.WriteLine($"{options.Channel.DisplayName} provisioned successfully (reboot recommended).");
                return 0;

            case DismInstallOutcome.HigherVersionAlreadyInstalled:
                Console.WriteLine(
                    $"A same or newer version of {options.Channel.DisplayName} is already installed/provisioned. " +
                    "Treating as success.");
                return 0;

            default:
                if (IsSameOrNewerAlreadyProvisioned(options.Channel, options.ExpectedVersion))
                {
                    Console.WriteLine(
                        $"Verified a same or newer version of {options.Channel.DisplayName} is already provisioned. " +
                        "Treating as success.");
                    return 0;
                }

                Console.Error.WriteLine($"Failed to provision {options.Channel.DisplayName}.");
                return result.ExitCode != 0 ? result.ExitCode : 1;
        }
    }

    private static int ExecuteUninstall(HelperOptions options)
    {
        Console.WriteLine($"Uninstalling {options.Channel.DisplayName} for all users...");

        ProcessResult listResult = DismRunner.Run(DismCommandBuilder.BuildGetProvisionedPackagesArguments());
        if (listResult.ExitCode == 0)
        {
            IReadOnlyList<ProvisionedPackageInfo> provisioned =
                DismOutputParser.FindMatchingProvisionedPackages(listResult.StandardOutput, options.Channel);

            if (provisioned.Count == 0)
            {
                Console.WriteLine($"No provisioned package found matching {options.Channel.PackageIdentityName}.");
            }
            else
            {
                foreach (ProvisionedPackageInfo pkg in provisioned)
                {
                    Console.WriteLine($"Removing provisioned package: {pkg.PackageFullName}");
                    ProcessResult removeResult = DismRunner.Run(
                        DismCommandBuilder.BuildRemoveProvisionedPackageArguments(pkg.PackageFullName));

                    if (removeResult.ExitCode != DismCommandBuilder.ExitCodeSuccess &&
                        removeResult.ExitCode != DismCommandBuilder.ExitCodeRebootRequired)
                    {
                        Console.Error.WriteLine(
                            $"Warning: DISM Remove-ProvisionedAppxPackage returned {removeResult.ExitCode} " +
                            $"for '{pkg.PackageFullName}'.");
                    }
                }
            }
        }
        else
        {
            Console.Error.WriteLine($"Warning: Unable to list provisioned packages (DISM exit {listResult.ExitCode}).");
        }

        AppxRemovalService.RemoveInstalledPackagesForAllUsers(options.Channel);
        Console.WriteLine($"{options.Channel.DisplayName} uninstall completed.");
        return 0;
    }

    private static bool IsSameOrNewerAlreadyProvisioned(ChannelMetadata channel, Version? expectedVersion)
    {
        if (expectedVersion is null)
        {
            return false;
        }

        ProcessResult listResult = DismRunner.Run(DismCommandBuilder.BuildGetProvisionedPackagesArguments());
        if (listResult.ExitCode != 0)
        {
            return false;
        }

        IReadOnlyList<ProvisionedPackageInfo> provisioned =
            DismOutputParser.FindMatchingProvisionedPackages(listResult.StandardOutput, channel);

        foreach (ProvisionedPackageInfo pkg in provisioned)
        {
            if (pkg.Version is not null && pkg.Version >= expectedVersion)
            {
                return true;
            }
        }

        return false;
    }

    private static bool CheckMinimumWindowsBuild(out int currentBuild)
    {
        currentBuild = 0;
        try
        {
            using RegistryKey? key = Registry.LocalMachine.OpenSubKey(
                @"SOFTWARE\Microsoft\Windows NT\CurrentVersion");
            string? buildString = key?.GetValue("CurrentBuildNumber")?.ToString();
            if (int.TryParse(buildString, out currentBuild))
            {
                return currentBuild >= MinimumSupportedWindowsBuild;
            }
        }
        catch (Exception ex)
        {
            Console.Error.WriteLine($"Warning: Could not read OS build number: {ex.Message}");
        }

        return true;
    }
}
