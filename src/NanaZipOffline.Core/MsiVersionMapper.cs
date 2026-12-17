namespace NanaZipOffline.Core;

public static class MsiVersionMapper
{
    public const int MaxMajorMinor = 255;
    public const int MaxBuild = 65535;

    /// <summary>
    /// Converts a NanaZip release tag/version (e.g. "7.0.1882.0" or "v7.0.1882.0")
    /// to a valid 3-part Windows Installer ProductVersion ("7.0.1882").
    /// </summary>
    public static string ToMsiProductVersion(string upstreamVersion)
    {
        if (string.IsNullOrWhiteSpace(upstreamVersion))
        {
            throw new ArgumentException("Upstream version is required.", nameof(upstreamVersion));
        }

        string trimmed = upstreamVersion.Trim();
        if (trimmed.StartsWith("v", StringComparison.OrdinalIgnoreCase))
        {
            trimmed = trimmed.Substring(1);
        }

        if (!Version.TryParse(trimmed, out Version? parsed))
        {
            throw new FormatException($"Invalid version string '{upstreamVersion}'.");
        }

        int major = parsed.Major;
        int minor = parsed.Minor;
        int build = parsed.Build < 0 ? 0 : parsed.Build;

        if (major < 0 || major > MaxMajorMinor)
        {
            throw new ArgumentOutOfRangeException(
                nameof(upstreamVersion),
                $"Major version {major} exceeds Windows Installer limit ({MaxMajorMinor}).");
        }

        if (minor < 0 || minor > MaxMajorMinor)
        {
            throw new ArgumentOutOfRangeException(
                nameof(upstreamVersion),
                $"Minor version {minor} exceeds Windows Installer limit ({MaxMajorMinor}).");
        }

        if (build < 0 || build > MaxBuild)
        {
            throw new ArgumentOutOfRangeException(
                nameof(upstreamVersion),
                $"Build version {build} exceeds Windows Installer limit ({MaxBuild}).");
        }

        return $"{major}.{minor}.{build}";
    }
}
