namespace NanaZipOffline.Core;

public enum HelperCommand
{
    Install,
    Uninstall,
}

public sealed class HelperOptions
{
    public HelperOptions(
        HelperCommand command,
        ChannelMetadata channel,
        string? packagePath,
        string? licensePath,
        Version? expectedVersion)
    {
        Command = command;
        Channel = channel;
        PackagePath = packagePath;
        LicensePath = licensePath;
        ExpectedVersion = expectedVersion;
    }

    public HelperCommand Command { get; }

    public ChannelMetadata Channel { get; }

    public string? PackagePath { get; }

    public string? LicensePath { get; }

    public Version? ExpectedVersion { get; }

    public static bool TryParse(
        string[] args,
        out HelperOptions? options,
        out string? error)
    {
        options = null;
        error = null;

        if (args is null || args.Length == 0)
        {
            error = "Missing command. Expected 'install' or 'uninstall'.";
            return false;
        }

        HelperCommand command;
        if (string.Equals(args[0], "install", StringComparison.OrdinalIgnoreCase))
        {
            command = HelperCommand.Install;
        }
        else if (string.Equals(args[0], "uninstall", StringComparison.OrdinalIgnoreCase))
        {
            command = HelperCommand.Uninstall;
        }
        else
        {
            error = $"Unknown command '{args[0]}'. Expected 'install' or 'uninstall'.";
            return false;
        }

        ChannelMetadata? channel = null;
        string? packagePath = null;
        string? licensePath = null;
        Version? expectedVersion = null;

        for (int i = 1; i < args.Length; i++)
        {
            string flag = args[i];
            if (i + 1 >= args.Length)
            {
                error = $"Missing value for option '{flag}'.";
                return false;
            }

            string value = args[++i];
            if (string.Equals(flag, "--channel", StringComparison.OrdinalIgnoreCase))
            {
                if (!ChannelMetadata.TryParse(value, out channel))
                {
                    error = $"Invalid channel '{value}'. Expected 'Stable' or 'Preview'.";
                    return false;
                }
            }
            else if (string.Equals(flag, "--package", StringComparison.OrdinalIgnoreCase))
            {
                packagePath = value;
            }
            else if (string.Equals(flag, "--license", StringComparison.OrdinalIgnoreCase))
            {
                licensePath = value;
            }
            else if (string.Equals(flag, "--version", StringComparison.OrdinalIgnoreCase))
            {
                if (!Version.TryParse(value, out expectedVersion))
                {
                    error = $"Invalid version '{value}'.";
                    return false;
                }
            }
            else
            {
                error = $"Unknown option '{flag}'.";
                return false;
            }
        }

        if (channel is null)
        {
            error = "Missing required option '--channel'.";
            return false;
        }

        if (command == HelperCommand.Install)
        {
            if (string.IsNullOrWhiteSpace(packagePath))
            {
                error = "Missing required option '--package' for install.";
                return false;
            }

            if (string.IsNullOrWhiteSpace(licensePath))
            {
                error = "Missing required option '--license' for install.";
                return false;
            }
        }

        options = new HelperOptions(command, channel, packagePath, licensePath, expectedVersion);
        return true;
    }
}
