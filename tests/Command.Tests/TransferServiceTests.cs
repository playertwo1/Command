using System;
using System.Collections.Generic;
using System.Diagnostics;
using System.IO;
using System.Linq;
using System.Security.Cryptography;
using System.Text;
using System.Threading;
using System.Threading.Tasks;
using Command.Controllers;
using Command.Models;
using Command.Services;
using Microsoft.AspNetCore.Http;
using Microsoft.AspNetCore.Mvc;
using Microsoft.Extensions.Logging.Abstractions;
using Xunit;
using Xunit.Abstractions;

namespace Command.Tests
{
    public class TransferServiceTests : IDisposable
    {
        private readonly string _testBaseDir;
        private readonly string _testInbound;
        private readonly string _testOutbound;
        private readonly JobHistoryService _jobHistoryService;
        private readonly TransferService _service;
        private readonly ITestOutputHelper _output;

        public TransferServiceTests(ITestOutputHelper output)
        {
            _output = output;
            _testBaseDir = Path.Combine(Path.GetTempPath(), "CommandTests_" + Guid.NewGuid().ToString("N"));
            _testInbound = Path.Combine(_testBaseDir, "inbound");
            _testOutbound = Path.Combine(_testBaseDir, "outbound");

            Directory.CreateDirectory(_testInbound);
            Directory.CreateDirectory(_testOutbound);

            _jobHistoryService = new JobHistoryService(NullLogger<JobHistoryService>.Instance, Path.Combine(_testBaseDir, "jobs.json"));
            _service = new TransferService(_jobHistoryService, NullLogger<TransferService>.Instance, _testInbound, _testOutbound);
        }

        public void Dispose()
        {
            try
            {
                if (Directory.Exists(_testBaseDir))
                {
                    Directory.Delete(_testBaseDir, recursive: true);
                }
            }
            catch (IOException) { }
            catch (UnauthorizedAccessException) { }
        }

        private static string CalcSha256(byte[] data)
        {
            using var sha = SHA256.Create();
            return BitConverter.ToString(sha.ComputeHash(data)).Replace("-", "").ToLowerInvariant();
        }

        [Fact]
        public async Task StreamingUpload_RestartResumes300MiB_WithBoundedManagedMemory()
        {
            const long length = 300L * 1024 * 1024;
            var sourcePath = Path.Combine(_testBaseDir, "fixture.bin");
            using (var fixture = File.Create(sourcePath)) fixture.SetLength(length);
            using var hash = SHA256.Create();
            using var source = File.OpenRead(sourcePath);
            string digest = Convert.ToHexString(await hash.ComputeHashAsync(source));
            source.Position = 0;

            var bytes = new byte[TransferService.StreamingBlockSize];
            using var block = new MemoryStream(bytes, writable: false);
            var service = _service;
            var id = Guid.NewGuid();
            var metadata = new TransferService.UploadMetadata("inbound", "fixture.bin", length, digest);
            var target = Path.Combine(_testInbound, metadata.FileName);
            var prepared = await service.StreamUploadAsync(id, "phone", metadata, null, null, null, false, default);
            Assert.True(prepared.Success, prepared.ErrorCode);
            long managedAtStart = GC.GetTotalMemory(forceFullCollection: true);
            long peakManaged = managedAtStart;

            for (long offset = 0; offset < length; offset += block.Length)
            {
                await source.ReadExactlyAsync(bytes);
                block.Position = 0;
                var result = await service.StreamUploadAsync(id, "phone", null, offset, block.Length, block, false, default);
                Assert.True(result.Success, result.ErrorCode);
                Assert.Equal(offset + block.Length, result.BytesReceived);
                Assert.Equal(result.IsComplete, File.Exists(target));
                peakManaged = Math.Max(peakManaged, GC.GetTotalMemory(forceFullCollection: false));

                if (offset == 0)
                {
                    service = new TransferService(_jobHistoryService, NullLogger<TransferService>.Instance,
                        _testInbound, _testOutbound);
                    var resumed = await service.StreamUploadAsync(id, "phone", metadata, null, null, null, false, default);
                    Assert.True(resumed.Success, resumed.ErrorCode);
                    Assert.Equal(block.Length, resumed.BytesReceived);
                }
            }

            using var final = File.OpenRead(target);
            Assert.Equal(length, final.Length);
            Assert.Equal(digest, Convert.ToHexString(await hash.ComputeHashAsync(final)));
            Assert.True(peakManaged - managedAtStart < 64L * 1024 * 1024,
                $"Crescimento amostrado do heap: {peakManaged - managedAtStart:N0} bytes");
            Assert.Empty(Directory.EnumerateFiles(_testInbound, "*.uploading"));
        }

        [Fact]
        public async Task StreamingUpload_RejectsWrongOwnerOffsetSourceDiskAndHash_AndCancels()
        {
            var id = Guid.NewGuid();
            byte[] data = { 1, 2, 3, 4 };
            var metadata = new TransferService.UploadMetadata("inbound", "sample.bin", data.Length, CalcSha256(data));
            var noSpace = await _service.StreamUploadAsync(Guid.NewGuid(), "phone",
                metadata with { TotalSize = long.MaxValue }, null, null, null, false, default);
            Assert.Equal("NO_SPACE", noSpace.ErrorCode);
            var expired = await _service.StreamUploadAsync(id, "phone", metadata with { ConfirmedOffset = 1 },
                null, null, null, false, default);
            Assert.Equal("SESSION_EXPIRED", expired.ErrorCode);

            var prepared = await _service.StreamUploadAsync(id, "phone", metadata, null, null, null, false, default);
            Assert.True(prepared.Success);
            var changed = await _service.StreamUploadAsync(id, "phone", metadata with { Sha256 = new string('0', 64) },
                null, null, null, false, default);
            Assert.Equal("SOURCE_CHANGED", changed.ErrorCode);
            var wrongOwner = await _service.StreamUploadAsync(id, "other", null, null, null, null, true, default);
            Assert.Equal("SESSION_EXPIRED", wrongOwner.ErrorCode);

            using var block = new MemoryStream(data);
            var gap = await _service.StreamUploadAsync(id, "phone", null, 1, block.Length, block, false, default);
            Assert.Equal("INVALID_CHUNK_OFFSET", gap.ErrorCode);
            using var shortBlock = new MemoryStream(new byte[] { 0 });
            var interrupted = await _service.StreamUploadAsync(id, "phone", null, 0, 4, shortBlock, false, default);
            Assert.Equal("INCOMPLETE_CHUNK", interrupted.ErrorCode);
            var resumed = await _service.StreamUploadAsync(id, "phone", metadata, null, null, null, false, default);
            Assert.Equal(0, resumed.BytesReceived);

            data[0] = 0;
            var badHash = await _service.StreamUploadAsync(id, "phone", null, 0, block.Length, block, false, default);
            Assert.Equal("CHECKSUM_MISMATCH", badHash.ErrorCode);
            Assert.Empty(Directory.EnumerateFiles(_testInbound));
            Assert.True((await _service.StreamUploadAsync(id, "phone", metadata, null, null, null, false, default)).Success);
            Assert.True((await _service.StreamUploadAsync(id, "phone", null, null, null, null, true, default)).Success);
            Assert.Empty(Directory.EnumerateFiles(_testInbound));
        }
        // ---- Envio com digest tardio (SHA-256 só na finalização) ----

        private TransferService.UploadMetadata Late(string name, byte[] data) =>
            new("inbound", name, data.Length, null, null, 0, true);

        [Fact]
        public async Task LateDigest_PreparesWithoutSha_AndDoesNotPublishBeforeFinalize()
        {
            var id = Guid.NewGuid();
            byte[] data = Enumerable.Range(0, 1000).Select(i => (byte)i).ToArray();
            var prepared = await _service.StreamUploadAsync(id, "phone", Late("late.bin", data), null, null, null, false, default);
            Assert.True(prepared.Success);
            Assert.True(prepared.LateDigest);
            Assert.False(prepared.AwaitingDigest);

            using var body = new MemoryStream(data);
            var last = await _service.StreamUploadAsync(id, "phone", null, 0, data.Length, body, false, default);
            Assert.True(last.Success);
            Assert.False(last.IsComplete);          // último byte não é sucesso
            Assert.True(last.AwaitingDigest);
            Assert.False(File.Exists(Path.Combine(_testInbound, "late.bin")));

            var done = await _service.FinalizeStreamUploadAsync(id, "phone", CalcSha256(data), default);
            Assert.True(done.Success);
            Assert.True(done.IsComplete);
            Assert.Equal(data, await File.ReadAllBytesAsync(Path.Combine(_testInbound, "late.bin")));
        }

        [Fact]
        public async Task LateDigest_WrongDigest_PublishesNothingAndDropsSession()
        {
            var id = Guid.NewGuid();
            byte[] data = { 9, 8, 7, 6 };
            await _service.StreamUploadAsync(id, "phone", Late("bad.bin", data), null, null, null, false, default);
            using var body = new MemoryStream(data);
            await _service.StreamUploadAsync(id, "phone", null, 0, data.Length, body, false, default);

            var bad = await _service.FinalizeStreamUploadAsync(id, "phone", new string('0', 64), default);
            Assert.Equal("CHECKSUM_MISMATCH", bad.ErrorCode);
            Assert.Empty(Directory.EnumerateFiles(_testInbound));
            var again = await _service.FinalizeStreamUploadAsync(id, "phone", CalcSha256(data), default);
            Assert.Equal("SESSION_EXPIRED", again.ErrorCode);
        }

        [Fact]
        public async Task LateDigest_EmptyFile_FinalizesCorrectly()
        {
            var id = Guid.NewGuid();
            var meta = Late("empty.bin", Array.Empty<byte>());
            var prepared = await _service.StreamUploadAsync(id, "phone", meta, null, null, null, false, default);
            Assert.True(prepared.AwaitingDigest);
            Assert.False(File.Exists(Path.Combine(_testInbound, "empty.bin")));
            var done = await _service.FinalizeStreamUploadAsync(id, "phone", CalcSha256(Array.Empty<byte>()), default);
            Assert.True(done.IsComplete);
            Assert.Equal(0, new FileInfo(Path.Combine(_testInbound, "empty.bin")).Length);
        }

