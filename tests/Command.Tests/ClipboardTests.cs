using System;
using System.Collections.Generic;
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
