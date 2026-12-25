using System;
using System.Buffers.Binary;
using System.Collections.Generic;
using System.Text;
using System.Threading;
using System.Threading.Tasks;
using Command.Hubs;
using Command.Models;
using Command.Services;
using Microsoft.AspNetCore.SignalR;
using Microsoft.Extensions.Logging.Abstractions;
using Moq;
using Xunit;

namespace Command.Tests
{
    public class ClipboardCollaboratorsTests
    {
        [Fact]
        public void HistoryStore_DeduplicatesTextAndCompactsAndTruncatesPreviews()
        {
            var store = new ClipboardHistoryStore();
            var t1 = new DateTimeOffset(2026, 1, 1, 10, 0, 0, TimeSpan.Zero);
            var t2 = t1.AddSeconds(5);
            var t3 = t2.AddSeconds(5);

            var multiline = "hello\r\n   world\tfrom\nCommand";
            var hash1 = ClipboardImageCodec.ComputeContentHash(multiline);
            store.RecordText(multiline, Encoding.UTF8.GetByteCount(multiline), hash1, t1);

            var longText = new string('a', 200);
            var hash2 = ClipboardImageCodec.ComputeContentHash(longText);
            store.RecordText(longText, Encoding.UTF8.GetByteCount(longText), hash2, t2);

            // Re-recording the first text moves it back to index 0 without duplicating
            var refreshedId = store.RecordText(multiline, Encoding.UTF8.GetByteCount(multiline), hash1, t3);

            var history = store.GetHistory();
            Assert.Equal(2, history.Entries.Count);
            Assert.Equal(refreshedId, history.Entries[0].Id);
            Assert.Equal("hello world from Command", history.Entries[0].TextPreview);
            Assert.Equal(new string('a', 160) + "…", history.Entries[1].TextPreview);
            Assert.Equal(0, history.TotalImageBytes);
        }

        [Fact]
        public void HistoryStore_Enforces20EntryCapAnd50MiBImageBudgetAndDefensiveCloning()
        {
            var store = new ClipboardHistoryStore();
            var now = DateTimeOffset.UtcNow;

            // Add 25 text entries -> capped at 20
            for (var i = 1; i <= 25; i++)
            {
                var text = $"item-{i}";
                store.RecordText(text, text.Length, ClipboardImageCodec.ComputeContentHash(text), now.AddSeconds(i));
            }

            var textHistory = store.GetHistory();
            Assert.Equal(ClipboardLimits.MaxHistoryEntries, textHistory.Entries.Count);
            Assert.Equal("item-25", textHistory.Entries[0].Text);
            Assert.Equal("item-6", textHistory.Entries[^1].Text);

            // Add 6 distinct 9 MiB images (54 MiB > 50 MiB budget) -> oldest image evicted, 5 remain (45 MiB)
            string? latestImageId = null;
            for (var i = 0; i < 6; i++)
            {
                var bytes = new byte[9 * 1024 * 1024];
                bytes[0] = (byte)(i + 1);
                var hash = ClipboardImageCodec.ComputeContentHash(bytes);
                latestImageId = store.RecordImage(bytes, "image/png", 100, 100, hash, now.AddMinutes(i + 1));
            }

            var afterImages = store.GetHistory();
            Assert.Equal(5L * 9 * 1024 * 1024, afterImages.TotalImageBytes);
            Assert.True(afterImages.TotalImageBytes <= ClipboardLimits.MaxHistoryImageBytes);

            // Defensive cloning: mutating returned image bytes must not affect stored bytes
            var fetched = store.GetHistoryImage(latestImageId!);
            Assert.True(fetched.Found);
            Assert.NotNull(fetched.ImageBytes);
            Assert.Equal(6, fetched.ImageBytes![0]);
            fetched.ImageBytes[0] = 0xFF;

            var fetchedAgain = store.GetHistoryImage(latestImageId!);
            Assert.Equal(6, fetchedAgain.ImageBytes![0]);

            // FindEntry is case-insensitive and returns null on missing/blank IDs
            Assert.NotNull(store.FindEntry(latestImageId!.ToUpperInvariant()));
            Assert.Null(store.FindEntry("   "));
            Assert.Null(store.FindEntry("non-existent-id"));

            // Clear resets count and image byte budget (14 remaining text + 5 remaining images = 19)
            var cleared = store.Clear();
            Assert.Equal(afterImages.Entries.Count, cleared);
            Assert.Equal(19, cleared);
            var empty = store.GetHistory();
            Assert.Empty(empty.Entries);
            Assert.Equal(0, empty.TotalImageBytes);
        }

