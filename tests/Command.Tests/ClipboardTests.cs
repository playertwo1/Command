using System;
using System.Collections.Generic;
using System.Drawing;
using System.Drawing.Imaging;
using System.IO;
using System.Linq;
using System.Reflection;
using System.Text;
using System.Threading;
using System.Threading.Tasks;
using Command.Controllers;
using Command.Hubs;
using Command.Models;
using Command.Services;
using Microsoft.AspNetCore.Authorization;
using Microsoft.AspNetCore.Http;
using Microsoft.AspNetCore.Http.Connections.Features;
using Microsoft.AspNetCore.Http.Features;
using Microsoft.AspNetCore.Mvc;
using Microsoft.AspNetCore.SignalR;
using Microsoft.Extensions.DependencyInjection;
using Microsoft.Extensions.Hosting;
using Microsoft.Extensions.Logging.Abstractions;
using Moq;
using Xunit;

namespace Command.Tests
{
    public class ClipboardTests
    {
        [Fact]
        public void Controller_RequiresPairedDeviceOrApiKeyAuthentication()
        {
            var authorize = typeof(ClipboardController).GetCustomAttribute<AuthorizeAttribute>();
            Assert.NotNull(authorize);
            Assert.Equal("PairedDevice,ApiKey", authorize!.AuthenticationSchemes);
        }

        [Fact]
        public void ServiceRegistration_RegistersClipboardServiceSingleton()
        {
            var services = new ServiceCollection();
            services.AddDeckCore();

            var descriptor = services.FirstOrDefault(s => s.ServiceType == typeof(IClipboardService));
            Assert.NotNull(descriptor);
            Assert.Equal(ServiceLifetime.Singleton, descriptor!.Lifetime);
            Assert.Equal(typeof(WindowsClipboardService), descriptor.ImplementationType);
        }

        [Fact]
        public async Task Get_ReturnsPlainTextAndUtf8ByteLength()
        {
            var service = new WindowsClipboardService(readClipboardText: () => "Olá Command 🚀");
            var controller = new ClipboardController(service);

            var result = Assert.IsType<OkObjectResult>(await controller.Get());
            var payload = Assert.IsType<ClipboardReadResponse>(result.Value);

            Assert.True(payload.HasText);
            Assert.Equal("Olá Command 🚀", payload.Text);
            Assert.Equal(Encoding.UTF8.GetByteCount("Olá Command 🚀"), payload.ByteLength);
        }

        [Fact]
        public async Task Get_WhenClipboardHasNoText_ReturnsNonErrorEmptyState()
        {
            var service = new WindowsClipboardService(readClipboardText: () => null);
            var controller = new ClipboardController(service);

            var result = Assert.IsType<OkObjectResult>(await controller.Get());
            var payload = Assert.IsType<ClipboardReadResponse>(result.Value);

            Assert.False(payload.HasText);
            Assert.Null(payload.Text);
            Assert.Equal(0, payload.ByteLength);
        }

        [Fact]
        public async Task Get_WhenClipboardExceeds64KiB_Returns413()
        {
            var oversized = new string('a', ClipboardLimits.MaxUtf8Bytes + 1);
            var service = new WindowsClipboardService(readClipboardText: () => oversized);
            var controller = new ClipboardController(service);

            var result = Assert.IsType<ObjectResult>(await controller.Get());
            Assert.Equal(413, result.StatusCode);
        }

        [Fact]
        public async Task Post_WritesLongUtf8TextUpTo64KiB()
        {
            string? captured = null;
            var service = new WindowsClipboardService(writeClipboardText: text => captured = text);
            var controller = new ClipboardController(service);

            var longText = new string('x', 2000) + " — café 🚀";
            var result = Assert.IsType<OkObjectResult>(await controller.Post(new ClipboardWriteRequest(longText)));
            var payload = Assert.IsType<ClipboardWriteResponse>(result.Value);

            Assert.True(payload.Success);
            Assert.False(payload.OpenedUrl);
            Assert.Equal(Encoding.UTF8.GetByteCount(longText), payload.ByteLength);
            Assert.Equal(longText, captured);
        }

        [Fact]
        public async Task Post_WhenTextExceeds64KiB_Returns413WithoutWriting()
        {
            var written = false;
            var service = new WindowsClipboardService(writeClipboardText: _ => written = true);
            var controller = new ClipboardController(service);

            // 16385 * 4-byte emoji = 65540 UTF-8 bytes (> 65536)
            var oversizedUtf8 = string.Concat(Enumerable.Repeat("🚀", 16385));
            var result = Assert.IsType<ObjectResult>(await controller.Post(new ClipboardWriteRequest(oversizedUtf8)));

            Assert.Equal(413, result.StatusCode);
            Assert.False(written);
        }

        [Fact]
        public async Task Post_WhenTextIsNullOrEmpty_Returns400()
        {
            var service = new WindowsClipboardService(writeClipboardText: _ => { });
            var controller = new ClipboardController(service);

            Assert.IsType<BadRequestObjectResult>(await controller.Post(null));
            Assert.IsType<BadRequestObjectResult>(await controller.Post(new ClipboardWriteRequest(null)));
            Assert.IsType<BadRequestObjectResult>(await controller.Post(new ClipboardWriteRequest(string.Empty)));
        }

