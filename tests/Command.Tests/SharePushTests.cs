using System;
using System.Collections.Generic;
using System.IO;
using System.Net;
using System.Security.Claims;
using System.Security.Cryptography;
using System.Text;
using System.Threading;
using System.Threading.Tasks;
using Command.Controllers;
using Command.Hubs;
using Command.Models;
using Command.Services;
using Microsoft.AspNetCore.Http;
using Microsoft.AspNetCore.Mvc;
using Microsoft.AspNetCore.SignalR;
using Microsoft.Extensions.Logging.Abstractions;
using Moq;
using Xunit;

namespace Command.Tests
{
    public class SharePushTests : IDisposable
    {
        private readonly string _testBaseDir;
        private readonly string _inboundDir;
        private readonly string _outboundDir;
        private readonly string _filesDir;
        private readonly JobHistoryService _jobHistory;
        private readonly TransferService _transferService;

        public SharePushTests()
        {
            _testBaseDir = Path.Combine(Path.GetTempPath(), "CommandSharePushTests_" + Guid.NewGuid().ToString("N"));
            _inboundDir = Path.Combine(_testBaseDir, "inbound");
            _outboundDir = Path.Combine(_testBaseDir, "outbound");
            _filesDir = Path.Combine(_testBaseDir, "local_files");

            Directory.CreateDirectory(_inboundDir);
            Directory.CreateDirectory(_outboundDir);
            Directory.CreateDirectory(_filesDir);

            _jobHistory = new JobHistoryService(
                NullLogger<JobHistoryService>.Instance,
                Path.Combine(_testBaseDir, "jobs.json"));
            _transferService = new TransferService(
                _jobHistory,
                NullLogger<TransferService>.Instance,
                _inboundDir,
                _outboundDir);
        }

        public void Dispose()
        {
            try
            {
                if (Directory.Exists(_testBaseDir))
                    Directory.Delete(_testBaseDir, recursive: true);
            }
            catch (IOException) { }
            catch (UnauthorizedAccessException) { }
        }

        private static string ComputeSha256(byte[] bytes)
        {
            return Convert.ToHexString(SHA256.HashData(bytes)).ToLowerInvariant();
        }

        private static (Mock<IHubContext<DeckHub>> HubContext, List<(string Target, string Method, SharePushPayloadDto Payload)> Emitted) CreateMockHubContext()
        {
            var emitted = new List<(string Target, string Method, SharePushPayloadDto Payload)>();
            var allProxy = new Mock<IClientProxy>();
            allProxy
                .Setup(p => p.SendCoreAsync(It.IsAny<string>(), It.IsAny<object?[]>(), It.IsAny<CancellationToken>()))
                .Callback<string, object?[], CancellationToken>((method, args, _) =>
                {
                    if (args.Length > 0 && args[0] is SharePushPayloadDto dto)
                        emitted.Add(("ALL", method, dto));
                })
                .Returns(Task.CompletedTask);

            var groupProxy = new Mock<IClientProxy>();
            groupProxy
                .Setup(p => p.SendCoreAsync(It.IsAny<string>(), It.IsAny<object?[]>(), It.IsAny<CancellationToken>()))
                .Callback<string, object?[], CancellationToken>((method, args, _) =>
                {
                    if (args.Length > 0 && args[0] is SharePushPayloadDto dto)
                        emitted.Add(("GROUP", method, dto));
                })
                .Returns(Task.CompletedTask);

            var hubClients = new Mock<IHubClients>();
            hubClients.Setup(c => c.All).Returns(allProxy.Object);
            hubClients.Setup(c => c.Group(It.IsAny<string>())).Returns(groupProxy.Object);

            var hubContext = new Mock<IHubContext<DeckHub>>();
            hubContext.Setup(h => h.Clients).Returns(hubClients.Object);

            return (hubContext, emitted);
        }

        private TransfersController CreateController(ISharePushService sharePush, IPAddress remoteIp, string? origin = null, string? secFetchSite = null)
        {
            var httpContext = new DefaultHttpContext();
            httpContext.Connection.RemoteIpAddress = remoteIp;
            if (origin is not null) httpContext.Request.Headers["Origin"] = origin;
            if (secFetchSite is not null) httpContext.Request.Headers["Sec-Fetch-Site"] = secFetchSite;

            return new TransfersController(_transferService, new DestinationFolderStore(":memory:"), sharePush)
            {
                ControllerContext = new ControllerContext { HttpContext = httpContext }
            };
        }