        [Fact]
        public async Task LateDigest_FinalizeIsIdempotent_SameReceipt_NoSecondPublication()
        {
            var id = Guid.NewGuid();
            byte[] data = { 1, 2, 3 };
            await _service.StreamUploadAsync(id, "phone", Late("once.bin", data), null, null, null, false, default);
            using var body = new MemoryStream(data);
            await _service.StreamUploadAsync(id, "phone", null, 0, data.Length, body, false, default);
            var first = await _service.FinalizeStreamUploadAsync(id, "phone", CalcSha256(data), default);
            var second = await _service.FinalizeStreamUploadAsync(id, "phone", CalcSha256(data).ToUpperInvariant(), default);
            Assert.True(second.Success);
            Assert.Equal(first.FileName, second.FileName);
            Assert.Single(Directory.EnumerateFiles(_testInbound));
            var other = await _service.FinalizeStreamUploadAsync(id, "phone", new string('a', 64), default);
            Assert.Equal("CHECKSUM_MISMATCH", other.ErrorCode);
            Assert.Single(Directory.EnumerateFiles(_testInbound));   // arquivo publicado intacto
        }

        [Fact]
        public async Task LateDigest_RejectsFinalizeBeforeAllBytes_WrongOwner_AndLegacySessions()
        {
            var id = Guid.NewGuid();
            byte[] data = { 1, 2, 3, 4 };
            await _service.StreamUploadAsync(id, "phone", Late("early.bin", data), null, null, null, false, default);
            var early = await _service.FinalizeStreamUploadAsync(id, "phone", CalcSha256(data), default);
            Assert.Equal("INVALID_CHUNK_OFFSET", early.ErrorCode);
            var stranger = await _service.FinalizeStreamUploadAsync(id, "other", CalcSha256(data), default);
            Assert.Equal("SESSION_EXPIRED", stranger.ErrorCode);
            var malformed = await _service.FinalizeStreamUploadAsync(id, "phone", "xyz", default);
            Assert.Equal("INVALID_METADATA", malformed.ErrorCode);

            var legacyId = Guid.NewGuid();
            var legacy = new TransferService.UploadMetadata("inbound", "legacy.bin", data.Length, CalcSha256(data));
            await _service.StreamUploadAsync(legacyId, "phone", legacy, null, null, null, false, default);
            var notLate = await _service.FinalizeStreamUploadAsync(legacyId, "phone", CalcSha256(data), default);
            Assert.Equal("INVALID_METADATA", notLate.ErrorCode);
        }

        [Fact]
        public async Task LateDigest_ResumesAtConfirmedOffset_ThenFinalizes()
        {
            var id = Guid.NewGuid();
            byte[] data = Enumerable.Range(0, 20).Select(i => (byte)(i * 3)).ToArray();
            var meta = Late("resume.bin", data);
            await _service.StreamUploadAsync(id, "phone", meta, null, null, null, false, default);
            using (var first = new MemoryStream(data, 0, 8))
                await _service.StreamUploadAsync(id, "phone", null, 0, 8, first, false, default);
            var resumed = await _service.StreamUploadAsync(id, "phone", meta, null, null, null, false, default);
            Assert.Equal(8, resumed.BytesReceived);
            using (var rest = new MemoryStream(data, 8, 12))
            {
                var r = await _service.StreamUploadAsync(id, "phone", null, 8, 12, rest, false, default);
                Assert.True(r.AwaitingDigest);
            }
            // O cliente reabre depois de receber todos os bytes: continua aguardando digest, sem publicar.
            var reopened = await _service.StreamUploadAsync(id, "phone", meta, null, null, null, false, default);
            Assert.True(reopened.AwaitingDigest);
            Assert.True((await _service.FinalizeStreamUploadAsync(id, "phone", CalcSha256(data), default)).IsComplete);
        }

        [Fact]
        public async Task LateDigest_RespostaPerdidaDepoisDePublicar_ReconciliaSemRepublicar()
        {
            var id = Guid.NewGuid();
            byte[] data = { 5, 5, 5, 5, 5 };
            await _service.StreamUploadAsync(id, "phone", Late("recon.bin", data), null, null, null, false, default);
            using var body = new MemoryStream(data);
            await _service.StreamUploadAsync(id, "phone", null, 0, data.Length, body, false, default);
            var digest = CalcSha256(data);

            // Simula a queda entre mover o arquivo e gravar o recibo: intenção gravada, temporário já movido.
            var sessionFile = Directory.EnumerateFiles(Path.Combine(_testBaseDir, "upload-sessions"), "*.json").Single();
            var json = await File.ReadAllTextAsync(sessionFile);
            var part = Directory.EnumerateFiles(_testInbound, ".command-*.uploading").Single();
            File.Move(part, Path.Combine(_testInbound, "recon.bin"));
            await File.WriteAllTextAsync(sessionFile, json.Replace("\"PendingName\":null", "\"PendingName\":\"recon.bin\""));

            var done = await _service.FinalizeStreamUploadAsync(id, "phone", digest, default);
            Assert.True(done.Success, done.ErrorMessage);
            Assert.Equal("recon.bin", done.FileName);
            Assert.Single(Directory.EnumerateFiles(_testInbound));

            // Conteúdo diferente no destino: recusa (não confirma às cegas).
            var id2 = Guid.NewGuid();
            await _service.StreamUploadAsync(id2, "phone", Late("conf.bin", data), null, null, null, false, default);
            using var body2 = new MemoryStream(data);
            await _service.StreamUploadAsync(id2, "phone", null, 0, data.Length, body2, false, default);
            var f2 = Directory.EnumerateFiles(Path.Combine(_testBaseDir, "upload-sessions"), "*.json").Single(f => !f.Contains(id.ToString("N")));
            var j2 = await File.ReadAllTextAsync(f2);
            File.Move(Directory.EnumerateFiles(_testInbound, ".command-*.uploading").Single(), Path.Combine(_testInbound, "conf.bin"));
            File.WriteAllBytes(Path.Combine(_testInbound, "conf.bin"), new byte[] { 0, 0, 0, 0, 0 });
            await File.WriteAllTextAsync(f2, j2.Replace("\"PendingName\":null", "\"PendingName\":\"conf.bin\""));
            var uncertain = await _service.FinalizeStreamUploadAsync(id2, "phone", digest, default);
            Assert.Equal("PUBLISH_UNCERTAIN", uncertain.ErrorCode);
            Assert.Equal(new byte[] { 0, 0, 0, 0, 0 }, await File.ReadAllBytesAsync(Path.Combine(_testInbound, "conf.bin")));
        }

        [Fact]
        public async Task LateDigest_LegacyClientContractUnchanged()
        {
            var id = Guid.NewGuid();
            byte[] data = { 4, 3, 2, 1 };
            var legacy = new TransferService.UploadMetadata("inbound", "old.bin", data.Length, CalcSha256(data));
            var prepared = await _service.StreamUploadAsync(id, "phone", legacy, null, null, null, false, default);
            Assert.False(prepared.LateDigest);
            using var body = new MemoryStream(data);
            var last = await _service.StreamUploadAsync(id, "phone", null, 0, data.Length, body, false, default);
            Assert.True(last.IsComplete);                      // cliente antigo publica no último bloco
            Assert.True(File.Exists(Path.Combine(_testInbound, "old.bin")));
            var noDigestNoLate = await _service.StreamUploadAsync(Guid.NewGuid(), "phone",
                new TransferService.UploadMetadata("inbound", "x.bin", 1, null), null, null, null, false, default);
            Assert.Equal("INVALID_METADATA", noDigestNoLate.ErrorCode);   // é o que o cliente novo usa para detectar PC antigo
        }

        [Fact]
        public async Task Upload_Sucesso_GravaArquivoEValidaSha256()
        {
            byte[] content = Encoding.UTF8.GetBytes("Conteúdo confidencial e seguro de teste Command.");
            string sha256 = CalcSha256(content);

            using var ms = new MemoryStream(content);
            var result = await _service.UploadFileAsync("inbound", "relatorio.txt", ms, sha256, "pixel9", "req-01");

            Assert.True(result.Success);
            Assert.Equal("relatorio.txt", result.Item!.Name);
            Assert.Equal(content.Length, result.Item.SizeBytes);
            Assert.Equal(sha256, result.Item.Sha256);

            string targetFile = Path.Combine(_testInbound, "relatorio.txt");
            Assert.True(File.Exists(targetFile));
            Assert.Equal(content, File.ReadAllBytes(targetFile));

            // Job registrado no histórico
            var jobs = _jobHistoryService.GetJobs("pixel9");
            Assert.Contains(jobs, j => j.TargetId == "relatorio.txt" && j.Status == "succeeded");
        }

        [Fact]
        public async Task Upload_ChecksumInvalido_RejeitaEApagaTemporario()
        {
            byte[] content = Encoding.UTF8.GetBytes("Arquivo com checksum forjado.");
            string wrongSha = "0000000000000000000000000000000000000000000000000000000000000000";

            using var ms = new MemoryStream(content);
            var result = await _service.UploadFileAsync("inbound", "documento.pdf", ms, wrongSha, "pixel9");

            Assert.False(result.Success);
            Assert.Equal("CHECKSUM_MISMATCH", result.ErrorCode);

            // Verifica que arquivo final e temporários não existem
            Assert.False(File.Exists(Path.Combine(_testInbound, "documento.pdf")));
            Assert.Empty(Directory.GetFiles(_testInbound, "*.tmp"));
        }

        [Fact]
        public async Task Upload_ColisaoDeNome_RejeitaSemSobrescrever()
        {
            string targetFile = Path.Combine(_testInbound, "existente.txt");
            File.WriteAllText(targetFile, "versao original");

            byte[] newContent = Encoding.UTF8.GetBytes("tentativa de sobrescrita");
            using var ms = new MemoryStream(newContent);
            var result = await _service.UploadFileAsync("inbound", "existente.txt", ms, null, "pixel9");

            Assert.False(result.Success);
            Assert.Equal("FILE_ALREADY_EXISTS", result.ErrorCode);
            Assert.Equal("versao original", File.ReadAllText(targetFile));
        }