        [Theory]
        [InlineData("https://example.com/path?q=1")]
        [InlineData("http://localhost:8080/status")]
        [InlineData("  https://github.com/playertwo1/Command  ")]
        public async Task Post_WithOpenUrl_LaunchesValidatedHttpAndHttpsUrls(string url)
        {
            string? written = null;
            var launched = new List<Uri>();
            var service = new WindowsClipboardService(
                writeClipboardText: text => written = text,
                launchUrl: uri => launched.Add(uri));
            var controller = new ClipboardController(service);

            var result = Assert.IsType<OkObjectResult>(await controller.Post(new ClipboardWriteRequest(url, OpenUrl: true)));
            var payload = Assert.IsType<ClipboardWriteResponse>(result.Value);

            Assert.True(payload.Success);
            Assert.True(payload.OpenedUrl);
            Assert.Equal(url, written);
            Assert.Single(launched);
            Assert.Equal(new Uri(url.Trim()).AbsoluteUri, launched[0].AbsoluteUri);
        }

        [Theory]
        [InlineData("file:///C:/Windows/System32/cmd.exe")]
        [InlineData("ms-msdt:/id PCWDiagnostic")]
        [InlineData("javascript:alert(1)")]
        [InlineData("cmd.exe /c calc")]
        [InlineData("ftp://example.com/file.txt")]
        [InlineData("https://example.com && calc.exe")]
        [InlineData("not a url")]
        public async Task Post_WithOpenUrl_RejectsDisallowedSchemesWith400(string disallowed)
        {
            var written = false;
            var launched = false;
            var service = new WindowsClipboardService(
                writeClipboardText: _ => written = true,
                launchUrl: _ => launched = true);
            var controller = new ClipboardController(service);

            var result = Assert.IsType<BadRequestObjectResult>(
                await controller.Post(new ClipboardWriteRequest(disallowed, OpenUrl: true)));

            Assert.Equal(400, result.StatusCode);
            Assert.False(written);
            Assert.False(launched);
        }

        [Fact]
        public void ServiceRegistration_RegistersClipboardAutoSyncHostedService()
        {
            var services = new ServiceCollection();
            services.AddDeckCore();

            Assert.Contains(
                services,
                s => s.ServiceType == typeof(IHostedService) &&
                     s.ImplementationType == typeof(ClipboardAutoSyncService));
        }

        [Theory]
        [InlineData("ExcludeClipboardContentFromMonitorProcessing")]
        [InlineData("CanIncludeInClipboardHistory")]
        [InlineData("Clipboard Viewer Ignore")]
        [InlineData("excludeclipboardcontentfrommonitorprocessing")]
        public void TryCaptureClipboardUpdate_WhenSensitiveFormatPresent_SkipsWithoutReadingText(string sensitiveFormat)
        {
            var readCalled = false;
            using var service = new WindowsClipboardService(
                readClipboardText: () =>
                {
                    readCalled = true;
                    return "super-secret-password";
                },
                readClipboardFormats: () => new[] { "CF_UNICODETEXT", sensitiveFormat });

            var update = service.TryCaptureClipboardUpdate();

            Assert.Null(update);
            Assert.False(readCalled);
        }

        [Fact]
        public void TryCaptureClipboardUpdate_SkipsEmptyAndNullText()
        {
            string? current = null;
            using var service = new WindowsClipboardService(
                readClipboardText: () => current,
                readClipboardFormats: () => Array.Empty<string>());

            Assert.Null(service.TryCaptureClipboardUpdate());

            current = string.Empty;
            Assert.Null(service.TryCaptureClipboardUpdate());
        }

        [Fact]
        public void TryCaptureClipboardUpdate_SkipsPayloadExceeding64KiB()
        {
            var oversized = new string('a', ClipboardLimits.MaxUtf8Bytes + 1);
            using var service = new WindowsClipboardService(
                readClipboardText: () => oversized,
                readClipboardFormats: () => Array.Empty<string>());

            Assert.Null(service.TryCaptureClipboardUpdate());
        }

        [Fact]
        public void TryCaptureClipboardUpdate_DeduplicatesConsecutiveIdenticalHashesAndAllowsNewValues()
        {
            var current = "https://example.com/first";
            using var service = new WindowsClipboardService(
                readClipboardText: () => current,
                readClipboardFormats: () => Array.Empty<string>());

            var first = service.TryCaptureClipboardUpdate();
            Assert.NotNull(first);
            Assert.Equal(current, first!.Text);
            Assert.Equal(Encoding.UTF8.GetByteCount(current), first.ByteLength);
            Assert.Equal(WindowsClipboardService.ComputeContentHash(current), first.ContentHash);

            // Same text twice in a row -> skipped
            Assert.Null(service.TryCaptureClipboardUpdate());

            // Different text -> emitted
            current = "https://example.com/second";
            var second = service.TryCaptureClipboardUpdate();
            Assert.NotNull(second);
            Assert.Equal(current, second!.Text);

            // Back to first text -> emitted again
            current = "https://example.com/first";
            var third = service.TryCaptureClipboardUpdate();
            Assert.NotNull(third);
            Assert.Equal(current, third!.Text);
        }

        [Fact]
        public void WriteText_RecordsHashSoSubsequentCaptureDoesNotEchoBack()
        {
            string? clipboard = null;
            using var service = new WindowsClipboardService(
                readClipboardText: () => clipboard,
                writeClipboardText: text => clipboard = text,
                readClipboardFormats: () => Array.Empty<string>());

            service.WriteText("sent-from-phone");

            Assert.Null(service.TryCaptureClipboardUpdate());
        }

