using System.Diagnostics;
using System.Text;

namespace NanaZipOffline.Helper;

internal sealed class ProcessResult
{
    public ProcessResult(int exitCode, string standardOutput, string standardError)
    {
        ExitCode = exitCode;
        StandardOutput = standardOutput;
        StandardError = standardError;
    }

    public int ExitCode { get; }

    public string StandardOutput { get; }

    public string StandardError { get; }

    public string CombinedOutput =>
        string.IsNullOrEmpty(StandardError)
            ? StandardOutput
            : StandardOutput + Environment.NewLine + StandardError;
}

internal static class DismRunner
{
    public static ProcessResult Run(string arguments)
    {
        string dismPath = Path.Combine(
            Environment.GetFolderPath(Environment.SpecialFolder.System),
            "dism.exe");

        if (!File.Exists(dismPath))
        {
            throw new FileNotFoundException($"Could not locate native DISM executable at '{dismPath}'.", dismPath);
        }

        Console.WriteLine($"Executing: \"{dismPath}\" {arguments}");

        var stdout = new StringBuilder();
        var stderr = new StringBuilder();

        using var process = new Process
        {
            StartInfo = new ProcessStartInfo
            {
                FileName = dismPath,
                Arguments = arguments,
                UseShellExecute = false,
                CreateNoWindow = true,
                RedirectStandardOutput = true,
                RedirectStandardError = true,
            },
        };

        process.OutputDataReceived += (_, e) =>
        {
            if (e.Data is not null)
            {
                stdout.AppendLine(e.Data);
                Console.WriteLine(e.Data);
            }
        };

        process.ErrorDataReceived += (_, e) =>
        {
            if (e.Data is not null)
            {
                stderr.AppendLine(e.Data);
                Console.Error.WriteLine(e.Data);
            }
        };

        if (!process.Start())
        {
            throw new InvalidOperationException("Failed to start dism.exe.");
        }

        process.BeginOutputReadLine();
        process.BeginErrorReadLine();
        process.WaitForExit();

        Console.WriteLine($"DISM exited with code {process.ExitCode} (0x{process.ExitCode:X8}).");
        return new ProcessResult(process.ExitCode, stdout.ToString(), stderr.ToString());
    }
}
