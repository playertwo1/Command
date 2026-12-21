using System;
using System.IO;
using System.Text;
using System.Threading.Tasks;
using Command.Services;
using Microsoft.Extensions.Logging.Abstractions;
using Moq;
using Xunit;

namespace Command.Tests
{
    public class DestinationFolderTests : IDisposable
    {
        private readonly string _base = Path.Combine(Path.GetTempPath(), "CommandTests_Dest_" + Guid.NewGuid().ToString("N"));
        private readonly string _series;
        private readonly DestinationFolderStore _store = new(":memory:");
        private readonly TransferService _service;
        private readonly DestinationFolder _dest;

        public DestinationFolderTests()
        {
            _series = Path.Combine(_base, "Series");
            Directory.CreateDirectory(_series);
            Directory.CreateDirectory(Path.Combine(_base, "inbound"));
            Directory.CreateDirectory(Path.Combine(_base, "outbound"));
            var jobs = new Mock<IJobHistoryService>();
            bool isNew = true;
            jobs.Setup(j => j.GetOrCreateJob(It.IsAny<string>(), It.IsAny<string>(), It.IsAny<string>(), It.IsAny<string>(), out isNew))
                .Returns(new Models.CommandJob { Id = "j", Status = "running" });
            _service = new TransferService(jobs.Object, NullLogger<TransferService>.Instance,
                Path.Combine(_base, "inbound"), Path.Combine(_base, "outbound"), _store);
            _dest = _store.Add("Séries", "tv", _series);
        }

        public void Dispose() { try { Directory.Delete(_base, true); } catch (IOException) { } catch (UnauthorizedAccessException) { } }

        private static MemoryStream Bytes(string s) => new(Encoding.UTF8.GetBytes(s));

        [Fact]
        public async Task Upload_GoesToTheChosenFolder()
        {
            var r = await _service.UploadFileAsync(_dest.Id, "ep1.mkv", Bytes("a"), null, "dev");
            Assert.True(r.Success);
            Assert.True(File.Exists(Path.Combine(_series, "ep1.mkv")));
            Assert.False(File.Exists(Path.Combine(_base, "inbound", "ep1.mkv")));
        }

        [Fact]
        public async Task Upload_UnknownDestination_IsRejected()
        {
            var r = await _service.UploadFileAsync("nao-existe", "x.txt", Bytes("a"), null, "dev");
            Assert.False(r.Success);
            Assert.Equal("INVALID_ROOT", r.ErrorCode);
        }

        [Fact]
        public async Task Upload_FolderRemovedFromStore_IsRejected()
        {
            _store.Remove(_dest.Id);
            var r = await _service.UploadFileAsync(_dest.Id, "x.txt", Bytes("a"), null, "dev");
            Assert.Equal("INVALID_ROOT", r.ErrorCode);
        }

        [Fact]
        public async Task Upload_PathTraversalInFileName_IsRejected()
        {
            var r = await _service.UploadFileAsync(_dest.Id, "../../evil.txt", Bytes("a"), null, "dev");
            Assert.False(r.Success);
            Assert.False(File.Exists(Path.Combine(_base, "evil.txt")));
        }

        [Fact]
        public async Task Upload_Conflict_RejectsKeepsBothOrReplaces()
        {
            File.WriteAllText(Path.Combine(_series, "a.pdf"), "old");

            var none = await _service.UploadFileAsync(_dest.Id, "a.pdf", Bytes("new"), null, "dev");
            Assert.Equal("FILE_ALREADY_EXISTS", none.ErrorCode);

            var both = await _service.UploadFileAsync(_dest.Id, "a.pdf", Bytes("new"), null, "dev", null, "keepBoth");
            Assert.True(both.Success);
            Assert.Equal("a (1).pdf", both.Item!.Name);
            Assert.Equal("old", File.ReadAllText(Path.Combine(_series, "a.pdf")));

            var rep = await _service.UploadFileAsync(_dest.Id, "a.pdf", Bytes("new"), null, "dev", null, "replace");
            Assert.True(rep.Success);
            Assert.Equal("new", File.ReadAllText(Path.Combine(_series, "a.pdf")));
        }

        [Fact]
        public async Task ChunkUpload_GoesToTheChosenFolder()
        {
            var r = await _service.UploadChunkAsync("up1", _dest.Id, "f.pdf", 0, 3, true, Bytes("abc"), null, "dev");
            Assert.True(r.Success && r.IsComplete);
            Assert.True(File.Exists(Path.Combine(_series, "f.pdf")));
        }