        [Fact]
        public async Task ClipboardAutoSyncService_SkipsWhenNoClientsOrNoSubscribers_AndBroadcastsToOptedInMobileGroup()
        {
            var sent = new List<(string Group, string Method, ClipboardUpdatePayload Payload)>();

            var clientProxy = new Mock<IClientProxy>();
            clientProxy
                .Setup(p => p.SendCoreAsync(It.IsAny<string>(), It.IsAny<object?[]>(), It.IsAny<CancellationToken>()))
                .Callback<string, object?[], CancellationToken>((method, args, _) =>
                {
                    if (args.Length > 0 && args[0] is ClipboardUpdatePayload p)
                    {
                        sent.Add((DeckHub.ClipboardAutoSyncGroupName, method, p));
                    }
                })
                .Returns(Task.CompletedTask);

            var hubClients = new Mock<IHubClients>();
            hubClients.Setup(c => c.Group(DeckHub.ClipboardAutoSyncGroupName)).Returns(clientProxy.Object);

            var hubContext = new Mock<IHubContext<DeckHub>>();
            hubContext.Setup(h => h.Clients).Returns(hubClients.Object);

            var connectedCount = 0;
            var subscriberCount = 0;
            using var clipboard = new WindowsClipboardService(
                readClipboardText: () => "copied on PC",
                readClipboardFormats: () => Array.Empty<string>());
            using var autoSync = new ClipboardAutoSyncService(
                clipboard,
                hubContext.Object,
                NullLogger<ClipboardAutoSyncService>.Instance,
                connectedCountProvider: () => connectedCount,
                autoSyncSubscriberCountProvider: () => subscriberCount);

            var payload = clipboard.TryCaptureClipboardUpdate();
            Assert.NotNull(payload);

            // ConnectedCount == 0 -> skipped
            Assert.False(await autoSync.BroadcastUpdateAsync(payload!));
            Assert.Empty(sent);

            // ConnectedCount > 0, SubscriberCount == 0 -> skipped
            connectedCount = 1;
            Assert.False(await autoSync.BroadcastUpdateAsync(payload!));
            Assert.Empty(sent);

            // ConnectedCount > 0 and SubscriberCount > 0 -> broadcasts ReceiveClipboardUpdate to opted-in mobile group
            subscriberCount = 1;
            Assert.True(await autoSync.BroadcastUpdateAsync(payload!));
            Assert.Single(sent);
            Assert.Equal(DeckHub.ClipboardAutoSyncGroupName, sent[0].Group);
            Assert.Equal(DeckHub.ClipboardUpdateEvent, sent[0].Method);
            Assert.Equal("copied on PC", sent[0].Payload.Text);
        }

        [Fact]
        public async Task DeckHub_SetClipboardAutoSync_ExcludesWebConfiguratorAndAcceptsMobileClient()
        {
            var services = new ServiceCollection().BuildServiceProvider();
            var webGroups = new Mock<IGroupManager>();
            var webHttpContext = new DefaultHttpContext();
            webHttpContext.Request.QueryString = new QueryString("?client=web");

            var webFeatures = new FeatureCollection();
            webFeatures.Set<IHttpContextFeature>(new TestHttpContextFeature(webHttpContext));

            var webContext = new Mock<HubCallerContext>();
            webContext.SetupGet(c => c.ConnectionId).Returns("web-conn-1");
            webContext.SetupGet(c => c.Features).Returns(webFeatures);

            var webHub = new DeckHub(services, NullLogger<DeckHub>.Instance)
            {
                Context = webContext.Object,
                Groups = webGroups.Object,
            };

            Assert.False(await webHub.SetClipboardAutoSync(true));
            webGroups.Verify(
                g => g.AddToGroupAsync(It.IsAny<string>(), DeckHub.ClipboardAutoSyncGroupName, It.IsAny<CancellationToken>()),
                Times.Never);

            var mobileGroups = new Mock<IGroupManager>();
            var mobileHttpContext = new DefaultHttpContext();
            var mobileFeatures = new FeatureCollection();
            mobileFeatures.Set<IHttpContextFeature>(new TestHttpContextFeature(mobileHttpContext));

            var mobileContext = new Mock<HubCallerContext>();
            mobileContext.SetupGet(c => c.ConnectionId).Returns("mobile-conn-1");
            mobileContext.SetupGet(c => c.Features).Returns(mobileFeatures);

            var mobileHub = new DeckHub(services, NullLogger<DeckHub>.Instance)
            {
                Context = mobileContext.Object,
                Groups = mobileGroups.Object,
            };

            try
            {
                Assert.True(await mobileHub.SetClipboardAutoSync(true));
                mobileGroups.Verify(
                    g => g.AddToGroupAsync("mobile-conn-1", DeckHub.ClipboardAutoSyncGroupName, It.IsAny<CancellationToken>()),
                    Times.Once);
            }
            finally
            {
                Assert.True(await mobileHub.SetClipboardAutoSync(false));
                mobileGroups.Verify(
                    g => g.RemoveFromGroupAsync("mobile-conn-1", DeckHub.ClipboardAutoSyncGroupName, It.IsAny<CancellationToken>()),
                    Times.Once);
            }
        }