        [Theory]
        [InlineData("virus.exe")]
        [InlineData("script.bat")]
        [InlineData("powershell.ps1")]
        [InlineData("shell.sh")]
        [InlineData("trojan.dll")]
        public async Task Upload_ExtensaoBloqueada_Rejeita(string fileName)
        {
            byte[] content = Encoding.UTF8.GetBytes("binario perigoso");
            using var ms = new MemoryStream(content);
            var result = await _service.UploadFileAsync("inbound", fileName, ms, null, "pixel9");

            Assert.False(result.Success);
            Assert.Equal("BLOCKED_EXTENSION", result.ErrorCode);
            Assert.False(File.Exists(Path.Combine(_testInbound, fileName)));
        }

        [Theory]
        [InlineData("../perigo.txt")]
        [InlineData("pasta/perigo.txt")]
        [InlineData("..\\perigo.txt")]
        [InlineData("C:\\Windows\\system.ini")]
        [InlineData("perigo.txt:stream")]
        public async Task Upload_PathTraversal_Rejeita(string fileName)
        {
            byte[] content = Encoding.UTF8.GetBytes("traversal attempt");
            using var ms = new MemoryStream(content);
            var result = await _service.UploadFileAsync("inbound", fileName, ms, null, "pixel9");

            Assert.False(result.Success);
            Assert.True(result.ErrorCode == "PATH_TRAVERSAL" || result.ErrorCode == "INVALID_FILENAME_PATTERN");
        }

        [Theory]
        [InlineData("CON.txt")]
        [InlineData("NUL.pdf")]
        [InlineData("PRN.csv")]
        [InlineData("COM1.log")]
        public async Task Upload_DispositivoReservadoWindows_Rejeita(string fileName)
        {
            byte[] content = Encoding.UTF8.GetBytes("reserved device");
            using var ms = new MemoryStream(content);
            var result = await _service.UploadFileAsync("inbound", fileName, ms, null, "pixel9");

            Assert.False(result.Success);
            Assert.Equal("RESERVED_FILENAME", result.ErrorCode);
        }

        [Fact]
        public async Task ListFiles_SomenteOutbound_DevolveItens()
        {
            File.WriteAllText(Path.Combine(_testOutbound, "dados.csv"), "id,nome\n1,Alpha");
            File.WriteAllText(Path.Combine(_testOutbound, "imagem.png"), "fake png bytes");
            File.WriteAllText(Path.Combine(_testOutbound, "lixo.tmp"), "ignorar");

            var items = (await _service.ListFilesAsync("outbound", "pixel9")).ToList();
            Assert.Equal(2, items.Count);
            Assert.Contains(items, i => i.Name == "dados.csv");
            Assert.Contains(items, i => i.Name == "imagem.png");
            Assert.DoesNotContain(items, i => i.Name.EndsWith(".tmp"));

            await Assert.ThrowsAsync<InvalidOperationException>(() => _service.ListFilesAsync("inbound", "pixel9"));
        }

        [Fact]
        public async Task Download_Sucesso_DevolveStreamEHeaders()
        {
            byte[] content = Encoding.UTF8.GetBytes("Arquivo pronto para exportacao ao Android.");
            string targetFile = Path.Combine(_testOutbound, "export.json");
            File.WriteAllBytes(targetFile, content);

            var result = await _service.GetFileForDownloadAsync("outbound", "export.json", "pixel9");
            Assert.True(result.Success);
            Assert.Equal("export.json", result.FileName);
            Assert.Equal("application/json", result.ContentType);
            Assert.Equal(content.Length, result.SizeBytes);
            Assert.Equal(CalcSha256(content), result.Sha256);

            using var ms = new MemoryStream();
            result.Stream!.CopyTo(ms);
            Assert.Equal(content, ms.ToArray());
            result.Stream.Dispose();

            // Job registrado
            var jobs = _jobHistoryService.GetJobs("pixel9");
            Assert.Contains(jobs, j => j.TargetId == "export.json" && j.ActionType == "transfer.download");
        }

        [Fact]
        public async Task Download_ArquivoNaoExiste_RetornaNotFound()
        {
            var result = await _service.GetFileForDownloadAsync("outbound", "inexistente.txt", "pixel9");
            Assert.False(result.Success);
            Assert.Equal("FILE_NOT_FOUND", result.ErrorCode);
        }

        [Fact]
        public async Task Download_PathTraversal_Rejeita()
        {
            var result = await _service.GetFileForDownloadAsync("outbound", "../fora.txt", "pixel9");
            Assert.False(result.Success);
            Assert.Equal("PATH_TRAVERSAL", result.ErrorCode);
        }

        [Fact]
        public async Task UploadChunk_MultiplosBlocos_SucessoEStatus()
        {
            byte[] chunk1 = Encoding.UTF8.GetBytes("Parte 01 de dados - ");
            byte[] chunk2 = Encoding.UTF8.GetBytes("Parte 02 de dados intermediaria - ");
            byte[] chunk3 = Encoding.UTF8.GetBytes("Parte 03 final!");

            byte[] fullContent = chunk1.Concat(chunk2).Concat(chunk3).ToArray();
            string expectedSha = CalcSha256(fullContent);
            string uploadId = "upl-test-123";
            string fileName = "backup.zip";
            long totalSize = fullContent.Length;

            // Bloco 1
            using (var ms1 = new MemoryStream(chunk1))
            {
                var res1 = await _service.UploadChunkAsync(uploadId, "inbound", fileName, 0, totalSize, false, ms1, null, "pixel9");
                Assert.True(res1.Success);
                Assert.False(res1.IsComplete);
                Assert.Equal(chunk1.Length, res1.BytesReceived);
            }

            // Checagem de status intermediário
            var status = _service.GetUploadStatus(uploadId, "inbound", fileName);
            Assert.True(status.Exists);
            Assert.False(status.IsComplete);
            Assert.Equal(chunk1.Length, status.BytesReceived);

            // Bloco 2
            using (var ms2 = new MemoryStream(chunk2))
            {
                var res2 = await _service.UploadChunkAsync(uploadId, "inbound", fileName, chunk1.Length, totalSize, false, ms2, null, "pixel9");
                Assert.True(res2.Success);
                Assert.False(res2.IsComplete);
                Assert.Equal(chunk1.Length + chunk2.Length, res2.BytesReceived);
            }

            // Bloco 3 (Final)
            using (var ms3 = new MemoryStream(chunk3))
            {
                var res3 = await _service.UploadChunkAsync(uploadId, "inbound", fileName, chunk1.Length + chunk2.Length, totalSize, true, ms3, expectedSha, "pixel9");
                Assert.True(res3.Success);
                Assert.True(res3.IsComplete);
                Assert.Equal(totalSize, res3.BytesReceived);
                Assert.Equal(expectedSha, res3.Item!.Sha256);
            }

            // Arquivo final promovido em inbound e sem .part
            string targetPath = Path.Combine(_testInbound, fileName);
            Assert.True(File.Exists(targetPath));
            Assert.Equal(fullContent, File.ReadAllBytes(targetPath));
            Assert.Empty(Directory.GetFiles(_testInbound, "*.part"));

            // Status após conclusão
            var finalStatus = _service.GetUploadStatus(uploadId, "inbound", fileName);
            Assert.True(finalStatus.Exists);
            Assert.True(finalStatus.IsComplete);
        }

        [Fact]
        public async Task UploadChunk_GapDeOffset_Rejeita()
        {
            byte[] chunk = Encoding.UTF8.GetBytes("dados com pulo");
            using var ms = new MemoryStream(chunk);

            // Tenta enviar com offset 500 sem arquivo existente
            var res = await _service.UploadChunkAsync("upl-gap-1", "inbound", "dados.bin", 500, 1000, false, ms, null, "pixel9");
            Assert.False(res.Success);
            Assert.Equal("PART_NOT_FOUND", res.ErrorCode);

            // Agora cria parte inicial de 10 bytes
            byte[] init = Encoding.UTF8.GetBytes("0123456789");
            using var msInit = new MemoryStream(init);
            await _service.UploadChunkAsync("upl-gap-2", "inbound", "dados.bin", 0, 1000, false, msInit, null, "pixel9");

            // Tenta pular para offset 50 (gap)
            using var msGap = new MemoryStream(chunk);
            var resGap = await _service.UploadChunkAsync("upl-gap-2", "inbound", "dados.bin", 50, 1000, false, msGap, null, "pixel9");
            Assert.False(resGap.Success);
            Assert.Equal("CHUNK_OFFSET_GAP", resGap.ErrorCode);
            Assert.Equal("CHUNK_OFFSET_GAP", resGap.ErrorCode);
        }

        [Fact]
        public async Task UploadChunk_ChecksumInvalidoNoBlocoFinal_RejeitaELimpaPart()
        {
            byte[] data = Encoding.UTF8.GetBytes("conteudo corrompido");
            string wrongSha = "ffffffffffffffffffffffffffffffffffffffffffffffffffffffffffffffff";

            using var ms = new MemoryStream(data);
            var res = await _service.UploadChunkAsync("upl-corrupt", "inbound", "corrupt.txt", 0, data.Length, true, ms, wrongSha, "pixel9");

            Assert.False(res.Success);
            Assert.Equal("CHECKSUM_MISMATCH", res.ErrorCode);
            Assert.False(File.Exists(Path.Combine(_testInbound, "corrupt.txt")));
            Assert.Empty(Directory.GetFiles(_testInbound, "*.part"));
        }

