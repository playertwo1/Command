using System;
using System.Collections.Generic;
using System.IO;
using System.Linq;
using System.Net;
using System.Net.Http;
using System.Security.Claims;
using System.Security.Cryptography;
using System.Text;
using System.Text.Json;
using System.Threading;
using System.Threading.Tasks;
using Command.Controllers;
using Command.Hubs;
using Command.Lib;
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

            // Deferred revocation: same device can retry up to MaxPushTokenAttempts within TTL
            var retryAttempt = await controller.DownloadPushedFile(payload.Token!);
            var retryFileResult = Assert.IsType<FileStreamResult>(retryAttempt);
            await retryFileResult.FileStream.DisposeAsync();

            // Acknowledging the push immediately revokes the token
            var ackResult = controller.AcknowledgeSharePush(payload.PushId);
            Assert.IsType<NoContentResult>(ackResult);

            var afterAckAttempt = await controller.DownloadPushedFile(payload.Token!);
            Assert.IsType<NotFoundObjectResult>(afterAckAttempt);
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

        [Fact]
        public async Task PushBatch_ThreeValidFiles_EmitsSingleFileBatchEvent_WithPerFileSingleUseTokens()
        {
            var paths = new List<string>();
            var contents = new List<byte[]>();
            for (int i = 1; i <= 3; i++)
            {
                var p = Path.Combine(_filesDir, $"photo_{i}.jpg");
                var bytes = Encoding.UTF8.GetBytes($"JPEG-content-{i}");
                await File.WriteAllBytesAsync(p, bytes);
                paths.Add(p);
                contents.Add(bytes);
            }

            var (hubContext, emitted) = CreateMockHubContext();
            var sharePush = new SharePushService(_transferService, NullLogger<SharePushService>.Instance, hubContext.Object);
            var controller = CreateController(sharePush, IPAddress.Loopback);

            var action = await controller.CreateSharePushBatch(new SharePushBatchRequest(FilePaths: paths));
            var ok = Assert.IsType<OkObjectResult>(action);
            var batchResult = Assert.IsType<SharePushBatchResult>(ok.Value);

            Assert.True(batchResult.Success);
            Assert.Empty(batchResult.Errors);
            Assert.NotNull(batchResult.Payload);
            Assert.Equal("file_batch", batchResult.Payload!.Kind);
            Assert.NotNull(batchResult.Payload.Files);
            Assert.Equal(3, batchResult.Payload.Files!.Count);
            Assert.Equal(contents.Sum(c => (long)c.Length), batchResult.Payload.SizeBytes);
            Assert.Single(emitted);
            Assert.Equal("ReceiveSharePush", emitted[0].Method);

            for (int i = 0; i < 3; i++)
            {
                var item = batchResult.Payload.Files[i];
                Assert.Equal($"photo_{i + 1}.jpg", item.FileName);
                Assert.Equal(ComputeSha256(contents[i]), item.Sha256);

                var dl = await controller.DownloadPushedFile(item.Token);
                var fileResult = Assert.IsType<FileStreamResult>(dl);
                await fileResult.FileStream.DisposeAsync();
            }

            // Acknowledging the batch revokes all tokens and clears the pending entry
            Assert.IsType<NoContentResult>(controller.AcknowledgeSharePush(batchResult.Payload.PushId));
            Assert.Empty(sharePush.GetPendingPushesForDevice("phone-1"));
            foreach (var item in batchResult.Payload.Files)
            {
                Assert.IsType<NotFoundObjectResult>(await controller.DownloadPushedFile(item.Token));
            }
        }

        [Fact]
        public async Task PushBatch_SingleValidFile_EmitsBackwardCompatibleFileKind()
        {
            var filePath = Path.Combine(_filesDir, "single.pdf");
            await File.WriteAllTextAsync(filePath, "single file content");

            var (hubContext, emitted) = CreateMockHubContext();
            var sharePush = new SharePushService(_transferService, NullLogger<SharePushService>.Instance, hubContext.Object);
            var controller = CreateController(sharePush, IPAddress.Loopback);

            var action = await controller.CreateSharePushBatch(new SharePushBatchRequest(FilePaths: new[] { filePath }));
            var ok = Assert.IsType<OkObjectResult>(action);
            var result = Assert.IsType<SharePushBatchResult>(ok.Value);

            Assert.True(result.Success);
            Assert.NotNull(result.Payload);
            Assert.Equal("file", result.Payload!.Kind);
            Assert.Equal("single.pdf", result.Payload.FileName);
            Assert.Null(result.Payload.Files);
            Assert.Single(emitted);
        }

        [Fact]
        public async Task PushBatch_MixedValidAndInvalidItems_PushesValidFilesAndReportsPerFileErrors()
        {
            var valid1 = Path.Combine(_filesDir, "doc1.txt");
            var valid2 = Path.Combine(_filesDir, "doc2.txt");
            var blocked = Path.Combine(_filesDir, "script.bat");
            var folder = Path.Combine(_filesDir, "subfolder");
            await File.WriteAllTextAsync(valid1, "hello 1");
            await File.WriteAllTextAsync(valid2, "hello 2");
            await File.WriteAllTextAsync(blocked, "echo blocked");
            Directory.CreateDirectory(folder);

            var (hubContext, emitted) = CreateMockHubContext();
            var sharePush = new SharePushService(_transferService, NullLogger<SharePushService>.Instance, hubContext.Object);
            var controller = CreateController(sharePush, IPAddress.Loopback);

            var action = await controller.CreateSharePushBatch(new SharePushBatchRequest(
                FilePaths: new[] { valid1, blocked, folder, valid2 }));
            var ok = Assert.IsType<OkObjectResult>(action);
            var result = Assert.IsType<SharePushBatchResult>(ok.Value);

            Assert.True(result.Success);
            Assert.Equal("file_batch", result.Payload!.Kind);
            Assert.Equal(2, result.Payload.Files!.Count);
            Assert.Equal(2, result.Errors.Count);
            Assert.Contains(result.Errors, e => e.FilePath == blocked && e.ErrorCode == "BLOCKED_EXTENSION");
            Assert.Contains(result.Errors, e => e.FilePath == folder && e.ErrorCode == "INVALID_PATH");
            Assert.Single(emitted);
        }

        [Fact]
        public async Task PushBatch_ExceedingMaxBatchFiles_IsRejectedWithBatchLimitExceeded()
        {
            var tooMany = Enumerable.Range(1, SharePushService.MaxBatchFiles + 1)
                .Select(i => Path.Combine(_filesDir, $"f{i}.txt"))
                .ToList();

            var sharePush = new SharePushService(_transferService, NullLogger<SharePushService>.Instance);
            var controller = CreateController(sharePush, IPAddress.Loopback);

            var action = await controller.CreateSharePushBatch(new SharePushBatchRequest(FilePaths: tooMany));
            var badReq = Assert.IsType<BadRequestObjectResult>(action);
            Assert.Contains("BATCH_LIMIT_EXCEEDED", badReq.Value!.ToString());
        }

        [Fact]
        public async Task CreateSharePushBatch_RejectsNonLoopbackCallers()
        {
            var sharePush = new SharePushService(_transferService, NullLogger<SharePushService>.Instance);
            var remoteController = CreateController(sharePush, IPAddress.Parse("192.168.1.99"));

            var result = await remoteController.CreateSharePushBatch(
                new SharePushBatchRequest(FilePaths: new[] { Path.Combine(_filesDir, "a.txt") }));
            var forbidden = Assert.IsType<ObjectResult>(result);
            Assert.Equal(StatusCodes.Status403Forbidden, forbidden.StatusCode);

            // Requests arriving via ADB reverse on dedicated USB port 4789 must also be rejected even on loopback.
            var usbController = CreateController(sharePush, IPAddress.Loopback);
            usbController.HttpContext.Connection.LocalPort = PairingInfo.UsbControlPort;
            usbController.HttpContext.Request.Host = new HostString("127.0.0.1", PairingInfo.UsbControlPort);
            var usbResult = await usbController.CreateSharePushBatch(
                new SharePushBatchRequest(FilePaths: new[] { Path.Combine(_filesDir, "a.txt") }));
            var usbForbidden = Assert.IsType<ObjectResult>(usbResult);
            Assert.Equal(StatusCodes.Status403Forbidden, usbForbidden.StatusCode);
        }

        [Fact]
        public async Task DeckHub_OnConnectedAsync_ReplaysFileBatchOnce_AndClearsOnAcknowledge()
        {
            var f1 = Path.Combine(_filesDir, "b1.txt");
            var f2 = Path.Combine(_filesDir, "b2.txt");
            await File.WriteAllTextAsync(f1, "batch one");
            await File.WriteAllTextAsync(f2, "batch two");

            var sharePush = new SharePushService(_transferService, NullLogger<SharePushService>.Instance);
            var pushed = await sharePush.PushFilesAsync(new[] { f1, f2 }, targetDeviceId: "pixel-9");
            Assert.True(pushed.Success);
            Assert.Equal("file_batch", pushed.Payload!.Kind);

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

            var clients = new Mock<IHubCallerClients>();
            clients.Setup(c => c.Caller).Returns(callerProxy.Object);
            var groups = new Mock<IGroupManager>();
            groups.Setup(g => g.AddToGroupAsync(It.IsAny<string>(), It.IsAny<string>(), It.IsAny<CancellationToken>()))
                .Returns(Task.CompletedTask);

            var services = new Mock<IServiceProvider>();
            services.Setup(s => s.GetService(typeof(ISharePushService))).Returns(sharePush);

            var hubContext = new Mock<HubCallerContext>();
            hubContext.Setup(c => c.ConnectionId).Returns("conn-batch-1");
            hubContext.Setup(c => c.User).Returns(new ClaimsPrincipal(new ClaimsIdentity(new[]
            {
                new Claim("device_id", "pixel-9")
            }, "PairedDevice")));
            hubContext.Setup(c => c.Items).Returns(new Dictionary<object, object?>());

            var hub = new DeckHub(services.Object, NullLogger<DeckHub>.Instance)
            {
                Clients = clients.Object,
                Groups = groups.Object,
                Context = hubContext.Object
            };

            await hub.OnConnectedAsync();
            Assert.Single(replayed);
            Assert.Equal("file_batch", replayed[0].Kind);
            Assert.Equal(2, replayed[0].Files!.Count);

            Assert.True(await hub.AcknowledgeSharePush(pushed.Payload.PushId));
            replayed.Clear();

            await hub.OnConnectedAsync();
            Assert.Empty(replayed);
        }

        private sealed class FakeSendToShortcutStore : ISendToShortcutStore
        {
            public Dictionary<string, (string Target, string Args)> Links { get; } = new(StringComparer.OrdinalIgnoreCase);

            public bool Exists(string shortcutPath) => Links.ContainsKey(shortcutPath);

            public string? ReadTargetPath(string shortcutPath) =>
                Links.TryGetValue(shortcutPath, out var entry) ? entry.Target : null;

            public void CreateOrUpdate(
                string shortcutPath,
                string targetPath,
                string arguments,
                string workingDirectory,
                string description,
                string iconLocation)
            {
                Links[shortcutPath] = (targetPath, arguments);
            }

            public void Delete(string shortcutPath) => Links.Remove(shortcutPath);
        }

        [Fact]
        public void SendToShortcutManager_CreatesChecksAndRemovesOnlyIfOurs()
        {
            var store = new FakeSendToShortcutStore();
            var shortcutPath = Path.Combine(_testBaseDir, "SendTo", "Command.lnk");
            var ourExe = Path.Combine(_testBaseDir, "AppA", "Command.exe");
            var otherExe = Path.Combine(_testBaseDir, "AppB", "Command.exe");

            Assert.False(SendToShortcutManager.IsEnabled(shortcutPath, ourExe, store));

            Assert.True(SendToShortcutManager.SetEnabled(true, shortcutPath, ourExe, store));
            Assert.True(SendToShortcutManager.IsEnabled(shortcutPath, ourExe, store));
            Assert.Equal(SendToShortcutManager.SendFilesArgument, store.Links[shortcutPath].Args);

            // Different installation must NOT remove our shortcut
            SendToShortcutManager.RemoveIfOurs(shortcutPath, otherExe, store);
            Assert.True(store.Exists(shortcutPath));

            // Our installation removes it cleanly
            SendToShortcutManager.RemoveIfOurs(shortcutPath, ourExe, store);
            Assert.False(store.Exists(shortcutPath));
        }

        private sealed class StubHttpMessageHandler : HttpMessageHandler
        {
            private readonly Func<HttpRequestMessage, CancellationToken, Task<HttpResponseMessage>> _handler;

            public StubHttpMessageHandler(Func<HttpRequestMessage, CancellationToken, Task<HttpResponseMessage>> handler)
            {
                _handler = handler;
            }

            protected override Task<HttpResponseMessage> SendAsync(HttpRequestMessage request, CancellationToken cancellationToken) =>
                _handler(request, cancellationToken);
        }

        [Fact]
        public async Task SendFilesCliHandler_PostsBatchToLoopbackWithApiKey_AndHandlesUnreachableServer()
        {
            HttpRequestMessage? capturedReq = null;
            string? capturedBody = null;

            using var okHandler = new StubHttpMessageHandler(async (req, ct) =>
            {
                capturedReq = req;
                capturedBody = await req.Content!.ReadAsStringAsync(ct);
                var payload = new SharePushBatchResult
                {
                    Success = true,
                    Payload = new SharePushPayloadDto
                    {
                        PushId = "p-cli-1",
                        Kind = "file_batch",
                        Files = new List<SharePushFileItemDto>
                        {
                            new() { FileName = "a.jpg", SizeBytes = 10, Sha256 = "aa", Token = "t1" },
                            new() { FileName = "b.jpg", SizeBytes = 20, Sha256 = "bb", Token = "t2" },
                        }
                    }
                };
                return new HttpResponseMessage(HttpStatusCode.OK)
                {
                    Content = new StringContent(JsonSerializer.Serialize(payload), Encoding.UTF8, "application/json")
                };
            });

            using var okClient = new HttpClient(okHandler);
            var notifications = new List<(string Message, bool IsError)>();
            int exitCode = await SendFilesCliHandler.RunAsync(
                new[] { "--send-files", @"C:\Photos\a.jpg", @"C:\Photos\b.jpg" },
                okClient,
                () => "test-local-api-key",
                (msg, isErr) => notifications.Add((msg, isErr)));

            Assert.Equal(0, exitCode);
            Assert.NotNull(capturedReq);
            Assert.Equal(HttpMethod.Post, capturedReq!.Method);
            Assert.Equal("/api/transfers/push/batch", capturedReq.RequestUri!.AbsolutePath);
            Assert.Equal("127.0.0.1", capturedReq.RequestUri.Host);
            Assert.Equal("test-local-api-key", capturedReq.Headers.GetValues("X-API-KEY").Single());
            Assert.Contains("a.jpg", capturedBody!);
            Assert.Contains("b.jpg", capturedBody!);
            Assert.Empty(notifications);

            // Unreachable server reports clear prompt and exits non-zero
            using var failHandler = new StubHttpMessageHandler((_, _) => throw new HttpRequestException("Connection refused"));
            using var failClient = new HttpClient(failHandler);
            int failCode = await SendFilesCliHandler.RunAsync(
                new[] { "--send-files", @"C:\Photos\a.jpg" },
                failClient,
                () => "test-local-api-key",
                (msg, isErr) => notifications.Add((msg, isErr)));

            Assert.Equal(1, failCode);
            Assert.Single(notifications);
            Assert.True(notifications[0].IsError);
            Assert.Contains("Command", notifications[0].Message);
        }

        [Fact]
        public async Task PushToken_BindsToDevice_AndEnforcesRetryCap()
        {
            var filePath = Path.Combine(_filesDir, "resumable.pdf");
            await File.WriteAllBytesAsync(filePath, Encoding.UTF8.GetBytes("resumable-content"));

            var (hubContext, _) = CreateMockHubContext();
            var sharePush = new SharePushService(_transferService, NullLogger<SharePushService>.Instance, hubContext.Object);
            var push = await sharePush.PushFileAsync(filePath, targetDeviceId: "phone-1");
            Assert.True(push.Success);
            var token = push.Payload!.Token!;

            // First download binds token to phone-1
            var attempt1 = await _transferService.ConsumePushedFileAsync(token, "phone-1");
            Assert.True(attempt1.Success);
            await attempt1.Stream!.DisposeAsync();

            // Another device is rejected with ACCESS_DENIED
            var wrongDevice = await _transferService.ConsumePushedFileAsync(token, "phone-2");
            Assert.False(wrongDevice.Success);
            Assert.Equal("ACCESS_DENIED", wrongDevice.ErrorCode);

            // Same device can retry up to MaxPushTokenAttempts (3 total)
            for (int i = 2; i <= TransferService.MaxPushTokenAttempts; i++)
            {
                var retry = await _transferService.ConsumePushedFileAsync(token, "phone-1");
                Assert.True(retry.Success);
                await retry.Stream!.DisposeAsync();
            }

            // Attempt 4 exceeds retry cap and revokes token
            var exceeded = await _transferService.ConsumePushedFileAsync(token, "phone-1");
            Assert.False(exceeded.Success);
            Assert.Equal("TOKEN_EXPIRED", exceeded.ErrorCode);
        }

        [Fact]
        public async Task PushFilesAsync_BoundedConcurrency_PreservesInputOrderForFilesAndErrors()
        {
            var valid1 = Path.Combine(_filesDir, "01_first.txt");
            var missing = Path.Combine(_filesDir, "02_missing.txt");
            var valid2 = Path.Combine(_filesDir, "03_second.txt");
            var blocked = Path.Combine(_filesDir, "04_blocked.exe");
            var valid3 = Path.Combine(_filesDir, "05_third.txt");

            await File.WriteAllTextAsync(valid1, "one");
            await File.WriteAllTextAsync(valid2, "two");
            await File.WriteAllTextAsync(blocked, "exe");
            await File.WriteAllTextAsync(valid3, "three");

            var (hubContext, _) = CreateMockHubContext();
            var sharePush = new SharePushService(_transferService, NullLogger<SharePushService>.Instance, hubContext.Object);
            sharePush.MaxRegistrationConcurrency = 3;

            var result = await sharePush.PushFilesAsync(new[] { valid1, missing, valid2, blocked, valid3 });
            Assert.True(result.Success);
            Assert.Equal("file_batch", result.Payload!.Kind);
            Assert.Equal(new[] { "01_first.txt", "03_second.txt", "05_third.txt" },
                result.Payload.Files!.Select(f => f.FileName).ToArray());
            Assert.Equal(new[] { missing, blocked },
                result.Errors.Select(e => e.FilePath).ToArray());
        }

        [Fact]
        public async Task SendFilesCliHandler_PublicRunAsync_AwaitsLoopbackRequestBeforeDisposingClient()
        {
            using var listener = new System.Net.Sockets.TcpListener(IPAddress.Loopback, 0);
            listener.Start();
            int port = ((IPEndPoint)listener.LocalEndpoint).Port;

            var serverTask = Task.Run(async () =>
            {
                using var tcpClient = await listener.AcceptTcpClientAsync();
                using var stream = tcpClient.GetStream();
                var buffer = new byte[4096];
                _ = await stream.ReadAsync(buffer);

                var json = JsonSerializer.Serialize(new SharePushBatchResult
                {
                    Success = true,
                    Payload = new SharePushPayloadDto
                    {
                        PushId = "p-loopback-1",
                        Kind = "file",
                        FileName = "sample.txt"
                    }
                });
                var bodyBytes = Encoding.UTF8.GetBytes(json);
                var responseHeader =
                    "HTTP/1.1 200 OK\r\n" +
                    "Content-Type: application/json\r\n" +
                    $"Content-Length: {bodyBytes.Length}\r\n" +
                    "Connection: close\r\n\r\n";
                var headerBytes = Encoding.ASCII.GetBytes(responseHeader);
                await stream.WriteAsync(headerBytes);
                await stream.WriteAsync(bodyBytes);
                await stream.FlushAsync();
            });

            int exitCode = await SendFilesCliHandler.RunAsync(
                new[] { "--send-files", "--server", $"http://127.0.0.1:{port}/", "sample.txt" });

            await serverTask;
            Assert.Equal(0, exitCode);
        }
    }
}
