using System;
using System.Collections.Generic;
using System.IO;
using System.IO.Compression;
using System.Linq;
using System.Security.Claims;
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
    public sealed class IconPackTests : IDisposable
    {
        private readonly string _tempDir;
        private readonly IconPackService _service;

        // Minimal valid 1x1 PNG header + chunks
        private static readonly byte[] ValidPng =
        {
            0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A,
            0x00, 0x00, 0x00, 0x0D, 0x49, 0x48, 0x44, 0x52,
            0x00, 0x00, 0x00, 0x01, 0x00, 0x00, 0x00, 0x01,
            0x08, 0x06, 0x00, 0x00, 0x00, 0x1F, 0x15, 0xC4,
            0x89, 0x00, 0x00, 0x00, 0x0A, 0x49, 0x44, 0x41,
            0x54, 0x78, 0x9C, 0x63, 0x00, 0x01, 0x00, 0x00,
            0x05, 0x00, 0x01, 0x0D, 0x0A, 0x2D, 0xB4, 0x00,
            0x00, 0x00, 0x00, 0x49, 0x45, 0x4E, 0x44, 0xAE,
            0x42, 0x60, 0x82
        };

        private static readonly byte[] ValidSvg = Encoding.UTF8.GetBytes(
            "<svg xmlns=\"http://www.w3.org/2000/svg\" viewBox=\"0 0 24 24\"><circle cx=\"12\" cy=\"12\" r=\"10\" fill=\"#A78BFA\"/></svg>");

        public IconPackTests()
        {
            _tempDir = Path.Combine(Path.GetTempPath(), "command-iconpacks-test-" + Guid.NewGuid().ToString("N"));
            Directory.CreateDirectory(_tempDir);
            _service = new IconPackService(NullLogger<IconPackService>.Instance, _tempDir);
        }

        public void Dispose()
        {
            if (Directory.Exists(_tempDir))
            {
                try { Directory.Delete(_tempDir, recursive: true); }
                catch (IOException) { }
            }
        }

        [Fact]
        public void ImportElgatoStreamDeckIconPack_ReadsManifestAndIconsJsonMetadata()
        {
            using var zipStream = BuildZip(
                ("Neon.sdIconPack/manifest.json", Encoding.UTF8.GetBytes("""
                    {
                      "Name": "Neon Stream",
                      "Author": "Elgato Artist",
                      "Version": "2.1.0",
                      "Description": "Neon icons for streaming"
                    }
                    """)),
                ("Neon.sdIconPack/icons.json", Encoding.UTF8.GetBytes("""
                    [
                      { "path": "cam_on.png", "name": "Camera Live", "tags": ["webcam", "video", "obs"] },
                      { "path": "lamp.svg", "name": "Studio Light", "tags": ["keylight", "lâmpada"] }
                    ]
                    """)),
                ("Neon.sdIconPack/icons/cam_on.png", ValidPng),
                ("Neon.sdIconPack/icons/lamp.svg", ValidSvg));

            var detail = _service.ImportZipArchive(zipStream, "Neon.streamDeckIconPack");

            Assert.Equal("Neon Stream", detail.Name);
            Assert.Equal("Elgato Artist", detail.Author);
            Assert.Equal("2.1.0", detail.Version);
            Assert.Equal("elgato", detail.SourceFormat);
            Assert.Equal(2, detail.IconCount);

            var byTag = _service.SearchIcons("webcam");
            Assert.Single(byTag.Items);
            Assert.Equal("Camera Live", byTag.Items[0].Name);

            // Diacritic-insensitive search
            var byAccent = _service.SearchIcons("lampada");
            Assert.Single(byAccent.Items);
            Assert.Equal("Studio Light", byAccent.Items[0].Name);
            Assert.Equal("image/svg+xml", byAccent.Items[0].ContentType);

            // Asset can be read back from disk
            Assert.True(_service.TryReadIconAsset(detail.Id, byTag.Items[0].IconId, out var bytes, out var ct));
            Assert.Equal("image/png", ct);
            Assert.Equal(ValidPng, bytes);

            // Reloading from disk preserves persisted packs
            var reloaded = new IconPackService(NullLogger<IconPackService>.Instance, _tempDir);
            Assert.Single(reloaded.ListPacks());
            Assert.Equal("Neon Stream", reloaded.ListPacks()[0].Name);
        }

        [Fact]
        public void ImportGenericZip_UsesFolderNamesAsTagsAndDerivesPackName()
        {
            using var zipStream = BuildZip(
                ("gaming/controller_pro.png", ValidPng),
                ("audio/mic_mute.svg", ValidSvg));

            var detail = _service.ImportZipArchive(zipStream, "My_Custom_Icons.zip");

            Assert.Equal("My Custom Icons", detail.Name);
            Assert.Equal("zip", detail.SourceFormat);
            Assert.Equal(2, detail.IconCount);

            var gamingHits = _service.SearchIcons("gaming");
            Assert.Single(gamingHits.Items);
            Assert.Equal("controller pro", gamingHits.Items[0].Name);
        }

        [Fact]
        public void ImportZip_RejectsPathTraversalEntries()
        {
            using var zipStream = BuildZip(("../evil.png", ValidPng));
            var ex = Assert.Throws<InvalidDataException>(() => _service.ImportZipArchive(zipStream, "bad.zip"));
            Assert.Contains("caminhos inválidos", ex.Message, StringComparison.OrdinalIgnoreCase);
        }

        [Fact]
        public void ImportZip_RejectsOversizedRasterIcon()
        {
            var oversizedPng = new byte[IconPackService.MaxRasterIconBytes + 1024];
            Array.Copy(ValidPng, oversizedPng, ValidPng.Length);

            using var zipStream = BuildZip(("huge.png", oversizedPng));
            var ex = Assert.Throws<InvalidDataException>(() => _service.ImportZipArchive(zipStream, "huge.zip"));
            Assert.Contains("limite", ex.Message, StringComparison.OrdinalIgnoreCase);
        }

        [Theory]
        [InlineData("<svg xmlns=\"http://www.w3.org/2000/svg\"><script>alert(1)</script></svg>")]
        [InlineData("<svg xmlns=\"http://www.w3.org/2000/svg\" onload=\"alert(1)\"><rect width=\"10\" height=\"10\"/></svg>")]
        [InlineData("<svg xmlns=\"http://www.w3.org/2000/svg\"><image href=\"https://evil.example/a.png\"/></svg>")]
        [InlineData("<svg xmlns=\"http://www.w3.org/2000/svg\"><a xlink:href=\"javascript:alert(1)\"><rect width=\"10\" height=\"10\"/></a></svg>")]
        [InlineData("<svg xmlns=\"http://www.w3.org/2000/svg\"><foreignObject><div>hi</div></foreignObject></svg>")]
        public void ImportZip_RejectsUnsafeSvgContent(string unsafeSvg)
        {
            using var zipStream = BuildZip(("bad.svg", Encoding.UTF8.GetBytes(unsafeSvg)));
            Assert.Throws<InvalidDataException>(() => _service.ImportZipArchive(zipStream, "unsafe.zip"));
        }

        [Fact]
        public void PersonalPack_AddsAndDeletesReusableIcons()
        {
            using var ms = new MemoryStream(ValidPng);
            var added = _service.AddPersonalIcon(ms, "my_logo.png", "My Logo", new[] { "brand", "stream" });

            Assert.Equal(IconPackService.PersonalPackId, added.PackId);
            Assert.Equal("My Logo", added.Name);
            Assert.Single(_service.ListPacks());
            Assert.True(_service.ListPacks()[0].IsPersonal);

            Assert.True(_service.DeleteIcon(added.PackId, added.IconId));
            Assert.Empty(_service.SearchIcons("brand").Items);
        }

        [Fact]
        public async Task Controller_ViewerRoleCanReadButGets403OnImportAndDelete()
        {
            using var seedZip = BuildZip(("ok.png", ValidPng));
            var seeded = _service.ImportZipArchive(seedZip, "Seed.zip");

            var hubMock = CreateHubMock(out var broadcasts);
            var controller = CreateController(hubMock.Object, deviceId: "viewer-1", deviceRole: "ViewerOnly");

            // Viewer can list, search, get detail, and fetch icon bytes
            var listResult = Assert.IsType<OkObjectResult>(controller.ListPacks().Result);
            var packs = Assert.IsAssignableFrom<IReadOnlyList<IconPackSummaryDto>>(listResult.Value);
            Assert.Single(packs);

            var searchResult = Assert.IsType<OkObjectResult>(controller.SearchIcons("ok").Result);
            var search = Assert.IsType<IconPackSearchResponse>(searchResult.Value);
            Assert.Single(search.Items);

            // Viewer gets 403 on import
            using var importStream = BuildZip(("new.png", ValidPng));
            controller.ControllerContext.HttpContext.Request.Body = importStream;
            var importRes = await controller.ImportPack(fileName: "new.zip");
            var importObj = Assert.IsType<ObjectResult>(importRes.Result);
            Assert.Equal(StatusCodes.Status403Forbidden, importObj.StatusCode);

            // Viewer gets 403 on personal icon upload
            using var personalStream = new MemoryStream(ValidPng);
            controller.ControllerContext.HttpContext.Request.Body = personalStream;
            var personalRes = await controller.UploadPersonalIcon(fileName: "a.png");
            var personalObj = Assert.IsType<ObjectResult>(personalRes.Result);
            Assert.Equal(StatusCodes.Status403Forbidden, personalObj.StatusCode);

            // Viewer gets 403 on delete
            var deleteRes = await controller.DeletePack(seeded.Id);
            var deleteObj = Assert.IsType<ObjectResult>(deleteRes);
            Assert.Equal(StatusCodes.Status403Forbidden, deleteObj.StatusCode);

            Assert.Empty(broadcasts);
        }

        [Fact]
        public async Task Controller_FullControlImportAndDelete_BroadcastsDeckHubEvent()
        {
            var hubMock = CreateHubMock(out var broadcasts);
            var controller = CreateController(hubMock.Object, deviceId: "phone-1", deviceRole: "FullControl");

            using var importStream = BuildZip(("play.svg", ValidSvg));
            controller.ControllerContext.HttpContext.Request.Body = importStream;
            var importRes = await controller.ImportPack(fileName: "Live.streamDeckIconPack");
            var okImport = Assert.IsType<OkObjectResult>(importRes.Result);
            var imported = Assert.IsType<IconPackDetailDto>(okImport.Value);

            var deleteRes = await controller.DeletePack(imported.Id);
            Assert.IsType<NoContentResult>(deleteRes);

            Assert.Equal(2, broadcasts.Count);
            Assert.All(broadcasts, method => Assert.Equal(DeckHub.IconPacksUpdateEvent, method));
        }

        [Fact]
        public async Task ReadIconAssetAsync_AndControllerGetIconAsset_SupportConcurrentReadsAnd404AfterDelete()
        {
            var entries = Enumerable.Range(0, 24)
                .Select(i => ($"icons/ic_{i:D2}.png", ValidPng))
                .ToArray();
            using var zipStream = BuildZip(entries);
            var detail = _service.ImportZipArchive(zipStream, "Concurrent.zip");

            var hubMock = CreateHubMock(out _);
            var controller = CreateController(hubMock.Object, deviceId: "viewer-1", deviceRole: "ViewerOnly");

            // Concurrent async service reads across all icons succeed with exact bytes
            var readTasks = detail.Icons.Select(icon => _service.ReadIconAssetAsync(detail.Id, icon.IconId)).ToArray();
            var readResults = await Task.WhenAll(readTasks);
            Assert.All(readResults, asset =>
            {
                Assert.NotNull(asset);
                Assert.Equal("image/png", asset!.Value.ContentType);
                Assert.Equal(ValidPng, asset.Value.Bytes);
            });

            // Controller returns FileContentResult with Cache-Control header
            var firstIcon = detail.Icons[0];
            var actionResult = await controller.GetIconAsset(detail.Id, firstIcon.IconId, CancellationToken.None);
            var fileResult = Assert.IsType<FileContentResult>(actionResult);
            Assert.Equal("image/png", fileResult.ContentType);
            Assert.Equal(ValidPng, fileResult.FileContents);
            Assert.Equal("private, max-age=3600", controller.Response.Headers.CacheControl.ToString());

            // Missing icon returns 404
            var missingResult = await controller.GetIconAsset(detail.Id, "does_not_exist", CancellationToken.None);
            Assert.IsType<NotFoundObjectResult>(missingResult);

            // Deleted icon returns 404 and null from ReadIconAssetAsync
            Assert.True(_service.DeleteIcon(detail.Id, firstIcon.IconId));
            Assert.Null(await _service.ReadIconAssetAsync(detail.Id, firstIcon.IconId));
            var deletedResult = await controller.GetIconAsset(detail.Id, firstIcon.IconId, CancellationToken.None);
            Assert.IsType<NotFoundObjectResult>(deletedResult);
        }

        private IconPacksController CreateController(IHubContext<DeckHub> hub, string? deviceId, string? deviceRole)
        {
            var claims = new List<Claim>();
            if (deviceId != null) claims.Add(new Claim("device_id", deviceId));
            if (deviceRole != null) claims.Add(new Claim("device_role", deviceRole));

            var httpContext = new DefaultHttpContext
            {
                User = new ClaimsPrincipal(new ClaimsIdentity(claims, "PairedDevice")),
            };

            return new IconPacksController(_service, hub, NullLogger<IconPacksController>.Instance)
            {
                ControllerContext = new ControllerContext { HttpContext = httpContext },
            };
        }

        private static Mock<IHubContext<DeckHub>> CreateHubMock(out List<string> broadcasts)
        {
            var sent = new List<string>();
            broadcasts = sent;

            var clientProxy = new Mock<IClientProxy>();
            clientProxy
                .Setup(c => c.SendCoreAsync(It.IsAny<string>(), It.IsAny<object?[]>(), It.IsAny<CancellationToken>()))
                .Callback<string, object?[], CancellationToken>((method, _, _) => sent.Add(method))
                .Returns(Task.CompletedTask);

            var clients = new Mock<IHubClients>();
            clients.Setup(c => c.All).Returns(clientProxy.Object);

            var hub = new Mock<IHubContext<DeckHub>>();
            hub.Setup(h => h.Clients).Returns(clients.Object);
            return hub;
        }

        private static MemoryStream BuildZip(params (string Path, byte[] Content)[] files)
        {
            var ms = new MemoryStream();
            using (var zip = new ZipArchive(ms, ZipArchiveMode.Create, leaveOpen: true))
            {
                foreach (var (path, content) in files)
                {
                    var entry = zip.CreateEntry(path);
                    using var s = entry.Open();
                    s.Write(content, 0, content.Length);
                }
            }
            ms.Position = 0;
            return ms;
        }
    }
}
