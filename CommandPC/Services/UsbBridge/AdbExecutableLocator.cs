using System;
using System.Collections.Generic;
using System.IO;

namespace Command.Services
{
    internal static class AdbExecutableLocator
    {
        public static string? DefaultFindAdbPath(string? customPath)
        {
            var exeName = OperatingSystem.IsWindows() ? "adb.exe" : "adb";

            if (!string.IsNullOrWhiteSpace(customPath))
            {
                var trimmed = customPath.Trim();
                if (File.Exists(trimmed)
                    && string.Equals(Path.GetFileName(trimmed), exeName, StringComparison.OrdinalIgnoreCase))
                {
                    return trimmed;
                }
            }

            // 1. Procura no PATH do sistema.
            var pathEnv = Environment.GetEnvironmentVariable("PATH");
            if (!string.IsNullOrWhiteSpace(pathEnv))
            {
                foreach (var dir in pathEnv.Split(Path.PathSeparator, StringSplitOptions.RemoveEmptyEntries))
                {
                    try
                    {
                        var candidate = Path.Combine(dir.Trim(), exeName);
                        if (File.Exists(candidate))
                        {
                            return candidate;
                        }
                    }
                    catch (ArgumentException)
                    {
                        // Ignora entradas inválidas no PATH.
                    }
                }
            }

            // 2. Pastas padrão do Android SDK.
            foreach (var candidate in GetStandardSdkAdbCandidates(exeName))
            {
                if (File.Exists(candidate))
                {
                    return candidate;
                }
            }

            return null;
        }

        public static IEnumerable<string> GetStandardSdkAdbCandidates(string exeName)
        {
            var envRoots = new[]
            {
                Environment.GetEnvironmentVariable("ANDROID_HOME"),
                Environment.GetEnvironmentVariable("ANDROID_SDK_ROOT"),
            };

            foreach (var root in envRoots)
            {
                if (!string.IsNullOrWhiteSpace(root))
                {
                    yield return Path.Combine(root.Trim(), "platform-tools", exeName);
                }
            }

            var localAppData = Environment.GetFolderPath(Environment.SpecialFolder.LocalApplicationData);
            if (!string.IsNullOrWhiteSpace(localAppData))
            {
                yield return Path.Combine(localAppData, "Android", "Sdk", "platform-tools", exeName);
            }

            if (OperatingSystem.IsWindows())
            {
                var progX86 = Environment.GetFolderPath(Environment.SpecialFolder.ProgramFilesX86);
                if (!string.IsNullOrWhiteSpace(progX86))
                {
                    yield return Path.Combine(progX86, "Android", "android-sdk", "platform-tools", exeName);
                }

                var prog = Environment.GetFolderPath(Environment.SpecialFolder.ProgramFiles);
                if (!string.IsNullOrWhiteSpace(prog))
                {
                    yield return Path.Combine(prog, "Android", "android-sdk", "platform-tools", exeName);
                }
            }
        }

        public static string? NormalizeOptionalPath(string? value) =>
            string.IsNullOrWhiteSpace(value) ? null : value.Trim();
    }
}