        [Fact]
        public void CleanOrphanedParts_PreservesUntrackedFilesInUserFolders()
        {
            var part = Path.Combine(_series, "x.mkv.up1.part");
            var tmp = Path.Combine(_series, "meu.tmp");
            File.WriteAllText(part, "p"); File.WriteAllText(tmp, "t");
            _service.CleanOrphanedParts(TimeSpan.FromSeconds(-1));
            Assert.True(File.Exists(part));
            Assert.True(File.Exists(tmp));
        }

        [Fact]
        public void Store_RejectsSystemFolders()
        {
            Assert.Throws<ArgumentException>(() => _store.Add("x", "i", Path.GetPathRoot(_base)!));
            Assert.Throws<ArgumentException>(() => _store.Add("x", "i", Environment.GetFolderPath(Environment.SpecialFolder.Windows)));
            Assert.Throws<ArgumentException>(() => _store.Add("x", "i", Environment.GetFolderPath(Environment.SpecialFolder.ProgramFiles)));
        }

        [Fact]
        public void Store_Persists_AndNeverNeedsToExposePath()
        {
            var file = Path.Combine(_base, "dest.json");
            var a = new DestinationFolderStore(file);
            var item = a.Add("PDFs", "doc", _series);
            Assert.Equal(item.Id, new DestinationFolderStore(file).List()[0].Id);
        }

        [Fact]
        public void Store_CorruptedStorageFile_FallsBackToEmptyList()
        {
            var file = Path.Combine(_base, "corrupt.json");
            File.WriteAllText(file, "{ not valid json");

            var store = new DestinationFolderStore(file);

            Assert.Empty(store.List());
        }

        [Fact]
        public void Browse_ConfiguredDestination_ListsNestedAndSkipsTempFiles()
        {
            var nested = Path.Combine(_series, "Temporada (1)");
            Directory.CreateDirectory(nested);
            Directory.CreateDirectory(Path.Combine(_series, ".hidden"));
            File.WriteAllText(Path.Combine(_series, "Resumo.pdf"), "root pdf");
            File.WriteAllText(Path.Combine(_series, "partial.tmp"), "temp");
            File.WriteAllText(Path.Combine(nested, "Episódio (1).txt"), "conteudo");

            var root = _service.BrowseDirectory(_dest.Id, null, "dev");
            Assert.True(root.Success, root.ErrorMessage);
            Assert.Equal(_dest.Id, root.RootId);
            Assert.Equal(2, root.Items.Count);
            Assert.Equal("Temporada (1)", root.Items[0].Name);
            Assert.True(root.Items[0].IsDirectory);
            Assert.Equal("Resumo.pdf", root.Items[1].Name);
            Assert.False(root.Items[1].IsDirectory);

            var sub = _service.BrowseDirectory(_dest.Id, "Temporada (1)", "dev");
            Assert.True(sub.Success, sub.ErrorMessage);
            Assert.Equal("Temporada (1)", sub.CurrentPath);
            Assert.Single(sub.Items);
            Assert.Equal("Episódio (1).txt", sub.Items[0].Name);
            Assert.Equal("Temporada (1)/Episódio (1).txt", sub.Items[0].RelativePath);
        }

        [Fact]
        public async Task Download_ConfiguredDestinationAndInbound_SucceedsWithLocalizedAndParenthesizedNames()
        {
            var nested = Path.Combine(_series, "Ação (2026)");
            Directory.CreateDirectory(nested);
            File.WriteAllText(Path.Combine(nested, "Relatório (1).pdf"), "pdf-bytes");
            File.WriteAllText(Path.Combine(_base, "inbound", "nota (cópia).txt"), "inbound-bytes");

            var destDownload = await _service.GetFileForDownloadAsync(_dest.Id, "Ação (2026)/Relatório (1).pdf", "dev");
            Assert.True(destDownload.Success, destDownload.ErrorMessage);
            Assert.Equal("Relatório (1).pdf", destDownload.FileName);
            Assert.NotEmpty(destDownload.Sha256);
            using (var reader = new StreamReader(destDownload.Stream!))
            {
                Assert.Equal("pdf-bytes", await reader.ReadToEndAsync());
            }

            var inboundDownload = await _service.GetFileForDownloadAsync("inbound", "nota (cópia).txt", "dev");
            Assert.True(inboundDownload.Success, inboundDownload.ErrorMessage);
            Assert.Equal("nota (cópia).txt", inboundDownload.FileName);
            using (var reader = new StreamReader(inboundDownload.Stream!))
            {
                Assert.Equal("inbound-bytes", await reader.ReadToEndAsync());
            }
        }

