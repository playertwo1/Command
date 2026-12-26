using System;
using System.IO;
using System.Linq;
using Command.Services;
using Xunit;

namespace Command.Tests
{
    public class UsbBridgeCollaboratorsTests
    {
        [Fact]
        public void AdbOutputParser_RedactSerial_HandlesBlankAndProducesStableOpaqueTag()
        {
            Assert.Equal("[REDACTED]", AdbOutputParser.RedactSerial(null));
            Assert.Equal("[REDACTED]", AdbOutputParser.RedactSerial("   "));

            var tag1 = AdbOutputParser.RedactSerial("R5CX123456A");
            var tag2 = AdbOutputParser.RedactSerial("  R5CX123456A  ");
            Assert.Equal(tag1, tag2);
            Assert.StartsWith("usb-", tag1, StringComparison.Ordinal);
            Assert.DoesNotContain("R5CX123456A", tag1, StringComparison.OrdinalIgnoreCase);
        }

        [Fact]
        public void AdbOutputParser_SanitizeAdbOutput_RedactsKnownSerials()
        {
            var raw = "error: device 'R5CX123456A' not found";
            var sanitized = AdbOutputParser.SanitizeAdbOutput(raw, new[] { "R5CX123456A" });

            Assert.DoesNotContain("R5CX123456A", sanitized, StringComparison.OrdinalIgnoreCase);
            Assert.Contains(AdbOutputParser.RedactSerial("R5CX123456A"), sanitized, StringComparison.Ordinal);
        }

        [Fact]
        public void AdbOutputParser_ParseDevicesOutput_IgnoresHeadersAndDaemonLines()
        {
            const string output = """
                * daemon not running; starting now at tcp:5037
                * daemon started successfully
                List of devices attached
                R5CX123456A	device
                emulator-5554   unauthorized
                malformed_line_without_state
                """;

            var parsed = AdbOutputParser.ParseDevicesOutput(output);

            Assert.Equal(2, parsed.Count);
            Assert.Equal(new AdbDeviceEntry("R5CX123456A", "device"), parsed[0]);
            Assert.Equal(new AdbDeviceEntry("emulator-5554", "unauthorized"), parsed[1]);
        }

        [Fact]
        public void AdbOutputParser_IndicatesDaemonRestart_DetectsStdoutOrStderrMarkers()
        {
            Assert.True(AdbOutputParser.IndicatesDaemonRestart("* daemon started successfully", null));
            Assert.True(AdbOutputParser.IndicatesDaemonRestart(null, "* daemon not running; starting now"));
            Assert.False(AdbOutputParser.IndicatesDaemonRestart("List of devices attached\n", string.Empty));
        }

        [Fact]
        public void AdbOutputParser_HasReverseRule_MatchesExactPortPair()
        {
            const string reverseList = """
                UsbFfs tcp:4789 tcp:4789
                UsbFfs tcp:8080 tcp:8081
                """;

            Assert.True(AdbOutputParser.HasReverseRule(reverseList, 4789));
            Assert.False(AdbOutputParser.HasReverseRule(reverseList, 8080));
            Assert.False(AdbOutputParser.HasReverseRule(string.Empty, 4789));
        }

        [Fact]
        public void AdbExecutableLocator_DefaultFindAdbPath_AcceptsMatchingCustomFileAndRejectsWrongName()
        {
            var tempDir = Path.Combine(Path.GetTempPath(), "cmd_adb_locator_" + Guid.NewGuid().ToString("N"));
            Directory.CreateDirectory(tempDir);
            try
            {
                var exeName = OperatingSystem.IsWindows() ? "adb.exe" : "adb";
                var validAdb = Path.Combine(tempDir, exeName);
                var wrongName = Path.Combine(tempDir, "not-adb.exe");
                File.WriteAllText(validAdb, "stub");
                File.WriteAllText(wrongName, "stub");

                Assert.Equal(validAdb, AdbExecutableLocator.DefaultFindAdbPath($"  {validAdb}  "));
                Assert.NotEqual(wrongName, AdbExecutableLocator.DefaultFindAdbPath(wrongName));
                Assert.Null(AdbExecutableLocator.NormalizeOptionalPath("   "));
                Assert.Equal("/tmp/adb", AdbExecutableLocator.NormalizeOptionalPath(" /tmp/adb "));
            }
            finally
            {
                Directory.Delete(tempDir, recursive: true);
            }
        }

        [Fact]
        public void AdbExecutableLocator_GetStandardSdkAdbCandidates_ReturnsExpectedSuffixes()
        {
            var candidates = AdbExecutableLocator.GetStandardSdkAdbCandidates("adb.exe").ToList();
            Assert.All(candidates, path => Assert.EndsWith(Path.Combine("platform-tools", "adb.exe"), path, StringComparison.OrdinalIgnoreCase));
        }

        [Fact]
        public void UsbBridgeConfigStore_PersistsRoundTripAndFallsBackOnCorruptJson()
        {
            var tempDir = Path.Combine(Path.GetTempPath(), "cmd_usb_cfg_" + Guid.NewGuid().ToString("N"));
            var configPath = Path.Combine(tempDir, "usb-bridge.json");
            try
            {
                var store = new UsbBridgeConfigStore(configPath);

                // Missing file falls back to disabled default
                var missing = store.Load();
                Assert.False(missing.Enabled);
                Assert.Null(missing.CustomAdbPath);

                // Round-trip save & load
                store.Save(enabled: true, customAdbPath: "/custom/adb");
                var loaded = store.Load();
                Assert.True(loaded.Enabled);
                Assert.Equal("/custom/adb", loaded.CustomAdbPath);

                // Corrupt JSON falls back safely to disabled default
                File.WriteAllText(configPath, "{ not valid json");
                var corrupt = store.Load();
                Assert.False(corrupt.Enabled);
                Assert.Null(corrupt.CustomAdbPath);
            }
            finally
            {
                if (Directory.Exists(tempDir))
                {
                    Directory.Delete(tempDir, recursive: true);
                }
            }
        }
    }
}