        [Fact]
        public async Task CleanOrphanedParts_RemovesOnlyRegisteredSessions()
        {
            string otherPart = Path.Combine(_testInbound, "user.bin.upload.part");
            string otherTmp = Path.Combine(_testInbound, "user.tmp");
            File.WriteAllText(otherPart, "user part");
            File.WriteAllText(otherTmp, "user temp");

            var metadata = new TransferService.UploadMetadata("inbound", "sample.bin", 1, new string('0', 64));
            var id = Guid.NewGuid();
            var prepared = await _service.StreamUploadAsync(id, "phone", metadata, null, null, null, false, default);
            Assert.True(prepared.Success);
            Assert.Equal(1, _service.CleanOrphanedParts(TimeSpan.FromSeconds(-1)));
            Assert.True(File.Exists(otherPart));
            Assert.True(File.Exists(otherTmp));
            Assert.Empty(Directory.EnumerateFiles(_testInbound, "*.uploading"));
        }
        [Fact]
        public async Task Download_Fatiado_DevolveTrechoCorreto()
        {
            byte[] content = Encoding.UTF8.GetBytes("0123456789ABCDEFGHIJKLMNOPQRSTUVWXYZ");
            string targetFile = Path.Combine(_testOutbound, "fatiado.txt");
            File.WriteAllBytes(targetFile, content);

            // Offset 10, length 15 -> "ABCDEFGHIJKLMNO" (15 bytes)
            var res = await _service.GetFileForDownloadAsync("outbound", "fatiado.txt", "pixel9", offset: 10, length: 15);
            Assert.True(res.Success);
            Assert.True(res.IsChunked);
            Assert.Equal(10, res.Offset);
            Assert.Equal(15, res.ChunkLength);
            Assert.Equal(content.Length, res.SizeBytes);

            using var ms = new MemoryStream();
            res.Stream!.CopyTo(ms);
            byte[] readBytes = ms.ToArray();
            Assert.Equal(15, readBytes.Length);

            string expectedSubstr = "ABCDEFGHIJKLMNO";
            Assert.Equal(expectedSubstr, Encoding.UTF8.GetString(readBytes));
            res.Stream.Dispose();
        }

        [Fact]
        public async Task Download_OffsetInvalido_RetornaErro()
        {
            byte[] content = Encoding.UTF8.GetBytes("dados");
            string targetFile = Path.Combine(_testOutbound, "range_test.txt");
            File.WriteAllBytes(targetFile, content);

            var res = await _service.GetFileForDownloadAsync("outbound", "range_test.txt", "pixel9", offset: 100, length: 10);
            Assert.False(res.Success);
            Assert.Equal("INVALID_RANGE", res.ErrorCode);
        }

        // ---- Async SHA-256 Cache, Single-Flight & Benchmark ----

        [Fact]
        public async Task DownloadChunked_50MiBIn4MiBChunks_HashesOnceAndReducesLatency()
        {
            const long fileSize = 50L * 1024 * 1024; // 50 MiB
            const long chunkSize = 4L * 1024 * 1024; // 4 MiB -> 13 chunks
            const int expectedChunks = 13;

            string targetFile = Path.Combine(_testOutbound, "large_50mb.bin");
            byte[] pattern = new byte[1024 * 1024];
            new Random(42).NextBytes(pattern);
            using (var fs = File.Create(targetFile))
            {
                for (int i = 0; i < 50; i++)
                {
                    await fs.WriteAsync(pattern);
                }
            }

            // Baseline ("before"): hashing the full 50 MiB file once per chunk (13 full hashes).
            int baselineHashCalls = 0;
            string? baselineDigest = null;
            var baselineSw = Stopwatch.StartNew();
            for (long offset = 0; offset < fileSize; offset += chunkSize)
            {
                baselineDigest = await TransferService.ComputeFileSha256Async(targetFile, CancellationToken.None);
                baselineHashCalls++;
            }
            baselineSw.Stop();
            Assert.Equal(expectedChunks, baselineHashCalls);

            // After: chunked GetFileForDownloadAsync across all 13 chunks uses the SHA-256 cache.
            int chunkCount = 0;
            long totalStreamBytes = 0;
            var cachedSw = Stopwatch.StartNew();
            for (long offset = 0; offset < fileSize; offset += chunkSize)
            {
                var res = await _service.GetFileForDownloadAsync("outbound", "large_50mb.bin", "pixel9", offset: offset, length: chunkSize);
                Assert.True(res.Success, res.ErrorMessage);
                Assert.True(res.IsChunked);
                Assert.Equal(baselineDigest, res.Sha256);
                Assert.Equal(fileSize, res.SizeBytes);

                long expectedLen = Math.Min(chunkSize, fileSize - offset);
                Assert.Equal(expectedLen, res.ChunkLength);
                totalStreamBytes += res.ChunkLength;
                res.Stream!.Dispose();
                chunkCount++;
            }
            cachedSw.Stop();

            _output.WriteLine(
                $"50 MiB / 4 MiB chunks ({expectedChunks} chunks): " +
                $"uncached={baselineSw.ElapsedMilliseconds} ms ({baselineHashCalls} hashes) vs " +
                $"cached={cachedSw.ElapsedMilliseconds} ms ({_service.HashComputeCount} hash)");

            Assert.Equal(expectedChunks, chunkCount);
            Assert.Equal(fileSize, totalStreamBytes);
            Assert.Equal(1, _service.HashComputeCount);
            Assert.True(
                cachedSw.Elapsed < baselineSw.Elapsed,
                $"Expected cached chunked download ({cachedSw.ElapsedMilliseconds} ms) to be faster than uncached ({baselineSw.ElapsedMilliseconds} ms).");
        }

        [Fact]
        public async Task ListFilesAsync_UnchangedDirectory_ComputesSha256OnlyOnceAndPrunesDeleted()
        {
            string fileA = Path.Combine(_testOutbound, "alpha.txt");
            string fileB = Path.Combine(_testOutbound, "beta.txt");
            await File.WriteAllTextAsync(fileA, "conteudo alpha");
            await File.WriteAllTextAsync(fileB, "conteudo beta");

            var first = (await _service.ListFilesAsync("outbound", "pixel9")).ToList();
            Assert.Equal(2, first.Count);
            Assert.Equal(2, _service.HashComputeCount);
            Assert.Equal(2, _service.HashCacheCount);

            // Second and third listings on unchanged directory perform zero hashes.
            var second = (await _service.ListFilesAsync("outbound", "pixel9")).ToList();
            var third = (await _service.ListFilesAsync("outbound", "pixel9")).ToList();
            Assert.Equal(2, _service.HashComputeCount);
            Assert.Equal(first.Select(x => x.Sha256), second.Select(x => x.Sha256));
            Assert.Equal(first.Select(x => x.Sha256), third.Select(x => x.Sha256));

            // Adding a new file hashes only the new file.
            string fileC = Path.Combine(_testOutbound, "gamma.txt");
            await File.WriteAllTextAsync(fileC, "conteudo gamma");
            var fourth = (await _service.ListFilesAsync("outbound", "pixel9")).ToList();
            Assert.Equal(3, fourth.Count);
            Assert.Equal(3, _service.HashComputeCount);
            Assert.Equal(3, _service.HashCacheCount);

            // Deleting a file prunes its stale cache entry without rehashing remaining files.
            File.Delete(fileB);
            var fifth = (await _service.ListFilesAsync("outbound", "pixel9")).ToList();
            Assert.Equal(2, fifth.Count);
            Assert.Equal(3, _service.HashComputeCount);
            Assert.Equal(2, _service.HashCacheCount);
        }

        [Fact]
        public async Task Sha256Cache_ModifiedContentOrTimestamp_InvalidatesStaleEntryAndRecomputes()
        {
            string filePath = Path.Combine(_testOutbound, "mutable.txt");
            byte[] v1 = Encoding.UTF8.GetBytes("version 1");
            await File.WriteAllBytesAsync(filePath, v1);

            var d1 = await _service.GetFileForDownloadAsync("outbound", "mutable.txt", "pixel9");
            Assert.True(d1.Success);
            Assert.Equal(CalcSha256(v1), d1.Sha256);
            d1.Stream!.Dispose();
            Assert.Equal(1, _service.HashComputeCount);
            Assert.Equal(1, _service.HashCacheCount);

            // Modify content and size -> cache invalidates stale key and recomputes.
            byte[] v2 = Encoding.UTF8.GetBytes("version 2 with more bytes");
            await File.WriteAllBytesAsync(filePath, v2);
            File.SetLastWriteTimeUtc(filePath, DateTime.UtcNow.AddSeconds(5));

            var d2 = await _service.GetFileForDownloadAsync("outbound", "mutable.txt", "pixel9");
            Assert.True(d2.Success);
            Assert.Equal(CalcSha256(v2), d2.Sha256);
            d2.Stream!.Dispose();
            Assert.Equal(2, _service.HashComputeCount);
            Assert.Equal(1, _service.HashCacheCount); // stale key pruned

            // Modify LastWriteTimeUtc ticks only (same length) -> cache invalidates and recomputes.
            byte[] v3 = Encoding.UTF8.GetBytes("VERSION 3 WITH SAME BYTES");
            Assert.Equal(v2.Length, v3.Length);
            await File.WriteAllBytesAsync(filePath, v3);
            File.SetLastWriteTimeUtc(filePath, DateTime.UtcNow.AddSeconds(10));

            var listed = (await _service.ListFilesAsync("outbound", "pixel9")).Single();
            Assert.Equal(CalcSha256(v3), listed.Sha256);
            Assert.Equal(3, _service.HashComputeCount);
            Assert.Equal(1, _service.HashCacheCount);
        }

        [Fact]
        public async Task Sha256Cache_ConcurrentColdRequests_CoalesceToSingleHashPass()
        {
            string filePath = Path.Combine(_testOutbound, "concurrent.bin");
            byte[] data = Encoding.UTF8.GetBytes("payload for single-flight coalescing");
            await File.WriteAllBytesAsync(filePath, data);
            string expectedDigest = CalcSha256(data);

            var started = new TaskCompletionSource(TaskCreationOptions.RunContinuationsAsynchronously);
            var release = new TaskCompletionSource(TaskCreationOptions.RunContinuationsAsynchronously);

            _service.HashComputerOverride = async (path, ct) =>
            {
                started.TrySetResult();
                await release.Task.WaitAsync(ct);
                return await TransferService.ComputeFileSha256Async(path, ct);
            };

            const int concurrency = 8;
            var tasks = Enumerable.Range(0, concurrency)
                .Select(_ => _service.GetFileForDownloadAsync("outbound", "concurrent.bin", "pixel9"))
                .ToArray();

            await started.Task.WaitAsync(TimeSpan.FromSeconds(5));
            release.TrySetResult();

            var results = await Task.WhenAll(tasks);
            foreach (var r in results)
            {
                Assert.True(r.Success);
                Assert.Equal(expectedDigest, r.Sha256);
                r.Stream!.Dispose();
            }

            Assert.Equal(1, _service.HashComputeCount);
            Assert.Equal(1, _service.HashCacheCount);
        }

