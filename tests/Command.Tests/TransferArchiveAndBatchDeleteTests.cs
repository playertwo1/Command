using System;
using System.Collections.Generic;
using System.IO;
using System.IO.Compression;
using System.Threading.Tasks;
using Command.Models;
using Command.Services;
using Microsoft.Extensions.Logging.Abstractions;
using Xunit;

namespace Command.Tests
{
    public class TransferArchiveAndBatchDeleteTests : IDisposable
    {
        private readonly string _tempRoot;
        private readonly string _inboundDir;
        private readonly string _outboundDir;
        private readonly TransferService _service;

        public TransferArchiveAndBatchDeleteTests()
        {
            _tempRoot = Path.Combine(Path.GetTempPath(), $"cmd_archive_test_{Guid.NewGuid():N}");
            _inboundDir = Path.Combine(_tempRoot, "inbound");
            _outboundDir = Path.Combine(_tempRoot, "outbound");
            Directory.CreateDirectory(_inboundDir);
            Directory.CreateDirectory(_outboundDir);

            _service = new TransferService(
                new JobHistoryService(
                    NullLogger<JobHistoryService>.Instance,
                    Path.Combine(_tempRoot, "jobs.json")),
                NullLogger<TransferService>.Instance,
                customInboundRoot: _inboundDir,
                customOutboundRoot: _outboundDir);
        }

        public void Dispose()
        {
            try
            {
                if (Directory.Exists(_tempRoot))
                {
                    Directory.Delete(_tempRoot, recursive: true);
                }
            }
            catch (IOException) { }
            catch (UnauthorizedAccessException) { }
        }

        [Fact]
        public async Task PrepareAndWriteArchive_StreamsFolderZipAndSkipsBlockedAndTmpFiles()
        {
            var folder = Path.Combine(_outboundDir, "docs");
            Directory.CreateDirectory(folder);
            await File.WriteAllTextAsync(Path.Combine(folder, "readme.txt"), "hello world");
            await File.WriteAllTextAsync(Path.Combine(folder, "partial.tmp"), "temp");
            await File.WriteAllTextAsync(Path.Combine(folder, "evil.exe"), "blocked");

            var plan = _service.PrepareArchiveDownload("outbound", new[] { "docs" }, "dev-1");
            Assert.True(plan.Success);
            Assert.Equal("docs.zip", plan.ArchiveFileName);
            Assert.Single(plan.Entries);
            Assert.Equal("docs/readme.txt", plan.Entries[0].EntryName);
            Assert.Equal(2, plan.SkippedBlocked);

            using var ms = new MemoryStream();
            await _service.WriteArchiveAsync(plan, ms);
            ms.Position = 0;

            using var zip = new ZipArchive(ms, ZipArchiveMode.Read);
            Assert.Single(zip.Entries);
            var entry = zip.GetEntry("docs/readme.txt");
            Assert.NotNull(entry);
            using var reader = new StreamReader(entry!.Open());
            Assert.Equal("hello world", await reader.ReadToEndAsync());
        }

        [Fact]
        public async Task WriteArchiveAsync_WorksWithAsyncOnlyOutputStream()
        {
            var folder = Path.Combine(_outboundDir, "async-only");
            Directory.CreateDirectory(folder);
            await File.WriteAllTextAsync(Path.Combine(folder, "note.txt"), "spooled zip payload");

            var plan = _service.PrepareArchiveDownload("outbound", new[] { "async-only" }, "dev-1");
            Assert.True(plan.Success);

            using var backing = new MemoryStream();
            using var asyncOnly = new AsyncOnlyWriteStream(backing);

            await _service.WriteArchiveAsync(plan, asyncOnly);
            backing.Position = 0;

            using var zip = new ZipArchive(backing, ZipArchiveMode.Read);
            var entry = zip.GetEntry("async-only/note.txt");
            Assert.NotNull(entry);
            using var reader = new StreamReader(entry!.Open());
            Assert.Equal("spooled zip payload", await reader.ReadToEndAsync());
        }

        private sealed class AsyncOnlyWriteStream : Stream
        {
            private readonly Stream _inner;

            public AsyncOnlyWriteStream(Stream inner)
            {
                _inner = inner;
            }

            public override bool CanRead => false;
            public override bool CanSeek => false;
            public override bool CanWrite => true;
            public override long Length => throw new NotSupportedException();
            public override long Position
            {
                get => throw new NotSupportedException();
                set => throw new NotSupportedException();
            }

            public override void Flush() =>
                throw new InvalidOperationException("Synchronous operations are disallowed. Call FlushAsync instead.");

            public override Task FlushAsync(System.Threading.CancellationToken cancellationToken) =>
                _inner.FlushAsync(cancellationToken);

            public override int Read(byte[] buffer, int offset, int count) => throw new NotSupportedException();
            public override long Seek(long offset, SeekOrigin origin) => throw new NotSupportedException();
            public override void SetLength(long value) => throw new NotSupportedException();

            public override void Write(byte[] buffer, int offset, int count) =>
                throw new InvalidOperationException("Synchronous operations are disallowed. Call WriteAsync instead.");

            public override Task WriteAsync(byte[] buffer, int offset, int count, System.Threading.CancellationToken cancellationToken) =>
                _inner.WriteAsync(buffer, offset, count, cancellationToken);

            public override ValueTask WriteAsync(ReadOnlyMemory<byte> buffer, System.Threading.CancellationToken cancellationToken = default) =>
                _inner.WriteAsync(buffer, cancellationToken);
        }

        [Fact]
        public void PrepareArchiveDownload_RejectsPathTraversal()
        {
            var plan = _service.PrepareArchiveDownload("outbound", new[] { "../inbound/secret.txt" }, "dev-1");
            Assert.False(plan.Success);
            Assert.Equal("PATH_TRAVERSAL", plan.ErrorCode);
        }

        [Fact]
        public void DeleteBatch_RejectsOutboundAndHandlesMissingItems()
        {
            var result = _service.DeleteBatch("outbound", new[] { "missing.txt" }, "dev-1");
            Assert.Equal(1, result.Total);
            Assert.Equal(0, result.Deleted);
            Assert.Equal(1, result.Failed);
        }
    }
}