        [Fact]
        public async Task PushFile_RegistersSignedToken_EmitsSignalR_AndStreamsWithSha256()
        {
            var filePath = Path.Combine(_filesDir, "report.pdf");
            var content = Encoding.UTF8.GetBytes("PDF test content for PC-to-phone share push");
            await File.WriteAllBytesAsync(filePath, content);
            var expectedSha = ComputeSha256(content);

            var (hubContext, emitted) = CreateMockHubContext();
            var sharePush = new SharePushService(_transferService, NullLogger<SharePushService>.Instance, hubContext.Object);
            var controller = CreateController(sharePush, IPAddress.Loopback);

            var pushAction = await controller.CreateSharePush(new SharePushRequest(Kind: "file", FilePath: filePath));
            var okResult = Assert.IsType<OkObjectResult>(pushAction);
            var payload = Assert.IsType<SharePushPayloadDto>(okResult.Value);

            Assert.Equal("file", payload.Kind);
            Assert.Equal("report.pdf", payload.FileName);
            Assert.Equal(content.Length, payload.SizeBytes);
            Assert.Equal(expectedSha, payload.Sha256);
            Assert.False(string.IsNullOrWhiteSpace(payload.Token));
            Assert.Equal(Environment.MachineName, payload.SenderHost);
            Assert.Single(emitted);
            Assert.Equal("ReceiveSharePush", emitted[0].Method);

            // Download via token streams content with X-Checksum-Sha256
            var downloadAction = await controller.DownloadPushedFile(payload.Token!);
            var fileResult = Assert.IsType<FileStreamResult>(downloadAction);
            Assert.Equal("report.pdf", fileResult.FileDownloadName);
            Assert.Equal(expectedSha, controller.Response.Headers["X-Checksum-Sha256"].ToString());

            using var ms = new MemoryStream();
            await fileResult.FileStream.CopyToAsync(ms);
            await fileResult.FileStream.DisposeAsync();
            Assert.Equal(content, ms.ToArray());

            // Second download attempt fails because token is revoked on consumption
            var secondAttempt = await controller.DownloadPushedFile(payload.Token!);
            Assert.IsType<NotFoundObjectResult>(secondAttempt);
        }

        [Fact]
        public async Task PushFile_RejectsBlockedExtensionsAndSymlinks()
        {
            var exePath = Path.Combine(_filesDir, "payload.exe");
            await File.WriteAllTextAsync(exePath, "not a real exe");

            var targetTxt = Path.Combine(_filesDir, "real.txt");
            await File.WriteAllTextAsync(targetTxt, "hello");
            var symlinkPath = Path.Combine(_filesDir, "link.txt");
            File.CreateSymbolicLink(symlinkPath, targetTxt);

            var sharePush = new SharePushService(_transferService, NullLogger<SharePushService>.Instance);
            var controller = CreateController(sharePush, IPAddress.Loopback);

            var blockedRes = await controller.CreateSharePush(new SharePushRequest(Kind: "file", FilePath: exePath));
            var badReq = Assert.IsType<BadRequestObjectResult>(blockedRes);
            Assert.Contains("BLOCKED_EXTENSION", badReq.Value!.ToString());

            var symlinkRes = await controller.CreateSharePush(new SharePushRequest(Kind: "file", FilePath: symlinkPath));
            var forbidden = Assert.IsType<ObjectResult>(symlinkRes);
            Assert.Equal(StatusCodes.Status403Forbidden, forbidden.StatusCode);
        }

        [Fact]
        public async Task DownloadPushedFile_Returns410GoneAfter10MinuteTtlExpiry()
        {
            var now = new DateTimeOffset(2026, 12, 19, 10, 0, 0, TimeSpan.Zero);
            _transferService.PushClock = () => now;

            var filePath = Path.Combine(_filesDir, "notes.txt");
            await File.WriteAllTextAsync(filePath, "temporary notes");

            var sharePush = new SharePushService(_transferService, NullLogger<SharePushService>.Instance)
            {
                Clock = () => now
            };
            var controller = CreateController(sharePush, IPAddress.Loopback);

            var ok = Assert.IsType<OkObjectResult>(
                await controller.CreateSharePush(new SharePushRequest(Kind: "file", FilePath: filePath)));
            var payload = Assert.IsType<SharePushPayloadDto>(ok.Value);

            // Advance clock past 10 minutes
            now = now.AddMinutes(10).AddSeconds(1);

            var expiredResult = await controller.DownloadPushedFile(payload.Token!);
            var statusResult = Assert.IsType<ObjectResult>(expiredResult);
            Assert.Equal(StatusCodes.Status410Gone, statusResult.StatusCode);
        }