        [Fact]
        public async Task PersistentStaDispatcher_ReusesSingleStaWorkerAcrossConcurrentOperations_AndCleansUpOnDispose()
        {
            using var service = new WindowsClipboardService();

            var tasks = Enumerable.Range(0, 20)
                .Select(i => service.RunOnStaDispatcherAsync(() =>
                {
                    if (OperatingSystem.IsWindows())
                    {
                        Assert.Equal(ApartmentState.STA, Thread.CurrentThread.GetApartmentState());
                    }

                    return (Index: i, ThreadId: Environment.CurrentManagedThreadId);
                }))
                .ToArray();

            var results = await Task.WhenAll(tasks);

            Assert.Equal(20, results.Length);
            Assert.Equal(1, service.StaWorkerCreationCount);
            Assert.Single(results.Select(r => r.ThreadId).Distinct());

            using var canceledCts = new CancellationTokenSource();
            canceledCts.Cancel();
            await Assert.ThrowsAnyAsync<OperationCanceledException>(
                () => service.ReadTextAsync(canceledCts.Token));

            service.Dispose();
            await Assert.ThrowsAsync<ObjectDisposedException>(
                () => service.RunOnStaDispatcherAsync(() => "after-dispose"));
        }

        [Fact]
        public async Task Controller_RespectsRequestAbortedCancellationToken()
        {
            var mockService = new Mock<IClipboardService>();
            mockService
                .Setup(s => s.ReadTextAsync(It.IsAny<CancellationToken>()))
                .Returns<CancellationToken>(ct =>
                {
                    ct.ThrowIfCancellationRequested();
                    return Task.FromResult(new ClipboardReadResult(true, "ok", 2, false));
                });

            using var cts = new CancellationTokenSource();
            cts.Cancel();

            var controller = new ClipboardController(mockService.Object)
            {
                ControllerContext = new ControllerContext
                {
                    HttpContext = new DefaultHttpContext
                    {
                        RequestAborted = cts.Token,
                    },
                },
            };

            await Assert.ThrowsAnyAsync<OperationCanceledException>(() => controller.Get());
        }

        private static byte[] CreateMinimalPng(int width, int height, byte fill = 0x42)
        {
            var bytes = new byte[64];
            // PNG signature
            bytes[0] = 0x89;
            bytes[1] = 0x50;
            bytes[2] = 0x4E;
            bytes[3] = 0x47;
            bytes[4] = 0x0D;
            bytes[5] = 0x0A;
            bytes[6] = 0x1A;
            bytes[7] = 0x0A;
            // IHDR chunk length (13) + "IHDR"
            bytes[11] = 13;
            bytes[12] = (byte)'I';
            bytes[13] = (byte)'H';
            bytes[14] = (byte)'D';
            bytes[15] = (byte)'R';
            // Big-endian width and height
            bytes[16] = (byte)((width >> 24) & 0xFF);
            bytes[17] = (byte)((width >> 16) & 0xFF);
            bytes[18] = (byte)((width >> 8) & 0xFF);
            bytes[19] = (byte)(width & 0xFF);
            bytes[20] = (byte)((height >> 24) & 0xFF);
            bytes[21] = (byte)((height >> 16) & 0xFF);
            bytes[22] = (byte)((height >> 8) & 0xFF);
            bytes[23] = (byte)(height & 0xFF);
            for (var i = 24; i < bytes.Length; i++)
            {
                bytes[i] = fill;
            }

            return bytes;
        }

        [Fact]
        public async Task GetImage_ReturnsPngBytesAndHeaders_AndHandlesEmptyAndOversized()
        {
            var png = CreateMinimalPng(1920, 1080);
            ClipboardImageReadResult current = new(true, png, "image/png", 1920, 1080, png.Length, false);

            using var service = new WindowsClipboardService(readClipboardImage: () => current);
            var httpContext = new DefaultHttpContext();
            var controller = new ClipboardController(service)
            {
                ControllerContext = new ControllerContext { HttpContext = httpContext },
            };

            var fileResult = Assert.IsType<FileContentResult>(await controller.GetImage());
            Assert.Equal("image/png", fileResult.ContentType);
            Assert.Equal(png, fileResult.FileContents);
            Assert.Equal("1920", httpContext.Response.Headers["X-Clipboard-Width"].ToString());
            Assert.Equal("1080", httpContext.Response.Headers["X-Clipboard-Height"].ToString());
            Assert.Equal(WindowsClipboardService.ComputeContentHash(png), httpContext.Response.Headers["X-Clipboard-Hash"].ToString());

            // Empty image -> 404
            current = ClipboardImageReadResult.Empty;
            var notFound = Assert.IsType<NotFoundObjectResult>(await controller.GetImage());
            Assert.Equal(404, notFound.StatusCode);

            // Oversized image -> 413
            current = new ClipboardImageReadResult(true, null, "image/png", 4000, 4000, ClipboardLimits.MaxImageBytes + 1, true);
            var tooLarge = Assert.IsType<ObjectResult>(await controller.GetImage());
            Assert.Equal(413, tooLarge.StatusCode);
        }