        [Fact]
        public async Task Sha256Cache_FailedOrCanceledInFlight_DoesNotPoisonCache()
        {
            string filePath = Path.Combine(_testOutbound, "transient.txt");
            byte[] data = Encoding.UTF8.GetBytes("transient error recovery");
            await File.WriteAllBytesAsync(filePath, data);
            string expectedDigest = CalcSha256(data);

            // 1. Transient IO failure removes in-flight entry; next request succeeds.
            int attempts = 0;
            _service.HashComputerOverride = async (path, ct) =>
            {
                if (Interlocked.Increment(ref attempts) == 1)
                {
                    await Task.Yield();
                    throw new IOException("Simulated transient read error");
                }

                return await TransferService.ComputeFileSha256Async(path, ct);
            };

            await Assert.ThrowsAsync<IOException>(() =>
                _service.GetFileForDownloadAsync("outbound", "transient.txt", "pixel9"));
            Assert.Equal(0, _service.HashCacheCount);

            var recovered = await _service.GetFileForDownloadAsync("outbound", "transient.txt", "pixel9");
            Assert.True(recovered.Success);
            Assert.Equal(expectedDigest, recovered.Sha256);
            recovered.Stream!.Dispose();
            Assert.Equal(2, _service.HashComputeCount);
            Assert.Equal(1, _service.HashCacheCount);

            // 2. Solo canceled request cancels underlying computation and evicts entry.
            string cancelFile = Path.Combine(_testOutbound, "cancel_solo.txt");
            await File.WriteAllBytesAsync(cancelFile, data);

            var soloStarted = new TaskCompletionSource(TaskCreationOptions.RunContinuationsAsynchronously);
            var underlyingCanceled = new TaskCompletionSource(TaskCreationOptions.RunContinuationsAsynchronously);
            _service.HashComputerOverride = async (path, ct) =>
            {
                soloStarted.TrySetResult();
                try
                {
                    await Task.Delay(Timeout.InfiniteTimeSpan, ct);
                    return string.Empty;
                }
                catch (OperationCanceledException)
                {
                    underlyingCanceled.TrySetResult();
                    throw;
                }
            };

            using var soloCts = new CancellationTokenSource();
            var soloTask = _service.GetFileForDownloadAsync("outbound", "cancel_solo.txt", "pixel9", cancellationToken: soloCts.Token);
            await soloStarted.Task.WaitAsync(TimeSpan.FromSeconds(5));
            soloCts.Cancel();

            await Assert.ThrowsAnyAsync<OperationCanceledException>(() => soloTask);
            await underlyingCanceled.Task.WaitAsync(TimeSpan.FromSeconds(5));

            // Subsequent un-canceled request succeeds cleanly.
            _service.HashComputerOverride = null;
            var afterCancel = await _service.GetFileForDownloadAsync("outbound", "cancel_solo.txt", "pixel9");
            Assert.True(afterCancel.Success);
            Assert.Equal(expectedDigest, afterCancel.Sha256);
            afterCancel.Stream!.Dispose();

            // 3. One of two concurrent waiters canceling does NOT abort the other waiter.
            string sharedFile = Path.Combine(_testOutbound, "cancel_shared.txt");
            await File.WriteAllBytesAsync(sharedFile, data);

            var sharedStarted = new TaskCompletionSource(TaskCreationOptions.RunContinuationsAsynchronously);
            var sharedRelease = new TaskCompletionSource(TaskCreationOptions.RunContinuationsAsynchronously);
            _service.HashComputerOverride = async (path, ct) =>
            {
                sharedStarted.TrySetResult();
                await sharedRelease.Task.WaitAsync(ct);
                return await TransferService.ComputeFileSha256Async(path, ct);
            };

            using var waiter1Cts = new CancellationTokenSource();
            var waiter1 = _service.GetFileForDownloadAsync("outbound", "cancel_shared.txt", "pixel9", cancellationToken: waiter1Cts.Token);
            await sharedStarted.Task.WaitAsync(TimeSpan.FromSeconds(5));
            var waiter2 = _service.GetFileForDownloadAsync("outbound", "cancel_shared.txt", "pixel9");

            waiter1Cts.Cancel();
            await Assert.ThrowsAnyAsync<OperationCanceledException>(() => waiter1);

            sharedRelease.TrySetResult();
            var waiter2Result = await waiter2;
            Assert.True(waiter2Result.Success);
            Assert.Equal(expectedDigest, waiter2Result.Sha256);
            waiter2Result.Stream!.Dispose();
        }

        [Fact]
        public async Task Sha256Cache_BoundedSize_EvictsLeastRecentlyUsed()
        {
            _service.MaxHashCacheEntries = 3;

            for (int i = 1; i <= 4; i++)
            {
                await File.WriteAllTextAsync(Path.Combine(_testOutbound, $"file{i}.txt"), $"content-{i}");
            }

            // Populate 1, 2, 3 (LRU order: 3, 2, 1)
            for (int i = 1; i <= 3; i++)
            {
                var r = await _service.GetFileForDownloadAsync("outbound", $"file{i}.txt", "pixel9");
                r.Stream!.Dispose();
            }
            Assert.Equal(3, _service.HashComputeCount);
            Assert.Equal(3, _service.HashCacheCount);

            // Touch file1 so file2 becomes LRU (order: 1, 3, 2)
            var hit1 = await _service.GetFileForDownloadAsync("outbound", "file1.txt", "pixel9");
            hit1.Stream!.Dispose();
            Assert.Equal(3, _service.HashComputeCount);

            // Add file4 -> evicts file2 (order: 4, 1, 3)
            var miss4 = await _service.GetFileForDownloadAsync("outbound", "file4.txt", "pixel9");
            miss4.Stream!.Dispose();
            Assert.Equal(4, _service.HashComputeCount);
            Assert.Equal(3, _service.HashCacheCount);

            // file1 and file3 are still cached (no recompute)
            var check1 = await _service.GetFileForDownloadAsync("outbound", "file1.txt", "pixel9");
            check1.Stream!.Dispose();
            var check3 = await _service.GetFileForDownloadAsync("outbound", "file3.txt", "pixel9");
            check3.Stream!.Dispose();
            Assert.Equal(4, _service.HashComputeCount);

            // file2 was evicted so requesting it recomputes
            var check2 = await _service.GetFileForDownloadAsync("outbound", "file2.txt", "pixel9");
            check2.Stream!.Dispose();
            Assert.Equal(5, _service.HashComputeCount);
            Assert.Equal(3, _service.HashCacheCount);
        }

        [Fact]
        public async Task TransfersController_AsyncListAndDownload_PreservesHeadersAndRequestAborted()
        {
            byte[] content = Encoding.UTF8.GetBytes("0123456789abcdef0123456789abcdef");
            string expectedSha = CalcSha256(content);
            await File.WriteAllBytesAsync(Path.Combine(_testOutbound, "ctrl.txt"), content);
            string nestedDir = Path.Combine(_testOutbound, "nested");
            Directory.CreateDirectory(nestedDir);
            await File.WriteAllBytesAsync(Path.Combine(nestedDir, "sub.txt"), content);

            var controller = new TransfersController(_service, new DestinationFolderStore(":memory:"))
            {
                ControllerContext = new ControllerContext { HttpContext = new DefaultHttpContext() }
            };

            // ListFiles returns OK with TransferItemDto containing Sha256
            var listResult = await controller.ListFiles("outbound");
            var okList = Assert.IsType<OkObjectResult>(listResult);
            var items = Assert.IsAssignableFrom<IEnumerable<TransferItemDto>>(okList.Value).ToList();
            Assert.Single(items);
            Assert.Equal(expectedSha, items[0].Sha256);

            // Full download (200) preserves X-Checksum-Sha256 and X-File-Size
            controller.ControllerContext = new ControllerContext { HttpContext = new DefaultHttpContext() };
            var fullResult = await controller.DownloadFile("outbound", "ctrl.txt");
            var fullFileResult = Assert.IsType<FileStreamResult>(fullResult);
            Assert.Equal(expectedSha, controller.Response.Headers["X-Checksum-Sha256"].ToString());
            Assert.Equal(content.Length.ToString(), controller.Response.Headers["X-File-Size"].ToString());
            fullFileResult.FileStream.Dispose();

            // Chunked download via DownloadFileByPath (206) preserves X-Checksum-Sha256 and Content-Range
            controller.ControllerContext = new ControllerContext { HttpContext = new DefaultHttpContext() };
            var chunkResult = await controller.DownloadFileByPath("outbound", "nested/sub.txt", offset: 4, length: 8);
            var chunkFileResult = Assert.IsType<FileStreamResult>(chunkResult);
            Assert.Equal(StatusCodes.Status206PartialContent, controller.Response.StatusCode);
            Assert.Equal(expectedSha, controller.Response.Headers["X-Checksum-Sha256"].ToString());
            Assert.Equal($"bytes 4-11/{content.Length}", controller.Response.Headers["Content-Range"].ToString());
            chunkFileResult.FileStream.Dispose();

            // HttpContext.RequestAborted propagation
            using var abortedCts = new CancellationTokenSource();
            abortedCts.Cancel();
            controller.ControllerContext = new ControllerContext
            {
                HttpContext = new DefaultHttpContext { RequestAborted = abortedCts.Token }
            };
            await Assert.ThrowsAnyAsync<OperationCanceledException>(() => controller.ListFiles("outbound"));
        }

        private sealed class PausedReadStream : Stream
        {
            private readonly byte[] _data;
            private int _position;
            private readonly TaskCompletionSource<bool> _readStarted = new(TaskCreationOptions.RunContinuationsAsynchronously);
            private readonly TaskCompletionSource<bool> _release = new(TaskCreationOptions.RunContinuationsAsynchronously);

            public PausedReadStream(byte[] data) => _data = data;

            public Task ReadStarted => _readStarted.Task;
            public void Release() => _release.TrySetResult(true);

            public override async ValueTask<int> ReadAsync(Memory<byte> buffer, System.Threading.CancellationToken cancellationToken = default)
            {
                _readStarted.TrySetResult(true);
                await _release.Task.WaitAsync(cancellationToken);

                int remaining = _data.Length - _position;
                if (remaining <= 0) return 0;
                int count = Math.Min(buffer.Length, remaining);
                _data.AsMemory(_position, count).CopyTo(buffer);
                _position += count;
                return count;
            }