        [Fact]
        public void HistoryStore_DeduplicatesImageByHashWithoutDoubleCountingBytes()
        {
            var store = new ClipboardHistoryStore();
            var now = DateTimeOffset.UtcNow;
            var payload = new byte[1024];
            payload[0] = 0x42;
            var hash = ClipboardImageCodec.ComputeContentHash(payload);

            store.RecordImage(payload, "image/png", 32, 32, hash, now);
            store.RecordImage(payload, "image/png", 32, 32, hash, now.AddSeconds(1));

            var history = store.GetHistory();
            Assert.Single(history.Entries);
            Assert.Equal(1024, history.TotalImageBytes);
        }

        [Theory]
        [InlineData("image/png", "image/png")]
        [InlineData("IMAGE/PNG; charset=utf-8", "image/png")]
        [InlineData("image/jpeg", "image/jpeg")]
        [InlineData("image/jpg", "image/jpeg")]
        [InlineData("  image/webp ; quality=80 ", "image/webp")]
        [InlineData("image/svg+xml", null)]
        [InlineData("text/plain", null)]
        [InlineData("", null)]
        [InlineData(null, null)]
        public void ImageCodec_NormalizeAllowedImageMimeType_HandlesValidAliasesAndRejectsOthers(
            string? input,
            string? expected)
        {
            Assert.Equal(expected, ClipboardImageCodec.NormalizeAllowedImageMimeType(input));
        }

        [Fact]
        public void ImageCodec_ComputeContentHash_MatchesWindowsClipboardServiceForwarder()
        {
            const string sample = "Command clipboard hash test";
            var utf8 = Encoding.UTF8.GetBytes(sample);

            var textHash = ClipboardImageCodec.ComputeContentHash(sample);
            var bytesHash = ClipboardImageCodec.ComputeContentHash(utf8);

            Assert.Equal(64, textHash.Length);
            Assert.Equal(textHash, bytesHash);
            Assert.Equal(textHash, WindowsClipboardService.ComputeContentHash(sample));
            Assert.Equal(bytesHash, WindowsClipboardService.ComputeContentHash(utf8));
        }

        [Fact]
        public void ImageCodec_TryReadImageDimensions_ParsesPngJpegAndWebpVp8xHeaders()
        {
            // PNG (IHDR at offset 16..23)
            var png = new byte[32];
            png[0] = 0x89;
            png[1] = 0x50;
            png[2] = 0x4E;
            png[3] = 0x47;
            BinaryPrimitives.WriteUInt32BigEndian(png.AsSpan(16, 4), 1920);
            BinaryPrimitives.WriteUInt32BigEndian(png.AsSpan(20, 4), 1080);

            Assert.True(ClipboardImageCodec.TryReadImageDimensions(png, "image/png", out var pngW, out var pngH));
            Assert.Equal(1920, pngW);
            Assert.Equal(1080, pngH);

            // JPEG (SOI + APP0 skipped + SOF0 with 640x480)
            var jpeg = new byte[]
            {
                0xFF, 0xD8, // SOI
                0xFF, 0xE0, 0x00, 0x04, 0x00, 0x00, // APP0 segment (length 4)
                0xFF, 0xC0, 0x00, 0x0B, 0x08, // SOF0 segment (length 11), precision 8
                0x01, 0xE0, // height = 480
                0x02, 0x80, // width = 640
                0x01, 0x00, 0x00, 0x00, // padding
            };

            Assert.True(ClipboardImageCodec.TryReadImageDimensions(jpeg, "image/jpeg", out var jpgW, out var jpgH));
            Assert.Equal(640, jpgW);
            Assert.Equal(480, jpgH);

            // WebP VP8X (width-1 and height-1 in 24-bit little-endian at bytes 24..29)
            var webp = new byte[30];
            Encoding.ASCII.GetBytes("RIFF").CopyTo(webp, 0);
            Encoding.ASCII.GetBytes("WEBP").CopyTo(webp, 8);
            Encoding.ASCII.GetBytes("VP8X").CopyTo(webp, 12);
            var wMinus1 = 1280 - 1;
            var hMinus1 = 720 - 1;
            webp[24] = (byte)(wMinus1 & 0xFF);
            webp[25] = (byte)((wMinus1 >> 8) & 0xFF);
            webp[26] = (byte)((wMinus1 >> 16) & 0xFF);
            webp[27] = (byte)(hMinus1 & 0xFF);
            webp[28] = (byte)((hMinus1 >> 8) & 0xFF);
            webp[29] = (byte)((hMinus1 >> 16) & 0xFF);

            Assert.True(ClipboardImageCodec.TryReadImageDimensions(webp, "image/webp", out var webpW, out var webpH));
            Assert.Equal(1280, webpW);
            Assert.Equal(720, webpH);

            // Malformed / unsupported
            Assert.False(ClipboardImageCodec.TryReadImageDimensions(new byte[] { 1, 2, 3 }, "image/png", out _, out _));
            Assert.False(ClipboardImageCodec.TryReadImageDimensions(png, "image/gif", out _, out _));
        }