        [Theory]
        [InlineData("image/png")]
        [InlineData("image/jpeg")]
        [InlineData("image/webp")]
        public async Task PostImage_AcceptsAllowedMimeTypes_AndSuppressesEcho(string mimeType)
        {
            byte[]? writtenBytes = null;
            string? writtenMime = null;
            var png = CreateMinimalPng(640, 480, 0x55);

            using var service = new WindowsClipboardService(
                readClipboardImage: () => writtenBytes is null
                    ? ClipboardImageReadResult.Empty
                    : new ClipboardImageReadResult(true, writtenBytes, writtenMime, 640, 480, writtenBytes.Length, false),
                writeClipboardImage: (bytes, mime) =>
                {
                    writtenBytes = bytes;
                    writtenMime = mime;
                },
                readClipboardFormats: () => Array.Empty<string>());

            var httpContext = new DefaultHttpContext();
            httpContext.Request.ContentType = mimeType;
            httpContext.Request.Body = new System.IO.MemoryStream(png);
            httpContext.Request.ContentLength = png.Length;

            var controller = new ClipboardController(service)
            {
                ControllerContext = new ControllerContext { HttpContext = httpContext },
            };

            var ok = Assert.IsType<OkObjectResult>(await controller.PostImage());
            var payload = Assert.IsType<ClipboardImageWriteResponse>(ok.Value);

            Assert.True(payload.Success);
            Assert.Equal(mimeType, payload.MimeType);
            Assert.Equal(png.Length, payload.ByteLength);
            Assert.Equal(WindowsClipboardService.ComputeContentHash(png), payload.ContentHash);
            Assert.Equal(png, writtenBytes);

            // Echo suppression: reading the exact written image back must not emit a live update
            Assert.Null(service.TryCaptureClipboardUpdate());
        }

        [Fact]
        public async Task PostImage_RejectsUnsupportedMimeAndOversizedPayloadWith415And413()
        {
            var writeCalled = false;
            using var service = new WindowsClipboardService(writeClipboardImage: (_, _) => writeCalled = true);

            // Unsupported MIME -> 415
            var unsupportedContext = new DefaultHttpContext();
            unsupportedContext.Request.ContentType = "image/svg+xml";
            unsupportedContext.Request.Body = new System.IO.MemoryStream(Encoding.UTF8.GetBytes("<svg/>"));
            var controller = new ClipboardController(service)
            {
                ControllerContext = new ControllerContext { HttpContext = unsupportedContext },
            };

            var unsupportedResult = Assert.IsType<ObjectResult>(await controller.PostImage());
            Assert.Equal(415, unsupportedResult.StatusCode);
            Assert.False(writeCalled);

            // Oversized (> 10 MiB) -> 413
            var oversizedBytes = new byte[ClipboardLimits.MaxImageBytes + 1];
            var oversizedContext = new DefaultHttpContext();
            oversizedContext.Request.ContentType = "image/png";
            oversizedContext.Request.Body = new System.IO.MemoryStream(oversizedBytes);
            oversizedContext.Request.ContentLength = oversizedBytes.Length;
            controller.ControllerContext = new ControllerContext { HttpContext = oversizedContext };

            var tooLargeResult = Assert.IsType<ObjectResult>(await controller.PostImage());
            Assert.Equal(413, tooLargeResult.StatusCode);
            Assert.False(writeCalled);
        }

        [Fact]
        public void TryCaptureClipboardUpdate_CapturesImageMetadataUnder2KiB_AndDeduplicates()
        {
            var png = CreateMinimalPng(1280, 720, 0x33);
            using var service = new WindowsClipboardService(
                readClipboardText: () => null,
                readClipboardImage: () => new ClipboardImageReadResult(true, png, "image/png", 1280, 720, png.Length, false),
                readClipboardFormats: () => Array.Empty<string>());

            var update = service.TryCaptureClipboardUpdate();
            Assert.NotNull(update);
            Assert.Equal(ClipboardKinds.Image, update!.Kind);
            Assert.Equal(string.Empty, update.Text);
            Assert.Equal("image/png", update.MimeType);
            Assert.Equal(1280, update.Width);
            Assert.Equal(720, update.Height);
            Assert.Equal(png.Length, update.ByteLength);
            Assert.False(string.IsNullOrWhiteSpace(update.EntryId));
            Assert.Equal(WindowsClipboardService.ComputeContentHash(png), update.ContentHash);

            // Serialized SignalR payload must stay well under 2 KiB
            var serialized = System.Text.Json.JsonSerializer.Serialize(update);
            Assert.True(Encoding.UTF8.GetByteCount(serialized) < 2048);

            // Consecutive identical image hash is deduplicated
            Assert.Null(service.TryCaptureClipboardUpdate());
        }

        [Fact]
        public void SensitiveClipboardFormat_ExcludesFromBothBroadcastAndHistory()
        {
            var png = CreateMinimalPng(100, 100, 0x77);
            using var service = new WindowsClipboardService(
                readClipboardText: () => "secret-token",
                readClipboardImage: () => new ClipboardImageReadResult(true, png, "image/png", 100, 100, png.Length, false),
                readClipboardFormats: () => new[] { "ExcludeClipboardContentFromMonitorProcessing" });

            Assert.Null(service.TryCaptureClipboardUpdate());
            Assert.Empty(service.GetHistory().Entries);
        }