            public override Task<int> ReadAsync(byte[] buffer, int offset, int count, System.Threading.CancellationToken cancellationToken)
                => ReadAsync(buffer.AsMemory(offset, count), cancellationToken).AsTask();

            public override int Read(byte[] buffer, int offset, int count) => throw new NotSupportedException();
            public override bool CanRead => true;
            public override bool CanSeek => false;
            public override bool CanWrite => false;
            public override long Length => _data.Length;
            public override long Position { get => _position; set => throw new NotSupportedException(); }
            public override void Flush() { }
            public override long Seek(long offset, SeekOrigin origin) => throw new NotSupportedException();
            public override void SetLength(long value) => throw new NotSupportedException();
            public override void Write(byte[] buffer, int offset, int count) => throw new NotSupportedException();
        }

        [Fact]
        public async Task StreamingUpload_DifferentSessions_RunConcurrentlyWithoutBlockingEachOther()
        {
            var idA = Guid.NewGuid();
            var idB = Guid.NewGuid();
            byte[] dataA = Enumerable.Range(0, 4096).Select(i => (byte)(i % 251)).ToArray();
            byte[] dataB = Enumerable.Range(0, 8192).Select(i => (byte)((i * 7) % 251)).ToArray();

            var metaA = new TransferService.UploadMetadata("inbound", "slow-a.bin", dataA.Length, CalcSha256(dataA));
            var metaB = new TransferService.UploadMetadata("inbound", "fast-b.bin", dataB.Length, CalcSha256(dataB));

            Assert.True((await _service.StreamUploadAsync(idA, "phone-a", metaA, null, null, null, false, default)).Success);

            using var pausedStreamA = new PausedReadStream(dataA);
            var uploadTaskA = _service.StreamUploadAsync(idA, "phone-a", null, 0, dataA.Length, pausedStreamA, false, default);

            // Wait until session A is actively paused inside body.ReadAsync.
            await pausedStreamA.ReadStarted.WaitAsync(TimeSpan.FromSeconds(5));
            Assert.False(uploadTaskA.IsCompleted);

            // Session B must prepare, stream all chunks, hash, and publish without waiting for session A.
            var prepB = await _service.StreamUploadAsync(idB, "phone-b", metaB, null, null, null, false, default)
                .WaitAsync(TimeSpan.FromSeconds(5));
            Assert.True(prepB.Success, prepB.ErrorMessage);

            using var streamB1 = new MemoryStream(dataB, 0, 4096);
            var chunkB1 = await _service.StreamUploadAsync(idB, "phone-b", null, 0, 4096, streamB1, false, default)
                .WaitAsync(TimeSpan.FromSeconds(5));
            Assert.True(chunkB1.Success, chunkB1.ErrorMessage);

            using var streamB2 = new MemoryStream(dataB, 4096, 4096);
            var chunkB2 = await _service.StreamUploadAsync(idB, "phone-b", null, 4096, 4096, streamB2, false, default)
                .WaitAsync(TimeSpan.FromSeconds(5));
            Assert.True(chunkB2.Success, chunkB2.ErrorMessage);
            Assert.True(chunkB2.IsComplete);
            Assert.Equal(dataB, await File.ReadAllBytesAsync(Path.Combine(_testInbound, "fast-b.bin")));
            Assert.False(uploadTaskA.IsCompleted);

            // Now release session A and verify it completes cleanly as well.
            pausedStreamA.Release();
            var resultA = await uploadTaskA.WaitAsync(TimeSpan.FromSeconds(5));
            Assert.True(resultA.Success, resultA.ErrorMessage);
            Assert.True(resultA.IsComplete);
            Assert.Equal(dataA, await File.ReadAllBytesAsync(Path.Combine(_testInbound, "slow-a.bin")));
            Assert.Equal(0, _service.ActiveSessionLockCount);
        }

        [Fact]
        public async Task StreamingUpload_SameSession_SerializesOverlappingRequestsWithoutCorruption()
        {
            var id = Guid.NewGuid();
            byte[] chunk1 = Enumerable.Range(0, 2048).Select(i => (byte)(i & 0xff)).ToArray();
            byte[] chunk2 = Enumerable.Range(0, 2048).Select(i => (byte)((i + 17) & 0xff)).ToArray();
            byte[] full = chunk1.Concat(chunk2).ToArray();

            var meta = new TransferService.UploadMetadata("inbound", "serialized.bin", full.Length, CalcSha256(full));
            Assert.True((await _service.StreamUploadAsync(id, "phone", meta, null, null, null, false, default)).Success);

            using var paused1 = new PausedReadStream(chunk1);
            using var stream2 = new MemoryStream(chunk2);

            var task1 = _service.StreamUploadAsync(id, "phone", null, 0, chunk1.Length, paused1, false, default);
            await paused1.ReadStarted.WaitAsync(TimeSpan.FromSeconds(5));

            // Launch chunk 2 concurrently for the SAME session while chunk 1 holds the session lock.
            var task2 = _service.StreamUploadAsync(id, "phone", null, chunk1.Length, chunk2.Length, stream2, false, default);

            // Give task2 a brief window to contend on the per-session lock; it must NOT complete ahead of task1.
            await Task.Delay(75);
            Assert.False(task2.IsCompleted);

            paused1.Release();
            var res1 = await task1.WaitAsync(TimeSpan.FromSeconds(5));
            var res2 = await task2.WaitAsync(TimeSpan.FromSeconds(5));

            Assert.True(res1.Success, res1.ErrorMessage);
            Assert.False(res1.IsComplete);
            Assert.Equal(chunk1.Length, res1.BytesReceived);

            Assert.True(res2.Success, res2.ErrorMessage);
            Assert.True(res2.IsComplete);
            Assert.Equal(full.Length, res2.BytesReceived);
            Assert.Equal(full, await File.ReadAllBytesAsync(Path.Combine(_testInbound, "serialized.bin")));
            Assert.Equal(0, _service.ActiveSessionLockCount);
        }

        [Fact]
        public async Task StreamingUpload_With50StoredSessions_DoesNotRereadAllSessionJsonOnEveryChunk()
        {
            string dummySha = new string('a', 64);
            for (int i = 0; i < 50; i++)
            {
                var meta = new TransferService.UploadMetadata("inbound", $"stored-{i}.bin", 1024, dummySha);
                var prep = await _service.StreamUploadAsync(Guid.NewGuid(), "phone", meta, null, null, null, false, default);
                Assert.True(prep.Success, prep.ErrorMessage);
            }

            // Re-instantiate TransferService so it hydrates the 50 stored sessions from disk once on startup.
            var hydrated = new TransferService(_jobHistoryService, NullLogger<TransferService>.Instance, _testInbound, _testOutbound);
            int readsAfterStartup = hydrated.SessionReadCount;
            Assert.Equal(50, readsAfterStartup);

            var activeId = Guid.NewGuid();
            byte[] payload = Enumerable.Range(0, 5000).Select(i => (byte)(i % 253)).ToArray();
            var activeMeta = new TransferService.UploadMetadata("inbound", "indexed.bin", payload.Length, CalcSha256(payload));

            Assert.True((await hydrated.StreamUploadAsync(activeId, "phone", activeMeta, null, null, null, false, default)).Success);

            for (int i = 0; i < 5; i++)
            {
                using var chunk = new MemoryStream(payload, i * 1000, 1000);
                var res = await hydrated.StreamUploadAsync(activeId, "phone", null, i * 1000, 1000, chunk, false, default);
                Assert.True(res.Success, res.ErrorMessage);
            }

            // Neither prepare nor any of the 5 chunk writes should re-read the 50 stored session JSON files.
            Assert.Equal(readsAfterStartup, hydrated.SessionReadCount);
            Assert.Equal(payload, await File.ReadAllBytesAsync(Path.Combine(_testInbound, "indexed.bin")));
        }

        [Fact]
        public async Task CleanOrphanedParts_DoesNotBlockOnActiveUpload_AndSkipsBusySession()
        {
            var idleId = Guid.NewGuid();
            var activeId = Guid.NewGuid();
            byte[] data = Enumerable.Range(0, 2048).Select(i => (byte)(i % 200)).ToArray();

            var idleMeta = new TransferService.UploadMetadata("inbound", "idle.bin", 64, new string('b', 64));
            var activeMeta = new TransferService.UploadMetadata("inbound", "active.bin", data.Length, CalcSha256(data));

            Assert.True((await _service.StreamUploadAsync(idleId, "phone", idleMeta, null, null, null, false, default)).Success);
            Assert.True((await _service.StreamUploadAsync(activeId, "phone", activeMeta, null, null, null, false, default)).Success);

            using var paused = new PausedReadStream(data);
            var activeUpload = _service.StreamUploadAsync(activeId, "phone", null, 0, data.Length, paused, false, default);
            await paused.ReadStarted.WaitAsync(TimeSpan.FromSeconds(5));

            // CleanOrphanedParts must return promptly without blocking on activeId, deleting only idleId.
            int cleaned = await Task.Run(() => _service.CleanOrphanedParts(TimeSpan.FromSeconds(-1)))
                .WaitAsync(TimeSpan.FromSeconds(2));
            Assert.Equal(1, cleaned);

            paused.Release();
            var done = await activeUpload.WaitAsync(TimeSpan.FromSeconds(5));
            Assert.True(done.Success, done.ErrorMessage);
            Assert.True(done.IsComplete);
            Assert.Equal(data, await File.ReadAllBytesAsync(Path.Combine(_testInbound, "active.bin")));
            Assert.Equal(0, _service.ActiveSessionLockCount);
        }

