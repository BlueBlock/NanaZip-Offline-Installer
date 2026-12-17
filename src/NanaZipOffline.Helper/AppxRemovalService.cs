using NanaZipOffline.Core;
using Windows.ApplicationModel;
using Windows.Foundation;
using Windows.Management.Deployment;

namespace NanaZipOffline.Helper;

internal static class AppxRemovalService
{
    public static void RemoveInstalledPackagesForAllUsers(ChannelMetadata channel)
    {
        var packageManager = new PackageManager();
        IEnumerable<Package> packages;

        try
        {
            packages = packageManager.FindPackages();
        }
        catch (Exception ex)
        {
            Console.Error.WriteLine($"Warning: Unable to enumerate installed Appx packages via PackageManager: {ex.Message}");
            return;
        }

        var matchingFullNames = new List<string>();
        foreach (Package package in packages)
        {
            if (string.Equals(package.Id.Name, channel.PackageIdentityName, StringComparison.OrdinalIgnoreCase))
            {
                matchingFullNames.Add(package.Id.FullName);
            }
        }

        if (matchingFullNames.Count == 0)
        {
            Console.WriteLine($"No per-user installed Appx packages found for {channel.PackageIdentityName}.");
            return;
        }

        foreach (string fullName in matchingFullNames)
        {
            Console.WriteLine($"Removing installed Appx package for all users: {fullName}");
            try
            {
                IAsyncOperationWithProgress<DeploymentResult, DeploymentProgress> operation =
                    packageManager.RemovePackageAsync(fullName, RemovalOptions.RemoveForAllUsers);

                DeploymentResult result = WaitForOperation(operation);
                if (result.ExtendedErrorCode is not null)
                {
                    Console.Error.WriteLine(
                        $"Warning: RemovePackageAsync reported error for '{fullName}': " +
                        $"{result.ErrorText} (0x{result.ExtendedErrorCode.HResult:X8}).");
                }
                else
                {
                    Console.WriteLine($"Successfully removed installed package: {fullName}");
                }
            }
            catch (Exception ex)
            {
                Console.Error.WriteLine($"Warning: Failed to remove installed package '{fullName}': {ex.Message}");
            }
        }
    }

    private static DeploymentResult WaitForOperation(
        IAsyncOperationWithProgress<DeploymentResult, DeploymentProgress> operation)
    {
        using var completed = new ManualResetEventSlim(false);
        operation.Completed = (_, _) => completed.Set();
        completed.Wait();
        return operation.GetResults();
    }
}