        [Fact]
        public async Task HistoryRingBuffer_Enforces20EntryCap_50MiBImageCap_RestoreAndClear()
        {
            string? lastWrittenText = null;
            byte[]? lastWrittenImage = null;

            using var service = new WindowsClipboardService(
                writeClipboardText: text => lastWrittenText = text,
                writeClipboardImage: (bytes, _) => lastWrittenImage = bytes);
            var controller = new ClipboardController(service);

            // Insert 25 distinct text entries -> capped at 20, newest first
            for (var i = 1; i <= 25; i++)
            {
                await service.WriteTextAsync($"snippet-{i}");
            }

            var historyOk = Assert.IsType<OkObjectResult>(controller.GetHistory());
            var history = Assert.IsType<ClipboardHistoryResponse>(historyOk.Value);
            Assert.Equal(ClipboardLimits.MaxHistoryEntries, history.Entries.Count);
            Assert.Equal("snippet-25", history.Entries[0].Text);
            Assert.Equal("snippet-6", history.Entries[^1].Text);

            // Restore an older text entry
            var targetTextEntry = history.Entries.First(e => e.Text == "snippet-10");
            var restoreTextOk = Assert.IsType<OkObjectResult>(await controller.RestoreHistoryEntry(targetTextEntry.Id));
            var restoreTextPayload = Assert.IsType<ClipboardHistoryRestoreResponse>(restoreTextOk.Value);
            Assert.True(restoreTextPayload.Success);
            Assert.Equal("snippet-10", lastWrittenText);

            // Enforce 50 MiB total image byte cap: add 6 distinct 9 MiB images (54 MiB > 50 MiB)
            for (var i = 0; i < 6; i++)
            {
                var img = new byte[9 * 1024 * 1024];
                img[0] = 0x89;
                img[1] = 0x50;
                img[2] = 0x4E;
                img[3] = 0x47;
                img[100] = (byte)(i + 1);
                await service.WriteImageAsync(img, "image/png");
            }

            var afterImages = service.GetHistory();
            Assert.True(afterImages.TotalImageBytes <= ClipboardLimits.MaxHistoryImageBytes);
            var imageEntries = afterImages.Entries.Where(e => e.Kind == ClipboardKinds.Image).ToList();
            Assert.Equal(5, imageEntries.Count); // 5 * 9 MiB = 45 MiB <= 50 MiB

            // Fetch stored image bytes by history entry ID
            var latestImageId = imageEntries[0].Id;
            var imgFile = Assert.IsType<FileContentResult>(controller.GetHistoryImage(latestImageId));
            Assert.Equal("image/png", imgFile.ContentType);
            Assert.Equal(9 * 1024 * 1024, imgFile.FileContents.Length);

            // Restore image entry
            var restoreImgOk = Assert.IsType<OkObjectResult>(await controller.RestoreHistoryEntry(latestImageId));
            var restoreImgPayload = Assert.IsType<ClipboardHistoryRestoreResponse>(restoreImgOk.Value);
            Assert.True(restoreImgPayload.Success);
            Assert.Equal(ClipboardKinds.Image, restoreImgPayload.Kind);
            Assert.NotNull(lastWrittenImage);
            Assert.Equal(9 * 1024 * 1024, lastWrittenImage!.Length);

            // Clear history
            var clearOk = Assert.IsType<OkObjectResult>(controller.ClearHistory());
            Assert.NotNull(clearOk.Value);
            var emptyHistory = service.GetHistory();
            Assert.Empty(emptyHistory.Entries);
            Assert.Equal(0, emptyHistory.TotalImageBytes);
        }

        private static byte[] CreateEncodedPng(int width, int height, Color fillColor)
        {
            using var bitmap = new Bitmap(width, height, PixelFormat.Format32bppArgb);
            using (var graphics = Graphics.FromImage(bitmap))
            {
                graphics.Clear(fillColor);
            }

            using var stream = new MemoryStream();
            bitmap.Save(stream, ImageFormat.Png);
            return stream.ToArray();
        }

        [Fact]
        public async Task GetHistoryImage_WithMaxDimension_ResizesPreservingAspectRatio_Caches_AndEvictsOnClear()
        {
            var fullPng = CreateEncodedPng(800, 400, Color.SteelBlue);
            using var service = new WindowsClipboardService(
                writeClipboardImage: (_, _) => { });
            var httpContext = new DefaultHttpContext();
            var controller = new ClipboardController(service)
            {
                ControllerContext = new ControllerContext { HttpContext = httpContext },
            };

            var writeResult = await service.WriteImageAsync(fullPng, "image/png");
            var entryId = writeResult.EntryId;

            // Omitting maxDimension returns original full-resolution bytes verbatim
            var fullResult = Assert.IsType<FileContentResult>(controller.GetHistoryImage(entryId));
            Assert.Equal("image/png", fullResult.ContentType);
            Assert.Equal(fullPng, fullResult.FileContents);
            Assert.Equal(writeResult.ContentHash, httpContext.Response.Headers["X-Clipboard-Hash"].ToString());
            Assert.Equal(0, service.ThumbnailGenerationCount);

            // Requesting maxDimension=168 returns downscaled 168x84 PNG preserving 2:1 aspect ratio
            var thumbResult1 = Assert.IsType<FileContentResult>(controller.GetHistoryImage(entryId, maxDimension: 168));
            Assert.Equal("image/png", thumbResult1.ContentType);
            Assert.Equal(writeResult.ContentHash, httpContext.Response.Headers["X-Clipboard-Hash"].ToString());
            Assert.True(WindowsClipboardService.TryReadImageDimensions(thumbResult1.FileContents, "image/png", out var thumbW, out var thumbH));
            Assert.Equal(168, thumbW);
            Assert.Equal(84, thumbH);
            Assert.True(thumbResult1.FileContents.Length < fullPng.Length);
            Assert.Equal(1, service.ThumbnailGenerationCount);
            Assert.Equal(1, service.CachedThumbnailEntryCount);

            // Repeated request for same entryId & maxDimension hits cache without regenerating
            var thumbResult2 = Assert.IsType<FileContentResult>(controller.GetHistoryImage(entryId, maxDimension: 168));
            Assert.Equal(thumbResult1.FileContents, thumbResult2.FileContents);
            Assert.Equal(1, service.ThumbnailGenerationCount);

            // Clamping: below 64 clamps to 64 (64x32), above 512 clamps to 512 (512x256)
            var minClamped = Assert.IsType<FileContentResult>(controller.GetHistoryImage(entryId, maxDimension: 16));
            Assert.True(WindowsClipboardService.TryReadImageDimensions(minClamped.FileContents, "image/png", out var minW, out var minH));
            Assert.Equal(64, minW);
            Assert.Equal(32, minH);

            var maxClamped = Assert.IsType<FileContentResult>(controller.GetHistoryImage(entryId, maxDimension: 2048));
            Assert.True(WindowsClipboardService.TryReadImageDimensions(maxClamped.FileContents, "image/png", out var maxW, out var maxH));
            Assert.Equal(512, maxW);
            Assert.Equal(256, maxH);

            // ClearHistory evicts cached thumbnails
            _ = Assert.IsType<OkObjectResult>(controller.ClearHistory());
            Assert.Equal(0, service.CachedThumbnailEntryCount);

            // Missing entry still returns 404 HISTORY_IMAGE_NOT_FOUND
            var notFound = Assert.IsType<NotFoundObjectResult>(controller.GetHistoryImage(entryId, maxDimension: 168));
            Assert.Equal(404, notFound.StatusCode);
        }