        [Fact]
        public async Task StreamingUpload_ConcurrentKeepBoth_SameFileName_PublishesDistinctFiles()
        {
            const int concurrentCount = 6;
            var sessions = new (Guid Id, byte[] Data, string Sha)[concurrentCount];

            for (int i = 0; i < concurrentCount; i++)
            {
                var id = Guid.NewGuid();
                byte[] data = Encoding.UTF8.GetBytes($"payload-for-upload-{i}-" + new string((char)('A' + i), 1024));
                string sha = CalcSha256(data);
                sessions[i] = (id, data, sha);

                var meta = new TransferService.UploadMetadata("inbound", "photo.jpg", data.Length, null, "keepBoth", 0, LateDigest: true);
                Assert.True((await _service.StreamUploadAsync(id, $"phone-{i}", meta, null, null, null, false, default)).Success);

                using var body = new MemoryStream(data);
                var wrote = await _service.StreamUploadAsync(id, $"phone-{i}", null, 0, data.Length, body, false, default);
                Assert.True(wrote.Success, wrote.ErrorMessage);
                Assert.True(wrote.AwaitingDigest);
            }

            // Release all finalizations simultaneously so they race into ResolveConflict + File.Move.
            var startGate = new TaskCompletionSource<bool>(TaskCreationOptions.RunContinuationsAsynchronously);
            var tasks = sessions.Select((s, i) => Task.Run(async () =>
            {
                await startGate.Task;
                return await _service.FinalizeStreamUploadAsync(s.Id, $"phone-{i}", s.Sha, default);
            })).ToArray();

            startGate.SetResult(true);
            var results = await Task.WhenAll(tasks);

            Assert.All(results, r =>
            {
                Assert.True(r.Success, r.ErrorMessage);
                Assert.True(r.IsComplete);
            });

            var publishedNames = results.Select(r => r.FileName!).ToArray();
            Assert.Equal(concurrentCount, publishedNames.Distinct(StringComparer.OrdinalIgnoreCase).Count());

            for (int i = 0; i < concurrentCount; i++)
            {
                var filePath = Path.Combine(_testInbound, results[i].FileName!);
                Assert.True(File.Exists(filePath));
                Assert.Equal(sessions[i].Data, await File.ReadAllBytesAsync(filePath));
            }

            Assert.Equal(0, _service.ActiveSessionLockCount);
        }

        [Fact]
        public async Task ListFilesAsync_ColdDirectory_HashesConcurrentlyWithBoundedParallelismAndPreservesOrder()
        {
            const int fileCount = 8;
            var expectedNames = new List<string>();
            for (int i = fileCount - 1; i >= 0; i--)
            {
                string name = $"file-{i:D2}.bin";
                expectedNames.Add(name);
                await File.WriteAllBytesAsync(Path.Combine(_testOutbound, name), Encoding.UTF8.GetBytes($"payload-{i}"));
            }

            int active = 0;
            int peakConcurrency = 0;
            int maxAllowed = Math.Clamp(Environment.ProcessorCount, 2, 4);

            _service.HashComputerOverride = async (path, ct) =>
            {
                int current = Interlocked.Increment(ref active);
                int prevPeak;
                do
                {
                    prevPeak = Volatile.Read(ref peakConcurrency);
                    if (current <= prevPeak) break;
                }
                while (Interlocked.CompareExchange(ref peakConcurrency, current, prevPeak) != prevPeak);

                try
                {
                    await Task.Delay(35, ct);
                    return await TransferService.ComputeFileSha256Async(path, ct);
                }
                finally
                {
                    Interlocked.Decrement(ref active);
                }
            };

            var items = (await _service.ListFilesAsync("outbound", "pixel9")).ToList();

            Assert.Equal(fileCount, items.Count);
            Assert.Equal(expectedNames.OrderBy(n => n, StringComparer.OrdinalIgnoreCase), items.Select(i => i.Name));
            Assert.True(peakConcurrency >= 2, $"Expected parallel hashing (peak >= 2), got {peakConcurrency}.");
            Assert.InRange(peakConcurrency, 2, maxAllowed);
            Assert.Equal(fileCount, _service.HashComputeCount);
            Assert.Equal(fileCount, _service.HashCacheCount);
        }

        [Fact]
        public async Task ListFilesAsync_WhenCancelledMidway_AbortsWithoutPoisoningCache()
        {
            for (int i = 0; i < 6; i++)
            {
                await File.WriteAllBytesAsync(Path.Combine(_testOutbound, $"cancel-{i}.bin"), Encoding.UTF8.GetBytes($"data-{i}"));
            }

            using var cts = new CancellationTokenSource();
            int started = 0;

            _service.HashComputerOverride = async (path, ct) =>
            {
                if (Interlocked.Increment(ref started) >= 2)
                {
                    cts.Cancel();
                }
                await Task.Delay(500, ct);
                return await TransferService.ComputeFileSha256Async(path, ct);
            };

            await Assert.ThrowsAnyAsync<OperationCanceledException>(
                () => _service.ListFilesAsync("outbound", "pixel9", cts.Token));

            // Subsequent listing with normal hashing succeeds cleanly with all 6 entries.
            _service.HashComputerOverride = null;
            var items = (await _service.ListFilesAsync("outbound", "pixel9")).ToList();
            Assert.Equal(6, items.Count);
            Assert.Equal(6, _service.HashCacheCount);
        }

        [Fact]
        public void OpenFileOnPc_AllowsSafeDocument_BlocksDangerousExtensionsAndTraversal()
        {
            string pdfPath = Path.Combine(_testOutbound, "manual.pdf");
            string exePath = Path.Combine(_testOutbound, "script.bat");
            string lnkPath = Path.Combine(_testOutbound, "shortcut.lnk");
            string unknownPath = Path.Combine(_testOutbound, "archive.xyz");
            File.WriteAllText(pdfPath, "%PDF-1.7");
            File.WriteAllText(exePath, "echo hi");
            File.WriteAllText(lnkPath, "lnk");
            File.WriteAllText(unknownPath, "data");

            string? launchedPath = null;
            _service.OpenFileLauncherOverride = p => { launchedPath = p; return true; };

            var ok = _service.OpenFileOnPc("outbound", "manual.pdf", "pixel9");
            Assert.True(ok.Success, ok.ErrorMessage);
            Assert.Equal(Path.GetFullPath(pdfPath), launchedPath);
            Assert.Equal("manual.pdf", ok.FileName);

            var blockedBat = _service.OpenFileOnPc("outbound", "script.bat", "pixel9");
            Assert.False(blockedBat.Success);
            Assert.Equal("BLOCKED_EXTENSION", blockedBat.ErrorCode);

            var blockedLnk = _service.OpenFileOnPc("outbound", "shortcut.lnk", "pixel9");
            Assert.False(blockedLnk.Success);
            Assert.Equal("BLOCKED_EXTENSION", blockedLnk.ErrorCode);

            var unsupported = _service.OpenFileOnPc("outbound", "archive.xyz", "pixel9");
            Assert.False(unsupported.Success);
            Assert.Equal("EXTENSION_NOT_ALLOWED", unsupported.ErrorCode);

            var traversal = _service.OpenFileOnPc("outbound", "../inbound/manual.pdf", "pixel9");
            Assert.False(traversal.Success);
            Assert.Equal("PATH_TRAVERSAL", traversal.ErrorCode);
        }

        [Fact]
        public async Task GetThumbnailAsync_CachesValidPng_RejectsCorruptAndNonImage()
        {
            // Minimal valid 1x1 PNG
            byte[] pngBytes = Convert.FromBase64String(
                "iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mNk+M9QDwADhgGAWjR9awAAAABJRU5ErkJggg==");
            await File.WriteAllBytesAsync(Path.Combine(_testOutbound, "pixel.png"), pngBytes);
            await File.WriteAllTextAsync(Path.Combine(_testOutbound, "corrupt.png"), "not-a-png");
            await File.WriteAllTextAsync(Path.Combine(_testOutbound, "notes.txt"), "hello");

            var first = await _service.GetThumbnailAsync("outbound", "pixel.png", 9999);
            Assert.True(first.Success, first.ErrorMessage);
            Assert.False(first.FromCache);
            Assert.NotNull(first.Bytes);
            Assert.NotEmpty(first.ETag!);

            var second = await _service.GetThumbnailAsync("outbound", "pixel.png", 512);
            Assert.True(second.Success);
            Assert.True(second.FromCache);
            Assert.Equal(first.ETag, second.ETag);

            var corrupt = await _service.GetThumbnailAsync("outbound", "corrupt.png", 128);
            Assert.False(corrupt.Success);
            Assert.Equal("INVALID_IMAGE", corrupt.ErrorCode);

            var nonImage = await _service.GetThumbnailAsync("outbound", "notes.txt", 128);
            Assert.False(nonImage.Success);
            Assert.Equal("UNSUPPORTED_IMAGE_FORMAT", nonImage.ErrorCode);
        }

        [Fact]
        public void CopyAndMoveBatch_HandlesCrossRootCopy_BlocksOutboundMove_ConflictPolicies_AndSelfNesting()
        {
            Directory.CreateDirectory(Path.Combine(_testOutbound, "docs"));
            File.WriteAllText(Path.Combine(_testOutbound, "docs", "report.txt"), "outbound-v1");
            Directory.CreateDirectory(Path.Combine(_testInbound, "dest"));
            Directory.CreateDirectory(Path.Combine(_testInbound, "folderA", "sub"));
            File.WriteAllText(Path.Combine(_testInbound, "folderA", "sub", "item.txt"), "nested");

            // Copy from read-only outbound to writable inbound/dest succeeds
            var copyRes = _service.CopyBatch("inbound", "outbound", new[] { "docs/report.txt" }, "dest", "fail", "pixel9");
            Assert.Equal(1, copyRes.Succeeded);
            Assert.Equal(0, copyRes.Failed);
            Assert.True(File.Exists(Path.Combine(_testInbound, "dest", "report.txt")));
            Assert.True(File.Exists(Path.Combine(_testOutbound, "docs", "report.txt")));

            // Conflict policy 'fail' rejects duplicate
            var failDup = _service.CopyBatch("inbound", "outbound", new[] { "docs/report.txt" }, "dest", "fail", "pixel9");
            Assert.Equal(0, failDup.Succeeded);
            Assert.Equal(1, failDup.Failed);
            Assert.Equal("ALREADY_EXISTS", failDup.Results[0].ErrorCode);

            // Conflict policy 'keepBoth' creates report (1).txt
            var keepBoth = _service.CopyBatch("inbound", "outbound", new[] { "docs/report.txt" }, "dest", "keepBoth", "pixel9");
            Assert.Equal(1, keepBoth.Succeeded);
            Assert.Equal("dest/report (1).txt", keepBoth.Results[0].DestinationPath);
            Assert.True(File.Exists(Path.Combine(_testInbound, "dest", "report (1).txt")));

            // Conflict policy 'replace' overwrites existing file
            File.WriteAllText(Path.Combine(_testOutbound, "docs", "report.txt"), "outbound-v2");
            var replace = _service.CopyBatch("inbound", "outbound", new[] { "docs/report.txt" }, "dest", "replace", "pixel9");
            Assert.Equal(1, replace.Succeeded);
            Assert.Equal("outbound-v2", File.ReadAllText(Path.Combine(_testInbound, "dest", "report.txt")));

            // Move from read-only outbound is rejected
            var moveOutbound = _service.MoveBatch("inbound", "outbound", new[] { "docs/report.txt" }, "dest", "fail", "pixel9");
            Assert.Equal("INVALID_ROOT", moveOutbound.ErrorCode);

            // Moving a folder into its own subdirectory is rejected with INVALID_DESTINATION
            var selfNest = _service.MoveBatch("inbound", "inbound", new[] { "folderA" }, "folderA/sub", "fail", "pixel9");
            Assert.Equal(0, selfNest.Succeeded);
            Assert.Equal(1, selfNest.Failed);
            Assert.Equal("INVALID_DESTINATION", selfNest.Results[0].ErrorCode);

            // Valid move inside inbound removes source and places at destination
            var validMove = _service.MoveBatch("inbound", "inbound", new[] { "folderA" }, "dest", "fail", "pixel9");
            Assert.Equal(1, validMove.Succeeded);
            Assert.False(Directory.Exists(Path.Combine(_testInbound, "folderA")));
            Assert.True(File.Exists(Path.Combine(_testInbound, "dest", "folderA", "sub", "item.txt")));
        }