        [Fact]
        public async Task CreateSharePush_RejectsNonLoopbackAndCrossSiteCallers()
        {
            var sharePush = new SharePushService(_transferService, NullLogger<SharePushService>.Instance);

            var remoteController = CreateController(sharePush, IPAddress.Parse("192.168.1.50"));
            var remoteResult = await remoteController.CreateSharePush(
                new SharePushRequest(Kind: "url", Url: "https://example.com"));
            var remoteForbidden = Assert.IsType<ObjectResult>(remoteResult);
            Assert.Equal(StatusCodes.Status403Forbidden, remoteForbidden.StatusCode);

            var crossSiteController = CreateController(sharePush, IPAddress.Loopback, origin: "https://evil.example", secFetchSite: "cross-site");
            var crossSiteResult = await crossSiteController.CreateSharePush(
                new SharePushRequest(Kind: "url", Url: "https://example.com"));
            var crossSiteForbidden = Assert.IsType<ObjectResult>(crossSiteResult);
            Assert.Equal(StatusCodes.Status403Forbidden, crossSiteForbidden.StatusCode);
        }

        [Fact]
        public async Task PushUrl_AllowsHttpAndHttps_RejectsOtherSchemes()
        {
            var (hubContext, emitted) = CreateMockHubContext();
            var sharePush = new SharePushService(_transferService, NullLogger<SharePushService>.Instance, hubContext.Object);
            var controller = CreateController(sharePush, IPAddress.Loopback);

            var ok = Assert.IsType<OkObjectResult>(
                await controller.CreateSharePush(new SharePushRequest(Kind: "url", Url: "https://example.com/docs?q=1")));
            var payload = Assert.IsType<SharePushPayloadDto>(ok.Value);
            Assert.Equal("url", payload.Kind);
            Assert.Equal("https://example.com/docs?q=1", payload.Url);
            Assert.Single(emitted);

            var badJs = await controller.CreateSharePush(new SharePushRequest(Kind: "url", Url: "javascript:alert(1)"));
            Assert.IsType<BadRequestObjectResult>(badJs);

            var badFile = await controller.CreateSharePush(new SharePushRequest(Kind: "url", Url: "file:///C:/Windows/win.ini"));
            Assert.IsType<BadRequestObjectResult>(badFile);
        }

        [Fact]
        public async Task DeckHub_OnConnectedAsync_ReplaysUnexpiredUnacknowledgedPushes_WithoutDuplicatingAcked()
        {
            var now = new DateTimeOffset(2026, 12, 19, 12, 0, 0, TimeSpan.Zero);
            var sharePush = new SharePushService(_transferService, NullLogger<SharePushService>.Instance)
            {
                Clock = () => now
            };

            var push1 = (await sharePush.PushUrlAsync("https://example.com/1", targetDeviceId: "phone-A")).Payload!;
            var push2 = (await sharePush.PushUrlAsync("https://example.com/2", targetDeviceId: null)).Payload!;
            _ = (await sharePush.PushUrlAsync("https://example.com/other", targetDeviceId: "phone-B")).Payload!;

            var replayed = new List<SharePushPayloadDto>();
            var callerProxy = new Mock<ISingleClientProxy>();
            callerProxy
                .Setup(c => c.SendCoreAsync("ReceiveSharePush", It.IsAny<object?[]>(), It.IsAny<CancellationToken>()))
                .Callback<string, object?[], CancellationToken>((_, args, _) =>
                {
                    if (args.Length > 0 && args[0] is SharePushPayloadDto dto)
                        replayed.Add(dto);
                })
                .Returns(Task.CompletedTask);

            var clientsMock = new Mock<IHubCallerClients>();
            clientsMock.Setup(c => c.Caller).Returns(callerProxy.Object);

            var groupsMock = new Mock<IGroupManager>();
            groupsMock
                .Setup(g => g.AddToGroupAsync(It.IsAny<string>(), It.IsAny<string>(), It.IsAny<CancellationToken>()))
                .Returns(Task.CompletedTask);

            var identity = new ClaimsIdentity(new[] { new Claim("device_id", "phone-A") }, "PairedDevice");
            var contextMock = new Mock<HubCallerContext>();
            contextMock.Setup(c => c.ConnectionId).Returns("conn-1");
            contextMock.Setup(c => c.User).Returns(new ClaimsPrincipal(identity));

            var spMock = new Mock<IServiceProvider>();
            spMock.Setup(s => s.GetService(typeof(ISharePushService))).Returns(sharePush);

            var hub = new DeckHub(spMock.Object, NullLogger<DeckHub>.Instance)
            {
                Clients = clientsMock.Object,
                Groups = groupsMock.Object,
                Context = contextMock.Object,
            };

            // First reconnect: phone-A receives push1 (targeted) and push2 (broadcast), NOT phone-B's push
            await hub.OnConnectedAsync();
            Assert.Equal(2, replayed.Count);
            Assert.Contains(replayed, p => p.PushId == push1.PushId);
            Assert.Contains(replayed, p => p.PushId == push2.PushId);

            // Acknowledge both pushes
            Assert.True(await hub.AcknowledgeSharePush(push1.PushId));
            Assert.True(await hub.AcknowledgeSharePush(push2.PushId));

            // Second reconnect: nothing replayed for phone-A
            replayed.Clear();
            await hub.OnConnectedAsync();
            Assert.Empty(replayed);
        }

