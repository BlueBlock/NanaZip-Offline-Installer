namespace NanaZipOffline.Core;

public sealed class ProvisionedPackageInfo
{
    public ProvisionedPackageInfo(string packageFullName, Version? version)
    {
        PackageFullName = packageFullName;
        Version = version;
    }

    public string PackageFullName { get; }

    public Version? Version { get; }
}

public static class DismOutputParser
{
    /// <summary>
    /// Parses DISM /Online /Get-ProvisionedAppxPackages output in a locale-independent way.
    /// Matches values after ':' that begin with the exact channel package prefix
    /// (e.g. "40174MouriNaruto.NanaZip_"), so localized field labels on non-English Windows still match.
    /// </summary>
    public static IReadOnlyList<ProvisionedPackageInfo> FindMatchingProvisionedPackages(
        string dismOutput,
        ChannelMetadata channel)
    {
        if (channel is null)
        {
            throw new ArgumentNullException(nameof(channel));
        }

        if (string.IsNullOrWhiteSpace(dismOutput))
        {
            return Array.Empty<ProvisionedPackageInfo>();
        }

        var results = new List<ProvisionedPackageInfo>();
        var seen = new HashSet<string>(StringComparer.OrdinalIgnoreCase);

        using var reader = new StringReader(dismOutput);
        string? line;
        while ((line = reader.ReadLine()) is not null)
        {
            int colonIndex = line.IndexOf(':');
            if (colonIndex < 0 || colonIndex >= line.Length - 1)
            {
                continue;
            }

            string candidate = line.Substring(colonIndex + 1).Trim();
            if (candidate.Length == 0 ||
                candidate.IndexOf(' ') >= 0 ||
                !candidate.StartsWith(channel.PackageNamePrefix, StringComparison.OrdinalIgnoreCase))
            {
                continue;
            }

            if (seen.Add(candidate))
            {
                Version? version = TryExtractVersionFromPackageName(candidate, channel);
                results.Add(new ProvisionedPackageInfo(candidate, version));
            }
        }

        return results;
    }

    public static Version? TryExtractVersionFromPackageName(
        string packageFullName,
        ChannelMetadata channel)
    {
        if (channel is null)
        {
            throw new ArgumentNullException(nameof(channel));
        }

        if (string.IsNullOrWhiteSpace(packageFullName) ||
            !packageFullName.StartsWith(channel.PackageNamePrefix, StringComparison.OrdinalIgnoreCase))
        {
            return null;
        }

        string remainder = packageFullName.Substring(channel.PackageNamePrefix.Length);
        int nextUnderscore = remainder.IndexOf('_');
        string versionSegment = nextUnderscore > 0
            ? remainder.Substring(0, nextUnderscore)
            : remainder;

        return Version.TryParse(versionSegment, out Version? parsed) ? parsed : null;
    }
}
