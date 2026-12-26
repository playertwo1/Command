using System;
using System.Collections.Generic;
using System.Security.Cryptography;
using System.Text;
using Command.Lib;

namespace Command.Services
{
    internal static class AdbOutputParser
    {
        /// <summary>
        /// Redige o número de série de um dispositivo Android para um identificador opaco e estável
        /// nos logs, sem expor o serial real.
        /// </summary>
        public static string RedactSerial(string? serial)
        {
            if (string.IsNullOrWhiteSpace(serial))
            {
                return "[REDACTED]";
            }

            var hash = SHA256.HashData(Encoding.UTF8.GetBytes(serial.Trim()));
            var shortHex = Convert.ToHexString(hash.AsSpan(0, 4)).ToLowerInvariant();
            return $"usb-{shortHex}";
        }

        public static string SanitizeAdbOutput(string? raw, IEnumerable<string> knownSerials)
        {
            if (string.IsNullOrWhiteSpace(raw))
            {
                return string.Empty;
            }

            var sanitized = raw.Trim();
            foreach (var serial in knownSerials)
            {
                if (!string.IsNullOrWhiteSpace(serial))
                {
                    sanitized = sanitized.Replace(serial, RedactSerial(serial), StringComparison.OrdinalIgnoreCase);
                }
            }

            return SensitiveTextSanitizer.SanitizeText(sanitized);
        }

        public static IReadOnlyList<AdbDeviceEntry> ParseDevicesOutput(string? output)
        {
            var result = new List<AdbDeviceEntry>();
            if (string.IsNullOrWhiteSpace(output))
            {
                return result;
            }

            var lines = output.Split(new[] { '\r', '\n' }, StringSplitOptions.RemoveEmptyEntries);
            foreach (var rawLine in lines)
            {
                var line = rawLine.Trim();
                if (string.IsNullOrEmpty(line)
                    || line.StartsWith("List of devices", StringComparison.OrdinalIgnoreCase)
                    || line.StartsWith('*'))
                {
                    continue;
                }

                var parts = line.Split(new[] { '\t', ' ' }, StringSplitOptions.RemoveEmptyEntries);
                if (parts.Length < 2)
                {
                    continue;
                }

                result.Add(new AdbDeviceEntry(parts[0].Trim(), parts[1].Trim()));
            }

            return result;
        }

        public static bool IndicatesDaemonRestart(string? standardOutput, string? standardError)
        {
            static bool ContainsDaemonMarker(string? text) =>
                !string.IsNullOrWhiteSpace(text)
                && (text.Contains("daemon not running", StringComparison.OrdinalIgnoreCase)
                    || text.Contains("daemon started successfully", StringComparison.OrdinalIgnoreCase));

            return ContainsDaemonMarker(standardOutput) || ContainsDaemonMarker(standardError);
        }

        public static bool HasReverseRule(string? reverseListOutput, int port)
        {
            if (string.IsNullOrWhiteSpace(reverseListOutput))
            {
                return false;
            }

            var expectedEndpoint = $"tcp:{port}";
            var lines = reverseListOutput.Split(new[] { '\r', '\n' }, StringSplitOptions.RemoveEmptyEntries);
            foreach (var rawLine in lines)
            {
                var parts = rawLine.Split(new[] { '\t', ' ' }, StringSplitOptions.RemoveEmptyEntries);
                for (var i = 0; i + 1 < parts.Length; i++)
                {
                    if (string.Equals(parts[i], expectedEndpoint, StringComparison.OrdinalIgnoreCase)
                        && string.Equals(parts[i + 1], expectedEndpoint, StringComparison.OrdinalIgnoreCase))
                    {
                        return true;
                    }
                }
            }

            return false;
        }
    }
}