        [Fact]
        public async Task GetHistoryImage_WhenSourceFitsWithinMaxDimension_ReturnsOriginalWithoutReencoding_AndEvictsOnRingBufferOverflow()
        {
            var smallPng = CreateEncodedPng(100, 80, Color.SeaGreen);
            var largePng = CreateEncodedPng(600, 900, Color.Coral);

            using var service = new WindowsClipboardService(
                writeClipboardImage: (_, _) => { });
            var controller = new ClipboardController(service);

            var smallEntry = await service.WriteImageAsync(smallPng, "image/png");
            var smallThumb = Assert.IsType<FileContentResult>(controller.GetHistoryImage(smallEntry.EntryId, maxDimension: 168));
            Assert.Equal(smallPng, smallThumb.FileContents);
            Assert.Equal(0, service.ThumbnailGenerationCount);

            // Portrait image 600x900 with maxDimension=168 -> 112x168
            var largeEntry = await service.WriteImageAsync(largePng, "image/png");
            var portraitThumb = Assert.IsType<FileContentResult>(controller.GetHistoryImage(largeEntry.EntryId, maxDimension: 168));
            Assert.True(WindowsClipboardService.TryReadImageDimensions(portraitThumb.FileContents, "image/png", out var pW, out var pH));
            Assert.Equal(112, pW);
            Assert.Equal(168, pH);
            Assert.Equal(1, service.CachedThumbnailEntryCount);

            // Push 20 text entries to evict the image entries from the ring buffer
            for (var i = 0; i < ClipboardLimits.MaxHistoryEntries; i++)
            {
                await service.WriteTextAsync($"evict-{i}");
            }

            Assert.Equal(0, service.CachedThumbnailEntryCount);
        }

        [Fact]
        public async Task GetHistoryImage_WithMaxDimension_Webp_ResizesToPng_AndCaches()
        {
            if (!OperatingSystem.IsWindows())
            {
                return;
            }

            await VerifyWebpThumbnailOnWindowsAsync();
        }

        [System.Runtime.CompilerServices.MethodImpl(System.Runtime.CompilerServices.MethodImplOptions.NoInlining)]
        private static async Task VerifyWebpThumbnailOnWindowsAsync()
        {
            // Valid 256x128 lossless VP8L WebP with solid RGBA (0x12, 0x34, 0x56, 0xFF)
            var oversizedWebp = Convert.FromBase64String("UklGRiQAAABXRUJQVlA4TBcAAAAv/8AfAAdQmkrUqv8BAEX6/58i+p/6DwA=");
            using var service = new WindowsClipboardService(
                writeClipboardImage: (_, _) => { });
            var controller = new ClipboardController(service);

            var writeResult = await service.WriteImageAsync(oversizedWebp, "image/webp");
            var entryId = writeResult.EntryId;

            var webpCodecAvailable = true;
            try
            {
                using var probe = WindowsClipboardService.DecodeWindowsClipboardBitmap(oversizedWebp, "image/webp");
                Assert.Equal(256, probe.Width);
                Assert.Equal(128, probe.Height);
            }
            catch (ArgumentException)
            {
                // Minimal Windows installations (such as Windows Server runners) without the
                // Microsoft WebP Image Extensions WIC codec fall back to returning the original bytes.
                webpCodecAvailable = false;
            }

            var thumbResult1 = Assert.IsType<FileContentResult>(controller.GetHistoryImage(entryId, maxDimension: 128));
            if (!webpCodecAvailable)
            {
                Assert.Equal("image/webp", thumbResult1.ContentType);
                Assert.Equal(oversizedWebp, thumbResult1.FileContents);
                Assert.Equal(0, service.ThumbnailGenerationCount);
                Assert.Equal(0, service.CachedThumbnailEntryCount);
                return;
            }

            Assert.Equal("image/png", thumbResult1.ContentType);
            Assert.True(WindowsClipboardService.TryReadImageDimensions(thumbResult1.FileContents, "image/png", out var thumbW, out var thumbH));
            Assert.Equal(128, thumbW);
            Assert.Equal(64, thumbH);
            Assert.Equal(1, service.ThumbnailGenerationCount);
            Assert.Equal(1, service.CachedThumbnailEntryCount);

            // Repeated request hits _thumbnailCache without regenerating
            var thumbResult2 = Assert.IsType<FileContentResult>(controller.GetHistoryImage(entryId, maxDimension: 128));
            Assert.Equal("image/png", thumbResult2.ContentType);
            Assert.Equal(thumbResult1.FileContents, thumbResult2.FileContents);
            Assert.Equal(1, service.ThumbnailGenerationCount);
        }

