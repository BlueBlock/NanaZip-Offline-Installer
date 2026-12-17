namespace NanaZipOffline.Core;

public enum DismInstallOutcome
{
    Succeeded,
    SucceededRebootRequired,
    HigherVersionAlreadyInstalled,
    Failed,
}

public static class DismCommandBuilder
{
    public const int ExitCodeSuccess = 0;
    public const int ExitCodeRebootRequired = 3010;
    public const int ExitCodeHigherVersionSigned = unchecked((int)0x80073D06);
    public const int ExitCodeHigherVersionWin32 = 15622;

    public static string BuildAddProvisionedPackageArguments(string packagePath, string licensePath)
    {
        if (string.IsNullOrWhiteSpace(packagePath))
        {
            throw new ArgumentException("Package path is required.", nameof(packagePath));
        }

        if (string.IsNullOrWhiteSpace(licensePath))
        {
            throw new ArgumentException("License path is required.", nameof(licensePath));
        }

        return $"/Online /Add-ProvisionedAppxPackage /PackagePath:\"{EscapePath(packagePath)}\" /LicensePath:\"{EscapePath(licensePath)}\"";
    }

    public static string BuildGetProvisionedPackagesArguments() =>
        "/Online /Get-ProvisionedAppxPackages";

    public static string BuildRemoveProvisionedPackageArguments(string packageFullName)
    {
        if (string.IsNullOrWhiteSpace(packageFullName))
        {
            throw new ArgumentException("Package full name is required.", nameof(packageFullName));
        }

        return $"/Online /Remove-ProvisionedAppxPackage /PackageName:\"{EscapePath(packageFullName)}\"";
    }

    public static DismInstallOutcome ClassifyInstallResult(int exitCode, string? output)
    {
        if (exitCode == ExitCodeSuccess)
        {
            return DismInstallOutcome.Succeeded;
        }

        if (exitCode == ExitCodeRebootRequired)
        {
            return DismInstallOutcome.SucceededRebootRequired;
        }

        if (exitCode == ExitCodeHigherVersionSigned ||
            exitCode == ExitCodeHigherVersionWin32 ||
            (!string.IsNullOrEmpty(output) &&
             output!.IndexOf("0x80073d06", StringComparison.OrdinalIgnoreCase) >= 0))
        {
            return DismInstallOutcome.HigherVersionAlreadyInstalled;
        }

        return DismInstallOutcome.Failed;
    }

    private static string EscapePath(string path) => path.Trim().Trim('"');
}
