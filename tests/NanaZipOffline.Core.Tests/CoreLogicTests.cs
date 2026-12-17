using NanaZipOffline.Core;
using Xunit;

namespace NanaZipOffline.Core.Tests;

public sealed class CoreLogicTests
{
    [Theory]
    [InlineData("7.0.1882.0", "7.0.1882")]
    [InlineData("v7.0.1882.0", "7.0.1882")]
    [InlineData("6.5.1600.0", "6.5.1600")]
    [InlineData("7.0.1882", "7.0.1882")]
    public void ToMsiProductVersion_ValidVersions_ReturnsThreePartVersion(string input, string expected)
    {
        string result = MsiVersionMapper.ToMsiProductVersion(input);
        Assert.Equal(expected, result);
    }

    [Theory]
    [InlineData("")]
    [InlineData("not-a-version")]
    public void ToMsiProductVersion_InvalidFormat_Throws(string input)
    {
        Assert.ThrowsAny<Exception>(() => MsiVersionMapper.ToMsiProductVersion(input));
    }

    [Fact]
    public void ToMsiProductVersion_MajorOutOfRange_Throws()
    {
        Assert.Throws<ArgumentOutOfRangeException>(() => MsiVersionMapper.ToMsiProductVersion("256.0.1.0"));
    }

    [Fact]
    public void FindMatchingProvisionedPackages_DistinguishesStableFromPreview_AcrossLocales()
    {
        const string sampleDismOutput = """
            Deployment Image Servicing and Management tool
            Version: 10.0.26100.1

            DisplayName : 40174MouriNaruto.NanaZip
            Version : 7.0.1882.0
            Architecture : neutral
            ResourceId : ~
            Paketname : 40174MouriNaruto.NanaZip_7.0.1882.0_neutral_~_gnj4mf6z9tkrc

            DisplayName : 40174MouriNaruto.NanaZipPreview
            Version : 7.0.1882.0
            Architecture : neutral
            ResourceId : ~
            PackageName : 40174MouriNaruto.NanaZipPreview_7.0.1882.0_neutral_~_gnj4mf6z9tkrc
            """;

        IReadOnlyList<ProvisionedPackageInfo> stable =
            DismOutputParser.FindMatchingProvisionedPackages(sampleDismOutput, ChannelMetadata.Stable);
        IReadOnlyList<ProvisionedPackageInfo> preview =
            DismOutputParser.FindMatchingProvisionedPackages(sampleDismOutput, ChannelMetadata.Preview);

        Assert.Single(stable);
        Assert.Equal("40174MouriNaruto.NanaZip_7.0.1882.0_neutral_~_gnj4mf6z9tkrc", stable[0].PackageFullName);
        Assert.Equal(new Version(7, 0, 1882, 0), stable[0].Version);

        Assert.Single(preview);
        Assert.Equal("40174MouriNaruto.NanaZipPreview_7.0.1882.0_neutral_~_gnj4mf6z9tkrc", preview[0].PackageFullName);
        Assert.Equal(new Version(7, 0, 1882, 0), preview[0].Version);
    }

    [Theory]
    [InlineData(0, "", DismInstallOutcome.Succeeded)]
    [InlineData(3010, "", DismInstallOutcome.SucceededRebootRequired)]
    [InlineData(15622, "", DismInstallOutcome.HigherVersionAlreadyInstalled)]
    [InlineData(-2147009274, "", DismInstallOutcome.HigherVersionAlreadyInstalled)]
    [InlineData(1, "Error: 0x80073D06 higher version installed", DismInstallOutcome.HigherVersionAlreadyInstalled)]
    [InlineData(87, "The parameter is incorrect.", DismInstallOutcome.Failed)]
    public void ClassifyInstallResult_MapsExpectedOutcome(int exitCode, string output, DismInstallOutcome expected)
    {
        DismInstallOutcome actual = DismCommandBuilder.ClassifyInstallResult(exitCode, output);
        Assert.Equal(expected, actual);
    }

    [Fact]
    public void ChannelMetadata_HasDistinctUpgradeCodes()
    {
        Assert.NotEqual(ChannelMetadata.Stable.UpgradeCode, ChannelMetadata.Preview.UpgradeCode);
        Assert.NotEqual(ChannelMetadata.Stable.PackageIdentityName, ChannelMetadata.Preview.PackageIdentityName);
    }

    [Fact]
    public void HelperOptions_ParsesInstallAndUninstall()
    {
        bool okInstall = HelperOptions.TryParse(
            ["install", "--channel", "Stable", "--package", "C:\\temp\\NanaZip.msixbundle", "--license", "C:\\temp\\NanaZip.xml", "--version", "7.0.1882.0"],
            out HelperOptions? installOptions,
            out string? installError);

        Assert.True(okInstall, installError);
        Assert.NotNull(installOptions);
        Assert.Equal(HelperCommand.Install, installOptions!.Command);
        Assert.Equal(ChannelMetadata.Stable, installOptions.Channel);
        Assert.Equal(new Version(7, 0, 1882, 0), installOptions.ExpectedVersion);

        bool okUninstall = HelperOptions.TryParse(
            ["uninstall", "--channel", "Preview"],
            out HelperOptions? uninstallOptions,
            out string? uninstallError);

        Assert.True(okUninstall, uninstallError);
        Assert.NotNull(uninstallOptions);
        Assert.Equal(HelperCommand.Uninstall, uninstallOptions!.Command);
        Assert.Equal(ChannelMetadata.Preview, uninstallOptions.Channel);
    }
}