        [Fact]
        public async Task RunOnStaDispatcherAsync_PreservesArgumentException_AndWrapsOtherExceptions()
        {
            using var service = new WindowsClipboardService();

            var argEx = await Assert.ThrowsAsync<ArgumentException>(() =>
                service.RunOnStaDispatcherAsync<int>(() => throw new ArgumentException("corrupt image", "imageBytes")));
            Assert.Contains("corrupt image", argEx.Message);

            var wrapped = await Assert.ThrowsAsync<InvalidOperationException>(() =>
                service.RunOnStaDispatcherAsync<int>(() => throw new System.Runtime.InteropServices.ExternalException("clipboard busy")));
            Assert.Equal("Windows clipboard operation failed.", wrapped.Message);
            Assert.IsType<System.Runtime.InteropServices.ExternalException>(wrapped.InnerException);
        }

        [Fact]
        public async Task PostImage_WhenImageDecodeThrowsArgumentException_Returns400InvalidImage()
        {
            var invalidBytes = Encoding.UTF8.GetBytes("not-a-valid-image");
            using var service = new WindowsClipboardService(
                writeClipboardImage: (_, _) => throw new ArgumentException("Invalid image bytes."));

            var httpContext = new DefaultHttpContext();
            httpContext.Request.ContentType = "image/webp";
            httpContext.Request.Body = new System.IO.MemoryStream(invalidBytes);
            httpContext.Request.ContentLength = invalidBytes.Length;

            var controller = new ClipboardController(service)
            {
                ControllerContext = new ControllerContext { HttpContext = httpContext },
            };

            var badRequest = Assert.IsType<BadRequestObjectResult>(await controller.PostImage());
            Assert.Equal(400, badRequest.StatusCode);
            var json = System.Text.Json.JsonSerializer.Serialize(badRequest.Value);
            Assert.Contains("INVALID_IMAGE", json);
        }

        [Fact]
        public async Task PostImage_WhenStaWriteThrowsArgumentExceptionOnWindows_Returns400InvalidImage()
        {
            if (!OperatingSystem.IsWindows())
            {
                return;
            }

            var invalidBytes = Encoding.UTF8.GetBytes("not-a-valid-webp");
            using var service = new WindowsClipboardService();

            var httpContext = new DefaultHttpContext();
            httpContext.Request.ContentType = "image/webp";
            httpContext.Request.Body = new System.IO.MemoryStream(invalidBytes);
            httpContext.Request.ContentLength = invalidBytes.Length;

            var controller = new ClipboardController(service)
            {
                ControllerContext = new ControllerContext { HttpContext = httpContext },
            };

            var badRequest = Assert.IsType<BadRequestObjectResult>(await controller.PostImage());
            Assert.Equal(400, badRequest.StatusCode);
            var json = System.Text.Json.JsonSerializer.Serialize(badRequest.Value);
            Assert.Contains("INVALID_IMAGE", json);
        }

        [Fact]
        public void DecodeWindowsClipboardBitmap_DecodesValidWebpAndRejectsCorruptBytes()
        {
            if (!OperatingSystem.IsWindows())
            {
                return;
            }

            VerifyDecodeWindowsClipboardBitmapOnWindows();
        }

        [System.Runtime.CompilerServices.MethodImpl(System.Runtime.CompilerServices.MethodImplOptions.NoInlining)]
        private static void VerifyDecodeWindowsClipboardBitmapOnWindows()
        {
            // Valid 2x2 lossless VP8L WebP with solid RGBA (0x12, 0x34, 0x56, 0xFF)
            var validWebp = Convert.FromBase64String("UklGRh4AAABXRUJQVlA4TBEAAAAvAUAAAAdQmkrUqv+BiOh/AAA=");

            try
            {
                using var bitmap = WindowsClipboardService.DecodeWindowsClipboardBitmap(validWebp, "image/webp");
                Assert.Equal(2, bitmap.Width);
                Assert.Equal(2, bitmap.Height);
                var pixel = bitmap.GetPixel(0, 0);
                Assert.Equal(0x12, pixel.R);
                Assert.Equal(0x34, pixel.G);
                Assert.Equal(0x56, pixel.B);
                Assert.Equal(0xFF, pixel.A);
            }
            catch (ArgumentException)
            {
                // Minimal Windows installations (such as Windows Server runners) without the
                // Microsoft WebP Image Extensions WIC codec must translate codec failures into
                // ArgumentException (HTTP 400).
            }

            var corruptWebp = Encoding.ASCII.GetBytes("RIFF\x10\0\0\0WEBPcorrupt");
            Assert.Throws<ArgumentException>(() =>
                WindowsClipboardService.DecodeWindowsClipboardBitmap(corruptWebp, "image/webp"));

            var corruptPng = Encoding.UTF8.GetBytes("not-a-png");
            Assert.Throws<ArgumentException>(() =>
                WindowsClipboardService.DecodeWindowsClipboardBitmap(corruptPng, "image/png"));
        }

        private sealed class TestHttpContextFeature : IHttpContextFeature
        {
            public TestHttpContextFeature(HttpContext? httpContext)
            {
                HttpContext = httpContext;
            }

            public HttpContext? HttpContext { get; set; }
        }
    }
}
