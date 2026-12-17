namespace NanaZipOffline.Core;

public enum NanaZipChannel
{
    Stable = 0,
    Preview = 1,
}

public sealed class ChannelMetadata
{
    public static ChannelMetadata Stable { get; } = new(
        NanaZipChannel.Stable,
        channelName: "Stable",
        displayName: "NanaZip",
        packageIdentityName: "40174MouriNaruto.NanaZip",
        assetPrefix: "NanaZip",
        upgradeCode: "8C9F2A14-6E3B-4B71-9D4A-2F81E5C03A11");

    public static ChannelMetadata Preview { get; } = new(
        NanaZipChannel.Preview,
        channelName: "Preview",
        displayName: "NanaZip Preview",
        packageIdentityName: "40174MouriNaruto.NanaZipPreview",
        assetPrefix: "NanaZipPreview",
        upgradeCode: "3E7B4D92-1A6C-4F08-B5E2-9C40D7A61F22");

    private ChannelMetadata(
        NanaZipChannel channel,
        string channelName,
        string displayName,
        string packageIdentityName,
        string assetPrefix,
        string upgradeCode)
    {
        Channel = channel;
        ChannelName = channelName;
        DisplayName = displayName;
        PackageIdentityName = packageIdentityName;
        PackageNamePrefix = packageIdentityName + "_";
        AssetPrefix = assetPrefix;
        UpgradeCode = upgradeCode;
    }

    public NanaZipChannel Channel { get; }

    public string ChannelName { get; }

    public string DisplayName { get; }

    public string PackageIdentityName { get; }

    public string PackageNamePrefix { get; }

    public string AssetPrefix { get; }

    public string UpgradeCode { get; }

    public static ChannelMetadata FromChannel(NanaZipChannel channel) =>
        channel switch
        {
            NanaZipChannel.Stable => Stable,
            NanaZipChannel.Preview => Preview,
            _ => throw new ArgumentOutOfRangeException(nameof(channel), channel, "Unsupported NanaZip channel."),
        };

    public static bool TryParse(string? value, out ChannelMetadata? metadata)
    {
        if (string.Equals(value, "Stable", StringComparison.OrdinalIgnoreCase) ||
            string.Equals(value, "Release", StringComparison.OrdinalIgnoreCase))
        {
            metadata = Stable;
            return true;
        }

        if (string.Equals(value, "Preview", StringComparison.OrdinalIgnoreCase))
        {
            metadata = Preview;
            return true;
        }

        metadata = null;
        return false;
    }
}