        [Fact]
        public async Task PushFile_ByRootIdAndRelativePath_ResolvesOutboundNestedFileAndDestinationFolder()
        {
            var docsDir = Path.Combine(_outboundDir, "Documents");
            Directory.CreateDirectory(docsDir);
            var pdfPath = Path.Combine(docsDir, "Quarterly_Report.pdf");
            var content = Encoding.UTF8.GetBytes("Quarterly report PDF content");
            await File.WriteAllBytesAsync(pdfPath, content);
            var expectedSha = ComputeSha256(content);

            var customDir = Path.Combine(_testBaseDir, "CustomShared");
            Directory.CreateDirectory(customDir);
            var customFile = Path.Combine(customDir, "notes.txt");
            await File.WriteAllTextAsync(customFile, "Custom folder file");

            var destinations = new DestinationFolderStore(":memory:");
            var customDest = destinations.Add("Shared Custom", "folder", customDir);

            var transferWithDestinations = new TransferService(
                _jobHistory,
                NullLogger<TransferService>.Instance,
                _inboundDir,
                _outboundDir,
                destinations);

            // Custom destination folder is also browsable
            var browseCustom = transferWithDestinations.BrowseDirectory(customDest.Id, null, "test-device");
            Assert.True(browseCustom.Success);
            Assert.Contains(browseCustom.Items, i => !i.IsDirectory && i.Name == "notes.txt");

            var (hubContext, emitted) = CreateMockHubContext();
            var sharePush = new SharePushService(transferWithDestinations, NullLogger<SharePushService>.Instance, hubContext.Object);
            var httpContext = new DefaultHttpContext();
            httpContext.Connection.RemoteIpAddress = IPAddress.Loopback;
            var controller = new TransfersController(transferWithDestinations, destinations, sharePush)
            {
                ControllerContext = new ControllerContext { HttpContext = httpContext }
            };

            // Kind omitted, inferred from rootId + relativePath
            var pushAction = await controller.CreateSharePush(
                new SharePushRequest(RootId: "outbound", RelativePath: "Documents/Quarterly_Report.pdf", DeviceId: "pixel-8"));
            var okResult = Assert.IsType<OkObjectResult>(pushAction);
            var payload = Assert.IsType<SharePushPayloadDto>(okResult.Value);

            Assert.Equal("file", payload.Kind);
            Assert.Equal("Quarterly_Report.pdf", payload.FileName);
            Assert.Equal(expectedSha, payload.Sha256);
            Assert.Single(emitted);
            Assert.Equal("GROUP", emitted[0].Target);

            // Push from custom destination folder
            var customAction = await controller.CreateSharePush(
                new SharePushRequest(Kind: "file", RootId: customDest.Id, RelativePath: "notes.txt"));
            var customOk = Assert.IsType<OkObjectResult>(customAction);
            var customPayload = Assert.IsType<SharePushPayloadDto>(customOk.Value);
            Assert.Equal("notes.txt", customPayload.FileName);
        }

        [Fact]
        public async Task PushFile_ByRootIdAndRelativePath_RejectsTraversalUnknownRootAndBlockedExtension()
        {
            var blockedPath = Path.Combine(_outboundDir, "evil.exe");
            await File.WriteAllTextAsync(blockedPath, "blocked");

            var sharePush = new SharePushService(_transferService, NullLogger<SharePushService>.Instance);
            var controller = CreateController(sharePush, IPAddress.Loopback);

            var traversal = await controller.CreateSharePush(
                new SharePushRequest(Kind: "file", RootId: "outbound", RelativePath: "../local_files/report.pdf"));
            var traversalBadReq = Assert.IsType<BadRequestObjectResult>(traversal);
            Assert.Contains("PATH_TRAVERSAL", traversalBadReq.Value!.ToString());

            var unknownRoot = await controller.CreateSharePush(
                new SharePushRequest(Kind: "file", RootId: "does-not-exist", RelativePath: "report.pdf"));
            var unknownBadReq = Assert.IsType<BadRequestObjectResult>(unknownRoot);
            Assert.Contains("INVALID_ROOT", unknownBadReq.Value!.ToString());

            var blockedExt = await controller.CreateSharePush(
                new SharePushRequest(Kind: "file", RootId: "outbound", RelativePath: "evil.exe"));
            var blockedBadReq = Assert.IsType<BadRequestObjectResult>(blockedExt);
            Assert.Contains("BLOCKED_EXTENSION", blockedBadReq.Value!.ToString());
        }
    }
}