        [Fact]
        public async Task Upload_LocalizedAndParenthesizedFilename_SucceedsInConfiguredDestination()
        {
            var r = await _service.UploadFileAsync(_dest.Id, "Relatório (1).pdf", Bytes("ok"), null, "dev");
            Assert.True(r.Success, r.ErrorMessage);
            Assert.Equal("Relatório (1).pdf", r.Item!.Name);
            Assert.True(File.Exists(Path.Combine(_series, "Relatório (1).pdf")));
        }

        [Fact]
        public async Task Upload_ToOutbound_RemainsDisallowed()
        {
            var r = await _service.UploadFileAsync("outbound", "blocked.txt", Bytes("no"), null, "dev");
            Assert.False(r.Success);
            Assert.Equal("INVALID_ROOT", r.ErrorCode);
        }

        [Fact]
        public async Task BrowseAndDownload_RemovedOrUnknownDestination_ReturnsInvalidRoot()
        {
            Assert.Equal("INVALID_ROOT", _service.BrowseDirectory("unknown-root", null, "dev").ErrorCode);
            Assert.Equal("INVALID_ROOT", (await _service.GetFileForDownloadAsync("unknown-root", "a.txt", "dev")).ErrorCode);

            _store.Remove(_dest.Id);
            Assert.Equal("INVALID_ROOT", _service.BrowseDirectory(_dest.Id, null, "dev").ErrorCode);
            Assert.Equal("INVALID_ROOT", (await _service.GetFileForDownloadAsync(_dest.Id, "a.txt", "dev")).ErrorCode);
        }

        [Theory]
        [InlineData("../outside.txt", "PATH_TRAVERSAL")]
        [InlineData("sub/../../outside.txt", "PATH_TRAVERSAL")]
        [InlineData("C:\\Windows\\win.ini", "PATH_TRAVERSAL")]
        [InlineData("payload.exe", "BLOCKED_EXTENSION")]
        [InlineData("sub/script.ps1", "BLOCKED_EXTENSION")]
        [InlineData("CON.txt", "RESERVED_FILENAME")]
        [InlineData("sub/NUL.pdf", "RESERVED_FILENAME")]
        [InlineData("bad\u0001name.txt", "INVALID_FILENAME_PATTERN")]
        [InlineData("sub/bad\u0001name.txt", "INVALID_PATH_PATTERN")]
        public async Task Download_ConfiguredDestination_RejectsSecurityViolations(string path, string expectedError)
        {
            var r = await _service.GetFileForDownloadAsync(_dest.Id, path, "dev");
            Assert.False(r.Success);
            Assert.Equal(expectedError, r.ErrorCode);
        }

        [Fact]
        public async Task BrowseAndDownload_ConfiguredDestination_RejectsSymlinks()
        {
            var outsideDir = Path.Combine(_base, "outside");
            Directory.CreateDirectory(outsideDir);
            var outsideFile = Path.Combine(outsideDir, "secret.txt");
            File.WriteAllText(outsideFile, "secret");

            var fileLink = Path.Combine(_series, "linked.txt");
            var dirLink = Path.Combine(_series, "linked_dir");

            bool createdLinks;
            try
            {
                File.CreateSymbolicLink(fileLink, outsideFile);
                Directory.CreateSymbolicLink(dirLink, outsideDir);
                createdLinks = true;
            }
            catch (UnauthorizedAccessException)
            {
                createdLinks = false;
            }
            catch (IOException)
            {
                createdLinks = false;
            }

            if (!createdLinks) return;

            var browseRoot = _service.BrowseDirectory(_dest.Id, null, "dev");
            Assert.True(browseRoot.Success);
            Assert.DoesNotContain(browseRoot.Items, i => i.Name == "linked.txt" || i.Name == "linked_dir");

            var browseLinkDir = _service.BrowseDirectory(_dest.Id, "linked_dir", "dev");
            Assert.False(browseLinkDir.Success);
            Assert.Equal("ACCESS_DENIED", browseLinkDir.ErrorCode);

            var downloadLinkFile = await _service.GetFileForDownloadAsync(_dest.Id, "linked.txt", "dev");
            Assert.False(downloadLinkFile.Success);
            Assert.Equal("ACCESS_DENIED", downloadLinkFile.ErrorCode);

            var downloadThroughLinkDir = await _service.GetFileForDownloadAsync(_dest.Id, "linked_dir/secret.txt", "dev");
            Assert.False(downloadThroughLinkDir.Success);
            Assert.Equal("ACCESS_DENIED", downloadThroughLinkDir.ErrorCode);
        }
    }
}
