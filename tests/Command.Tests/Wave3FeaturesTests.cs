using System;
using System.IO;
using System.IO.Compression;
using System.Net;
using System.Text.Json;
using Command.Lib;
using Command.Models;
using Command.Services;
using Microsoft.AspNetCore.Http;
using Microsoft.Extensions.Logging.Abstractions;
using Xunit;

namespace Command.Tests
{
    public class Wave3FeaturesTests
    {
        [Fact]
        public void VariableService_SetIncrementToggle_AndConditionEvaluation()
        {
            var tempPath = Path.Combine(Path.GetTempPath(), $"cmd_vars_{Guid.NewGuid():N}.json");
            try
            {
                var vars = new VariableService(storagePath: tempPath);

                vars.Set("mode", VariableService.TypeString, "live");
                vars.Set("counter", VariableService.TypeNumber, "10");
                vars.Increment("counter", 5);
                vars.Set("muted", VariableService.TypeBool, "false");
                vars.Toggle("muted");

                Assert.True(vars.TryGet("mode", out var modeVar));
                Assert.Equal("live", modeVar.Value);
                Assert.True(vars.TryGet("counter", out var counterVar));
                Assert.Equal("15", counterVar.Value);
                Assert.True(vars.TryGet("muted", out var mutedVar));
                Assert.Equal("true", mutedVar.Value);

                Assert.Throws<ArgumentException>(() => vars.Set("invalid name!", VariableService.TypeString, "x"));

                var evaluator = new StepConditionEvaluator(variables: vars);
                Assert.True(evaluator.Evaluate(new StepCondition { Type = "var_equals", Value = "mode=live" }));
                Assert.True(evaluator.Evaluate(new StepCondition { Type = "var_not_equals", Value = "mode=idle" }));
                Assert.True(evaluator.Evaluate(new StepCondition { Type = "var_gt", Value = "counter=10" }));
                Assert.True(evaluator.Evaluate(new StepCondition { Type = "var_lt", Value = "counter=20" }));
                Assert.True(evaluator.Evaluate(new StepCondition { Type = "var_truthy", Value = "muted" }));
                Assert.False(evaluator.Evaluate(new StepCondition { Type = "var_equals", Value = "mode=live", Negate = true }));
            }
            finally
            {
                if (File.Exists(tempPath)) File.Delete(tempPath);
            }
        }

        [Fact]
        public void ClipboardHistoryService_RingBuffer20Items_AndPngValidation()
        {
            var svc = new ClipboardHistoryService();

            for (var i = 1; i <= 25; i++)
            {
                svc.RecordText($"item-{i}");
            }

            var items = svc.GetEntries();
            Assert.Equal(ClipboardHistoryService.MaxEntries, items.Count);
            Assert.Equal("item-25", items[0].PreviewText);
            Assert.Equal("item-6", items[^1].PreviewText);

            var validPng = new byte[] { 0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A, 0x00, 0x00 };
            var invalidBytes = new byte[] { 0xFF, 0xD8, 0xFF, 0xE0, 0x00, 0x10 };
            Assert.True(ClipboardHistoryService.IsValidPng(validPng));
            Assert.False(ClipboardHistoryService.IsValidPng(invalidBytes));

            var imgEntry = svc.RecordImage(validPng, 1920, 1080);
            var notification = ClipboardHistoryService.BuildSignalRNotification(imgEntry);
            var serialized = JsonSerializer.Serialize(notification);
            Assert.True(serialized.Length < 2048, "Clipboard metadata notification must remain < 2 KiB.");
        }

        [Fact]
        public void ActionPolicy_IsLocal_RejectsUsbBridgePort4789()
        {
            var localNormal = new DefaultHttpContext();
            localNormal.Connection.RemoteIpAddress = IPAddress.Loopback;
            localNormal.Connection.LocalPort = 5000;
            Assert.True(ActionPolicy.IsLocal(localNormal));
            Assert.False(ActionPolicy.IsUsbBridgeRequest(localNormal));

            var usbBridge = new DefaultHttpContext();
            usbBridge.Connection.RemoteIpAddress = IPAddress.Loopback;
            usbBridge.Connection.LocalPort = PairingInfo.UsbControlPort;
            Assert.True(ActionPolicy.IsUsbBridgeRequest(usbBridge));
            Assert.False(ActionPolicy.IsLocal(usbBridge));
        }

        [Fact]
        public void IconPackService_RejectsZipSlipTraversal()
        {
            var tempDir = Path.Combine(Path.GetTempPath(), $"cmd_packs_{Guid.NewGuid():N}");
            Directory.CreateDirectory(tempDir);
            try
            {
                var svc = new IconPackService(NullLogger<IconPackService>.Instance, tempDir);
                using var ms = new MemoryStream();
                using (var archive = new ZipArchive(ms, ZipArchiveMode.Create, leaveOpen: true))
                {
                    var entry = archive.CreateEntry("../evil.png");
                    using var s = entry.Open();
                    s.Write(new byte[] { 0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A });
                }
                ms.Position = 0;

                Assert.ThrowsAny<Exception>(() => svc.ImportPack(ms, "evil.zip"));
            }
            finally
            {
                if (Directory.Exists(tempDir)) Directory.Delete(tempDir, true);
            }
        }

        [Fact]
        public void H264StreamService_ReturnsCapabilities()
        {
            var svc = new H264StreamService(NullLogger<H264StreamService>.Instance);
            var caps = svc.GetCapabilities();
            Assert.NotNull(caps);
        }
    }
}