        [Fact]
        public void MoveBatch_CrossVolumeFolderWithBlockedExtension_PreservesSourceAndExistingDestination()
        {
            string sourceDir = Path.Combine(_testInbound, "pkg");
            Directory.CreateDirectory(Path.Combine(sourceDir, "bin"));
            File.WriteAllText(Path.Combine(sourceDir, "readme.txt"), "keep-me");
            File.WriteAllText(Path.Combine(sourceDir, "bin", "tool.exe"), "blocked-binary");

            string destParent = Path.Combine(_testInbound, "dest");
            Directory.CreateDirectory(destParent);

            _service.MoveDirectoryOverride = (_, _) => throw new IOException("Simulated cross-volume move");

            var res = _service.MoveBatch("inbound", "inbound", new[] { "pkg" }, "dest", "fail", "pixel9");
            Assert.Equal(0, res.Succeeded);
            Assert.Equal(1, res.Failed);
            Assert.Equal("BLOCKED_EXTENSION", res.Results[0].ErrorCode);

            // Source and all its contents must remain untouched; no partial destination created.
            Assert.True(Directory.Exists(sourceDir));
            Assert.Equal("keep-me", File.ReadAllText(Path.Combine(sourceDir, "readme.txt")));
            Assert.Equal("blocked-binary", File.ReadAllText(Path.Combine(sourceDir, "bin", "tool.exe")));
            Assert.False(Directory.Exists(Path.Combine(destParent, "pkg")));

            // With conflict policy 'replace', existing destination must also be preserved when move is rejected.
            string existingDest = Path.Combine(destParent, "pkg");
            Directory.CreateDirectory(existingDest);
            File.WriteAllText(Path.Combine(existingDest, "existing.txt"), "original-dest");

            var replaceRes = _service.MoveBatch("inbound", "inbound", new[] { "pkg" }, "dest", "replace", "pixel9");
            Assert.Equal(0, replaceRes.Succeeded);
            Assert.Equal(1, replaceRes.Failed);
            Assert.Equal("BLOCKED_EXTENSION", replaceRes.Results[0].ErrorCode);
            Assert.True(Directory.Exists(sourceDir));
            Assert.True(File.Exists(Path.Combine(sourceDir, "bin", "tool.exe")));
            Assert.Equal("original-dest", File.ReadAllText(Path.Combine(existingDest, "existing.txt")));
        }

        [Fact]
        public void MoveBatch_CrossVolumeFolderWithTempFileOrSymlink_PreservesSourceWithoutDeleting()
        {
            string tempFolder = Path.Combine(_testInbound, "with_temp");
            Directory.CreateDirectory(tempFolder);
            File.WriteAllText(Path.Combine(tempFolder, "doc.txt"), "important");
            File.WriteAllText(Path.Combine(tempFolder, "upload.part"), "in-progress");

            string destParent = Path.Combine(_testInbound, "dest");
            Directory.CreateDirectory(destParent);

            _service.MoveDirectoryOverride = (_, _) => throw new IOException("Simulated cross-volume move");

            var tempRes = _service.MoveBatch("inbound", "inbound", new[] { "with_temp" }, "dest", "fail", "pixel9");
            Assert.Equal(0, tempRes.Succeeded);
            Assert.Equal(1, tempRes.Failed);
            Assert.Equal("ACCESS_DENIED", tempRes.Results[0].ErrorCode);
            Assert.True(File.Exists(Path.Combine(tempFolder, "doc.txt")));
            Assert.True(File.Exists(Path.Combine(tempFolder, "upload.part")));
            Assert.False(Directory.Exists(Path.Combine(destParent, "with_temp")));

            // Also verify symlinks (reparse points) inside the folder are never deleted on cross-volume move.
            string linkFolder = Path.Combine(_testInbound, "with_link");
            Directory.CreateDirectory(linkFolder);
            string targetFile = Path.Combine(_testBaseDir, "outside.txt");
            File.WriteAllText(targetFile, "outside-content");
            File.WriteAllText(Path.Combine(linkFolder, "normal.txt"), "normal-content");

            string symlinkPath = Path.Combine(linkFolder, "shortcut.txt");
            bool symlinkCreated = false;
            try
            {
                File.CreateSymbolicLink(symlinkPath, targetFile);
                symlinkCreated = true;
            }
            catch (IOException) { }
            catch (UnauthorizedAccessException) { }

            if (symlinkCreated)
            {
                var linkRes = _service.MoveBatch("inbound", "inbound", new[] { "with_link" }, "dest", "fail", "pixel9");
                Assert.Equal(0, linkRes.Succeeded);
                Assert.Equal(1, linkRes.Failed);
                Assert.Equal("ACCESS_DENIED", linkRes.Results[0].ErrorCode);
                Assert.True(File.Exists(Path.Combine(linkFolder, "normal.txt")));
                Assert.True(File.Exists(symlinkPath));
                Assert.False(Directory.Exists(Path.Combine(destParent, "with_link")));
            }

            string dirLinkFolder = Path.Combine(_testInbound, "with_dir_link");
            Directory.CreateDirectory(dirLinkFolder);
            string outsideDir = Path.Combine(_testBaseDir, "outside_dir");
            Directory.CreateDirectory(outsideDir);
            File.WriteAllText(Path.Combine(outsideDir, "secret.txt"), "outside-dir");
            File.WriteAllText(Path.Combine(dirLinkFolder, "keep.txt"), "keep-content");

            string dirSymlinkPath = Path.Combine(dirLinkFolder, "linked_sub");
            bool dirSymlinkCreated = false;
            try
            {
                Directory.CreateSymbolicLink(dirSymlinkPath, outsideDir);
                dirSymlinkCreated = true;
            }
            catch (IOException) { }
            catch (UnauthorizedAccessException) { }

            if (dirSymlinkCreated)
            {
                var dirLinkRes = _service.MoveBatch("inbound", "inbound", new[] { "with_dir_link" }, "dest", "fail", "pixel9");
                Assert.Equal(0, dirLinkRes.Succeeded);
                Assert.Equal(1, dirLinkRes.Failed);
                Assert.Equal("ACCESS_DENIED", dirLinkRes.Results[0].ErrorCode);
                Assert.True(File.Exists(Path.Combine(dirLinkFolder, "keep.txt")));
                Assert.True(Directory.Exists(dirSymlinkPath));
                Assert.False(Directory.Exists(Path.Combine(destParent, "with_dir_link")));
            }
        }

        [Fact]
        public void MoveBatch_CrossVolumeCleanFolder_CopiesAllFilesAndRemovesSource()
        {
            string sourceDir = Path.Combine(_testInbound, "clean_dir");
            Directory.CreateDirectory(Path.Combine(sourceDir, "nested", "empty_sub"));
            File.WriteAllText(Path.Combine(sourceDir, "a.txt"), "alpha");
            File.WriteAllText(Path.Combine(sourceDir, "nested", "b.txt"), "beta");

            string destParent = Path.Combine(_testInbound, "dest");
            Directory.CreateDirectory(destParent);

            _service.MoveDirectoryOverride = (_, _) => throw new IOException("Simulated cross-volume move");

            var res = _service.MoveBatch("inbound", "inbound", new[] { "clean_dir" }, "dest", "fail", "pixel9");
            Assert.Equal(1, res.Succeeded);
            Assert.Equal(0, res.Failed);
            Assert.False(Directory.Exists(sourceDir));
            Assert.Equal("alpha", File.ReadAllText(Path.Combine(destParent, "clean_dir", "a.txt")));
            Assert.Equal("beta", File.ReadAllText(Path.Combine(destParent, "clean_dir", "nested", "b.txt")));
            Assert.True(Directory.Exists(Path.Combine(destParent, "clean_dir", "nested", "empty_sub")));
        }

        [Fact]
        public void TransfersController_MutatingNewEndpoints_RequireFullControlPolicy()
        {
            var type = typeof(TransfersController);
            foreach (var methodName in new[] { nameof(TransfersController.OpenFileOnPc), nameof(TransfersController.CopyBatch), nameof(TransfersController.MoveBatch) })
            {
                var method = type.GetMethod(methodName);
                Assert.NotNull(method);
                var attr = method!.GetCustomAttributes(typeof(Microsoft.AspNetCore.Authorization.AuthorizeAttribute), inherit: true)
                    .OfType<Microsoft.AspNetCore.Authorization.AuthorizeAttribute>()
                    .FirstOrDefault();
                Assert.NotNull(attr);
                Assert.Equal(Command.Auth.AuthPolicies.FullControl, attr!.Policy);
            }
        }
    }
}