        [Fact]
        public void ImageCodec_NormalizeImageReadResult_PopulatesDimensionsHashAndHandlesOversized()
        {
            // Empty / no image
            Assert.Equal(ClipboardImageReadResult.Empty, ClipboardImageCodec.NormalizeImageReadResult(ClipboardImageReadResult.Empty));
            Assert.Equal(
                ClipboardImageReadResult.Empty,
                ClipboardImageCodec.NormalizeImageReadResult(new ClipboardImageReadResult(true, Array.Empty<byte>(), "image/png", 0, 0, 0, false)));

            // Missing dimensions & hash populated from PNG header
            var png = new byte[32];
            png[0] = 0x89;
            png[1] = 0x50;
            png[2] = 0x4E;
            png[3] = 0x47;
            BinaryPrimitives.WriteUInt32BigEndian(png.AsSpan(16, 4), 800);
            BinaryPrimitives.WriteUInt32BigEndian(png.AsSpan(20, 4), 600);

            var normalized = ClipboardImageCodec.NormalizeImageReadResult(
                new ClipboardImageReadResult(true, png, "image/png; charset=binary", 0, 0, png.Length, false, null));

            Assert.True(normalized.HasImage);
            Assert.False(normalized.TooLarge);
            Assert.Equal("image/png", normalized.MimeType);
            Assert.Equal(800, normalized.Width);
            Assert.Equal(600, normalized.Height);
            Assert.Equal(ClipboardImageCodec.ComputeContentHash(png), normalized.ContentHash);

            // Oversized payload (> 10 MiB)
            var oversized = new byte[ClipboardLimits.MaxImageBytes + 1];
            var tooLarge = ClipboardImageCodec.NormalizeImageReadResult(
                new ClipboardImageReadResult(true, oversized, "image/jpg", 4000, 3000, oversized.Length, false));

            Assert.True(tooLarge.HasImage);
            Assert.True(tooLarge.TooLarge);
            Assert.Null(tooLarge.ImageBytes);
            Assert.Null(tooLarge.ContentHash);
            Assert.Equal("image/jpeg", tooLarge.MimeType);
            Assert.Equal(oversized.Length, tooLarge.ByteLength);
        }

        [Fact]
        public async Task ClipboardAutoSyncService_WorksDirectlyAgainstIClipboardServiceMock()
        {
            var sent = new List<ClipboardUpdatePayload>();
            var tcs = new TaskCompletionSource<bool>(TaskCreationOptions.RunContinuationsAsynchronously);

            var clientProxy = new Mock<IClientProxy>();
            clientProxy
                .Setup(p => p.SendCoreAsync(DeckHub.ClipboardUpdateEvent, It.IsAny<object?[]>(), It.IsAny<CancellationToken>()))
                .Callback<string, object?[], CancellationToken>((_, args, _) =>
                {
                    if (args.Length > 0 && args[0] is ClipboardUpdatePayload payload)
                    {
                        sent.Add(payload);
                        tcs.TrySetResult(true);
                    }
                })
                .Returns(Task.CompletedTask);

            var hubClients = new Mock<IHubClients>();
            hubClients.Setup(c => c.Group(DeckHub.ClipboardAutoSyncGroupName)).Returns(clientProxy.Object);

            var hubContext = new Mock<IHubContext<DeckHub>>();
            hubContext.Setup(h => h.Clients).Returns(hubClients.Object);

            var clipboardMock = new Mock<IClipboardService>();
            clipboardMock.SetupProperty(s => s.ShouldProcessLiveUpdates);
            clipboardMock.Setup(s => s.StartListening()).Returns(true);

            var connected = 1;
            var subscribers = 1;
            using var autoSync = new ClipboardAutoSyncService(
                clipboardMock.Object,
                hubContext.Object,
                NullLogger<ClipboardAutoSyncService>.Instance,
                connectedCountProvider: () => connected,
                autoSyncSubscriberCountProvider: () => subscribers);

            await autoSync.StartAsync(CancellationToken.None);

            clipboardMock.Verify(s => s.StartListening(), Times.Once);
            Assert.NotNull(clipboardMock.Object.ShouldProcessLiveUpdates);
            Assert.True(clipboardMock.Object.ShouldProcessLiveUpdates!());

            subscribers = 0;
            Assert.False(clipboardMock.Object.ShouldProcessLiveUpdates!());
            subscribers = 1;

            var update = new ClipboardUpdatePayload(
                "mocked-live-update",
                18,
                ClipboardImageCodec.ComputeContentHash("mocked-live-update"),
                DateTimeOffset.UtcNow);
            clipboardMock.Raise(s => s.ClipboardChanged += null, update);

            await tcs.Task.WaitAsync(TimeSpan.FromSeconds(5));
            Assert.Single(sent);
            Assert.Equal("mocked-live-update", sent[0].Text);

            await autoSync.StopAsync(CancellationToken.None);

            Assert.Null(clipboardMock.Object.ShouldProcessLiveUpdates);
            clipboardMock.Verify(s => s.StopListening(), Times.Once);
        }
    }
}
