using System;
using System.IO;
using System.Linq;
using System.Security.Cryptography;
using System.Text;
using System.Threading.Tasks;
using Command.Services;
using Microsoft.Extensions.Logging.Abstractions;
using Xunit;

namespace Command.Tests
{
    public class TransferServiceTests : IDisposable
    {
        private readonly string _testBaseDir;
        private readonly string _testInbound;
        private readonly string _testOutbound;
        private readonly JobHistoryService _jobHistoryService;
        private readonly TransferService _service;

        public TransferServiceTests()
        {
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
            catch { }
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
        public void ListFiles_SomenteOutbound_DevolveItens()
        {
            File.WriteAllText(Path.Combine(_testOutbound, "dados.csv"), "id,nome\n1,Alpha");
            File.WriteAllText(Path.Combine(_testOutbound, "imagem.png"), "fake png bytes");
            File.WriteAllText(Path.Combine(_testOutbound, "lixo.tmp"), "ignorar");

            var items = _service.ListFiles("outbound", "pixel9").ToList();
            Assert.Equal(2, items.Count);
            Assert.Contains(items, i => i.Name == "dados.csv");
            Assert.Contains(items, i => i.Name == "imagem.png");
            Assert.DoesNotContain(items, i => i.Name.EndsWith(".tmp"));

            Assert.Throws<InvalidOperationException>(() => _service.ListFiles("inbound", "pixel9"));
        }

        [Fact]
        public void Download_Sucesso_DevolveStreamEHeaders()
        {
            byte[] content = Encoding.UTF8.GetBytes("Arquivo pronto para exportacao ao Android.");
            string targetFile = Path.Combine(_testOutbound, "export.json");
            File.WriteAllBytes(targetFile, content);

            var result = _service.GetFileForDownload("outbound", "export.json", "pixel9");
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
        public void Download_ArquivoNaoExiste_RetornaNotFound()
        {
            var result = _service.GetFileForDownload("outbound", "inexistente.txt", "pixel9");
            Assert.False(result.Success);
            Assert.Equal("FILE_NOT_FOUND", result.ErrorCode);
        }

        [Fact]
        public void Download_PathTraversal_Rejeita()
        {
            var result = _service.GetFileForDownload("outbound", "../fora.txt", "pixel9");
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
        public void Download_Fatiado_DevolveTrechoCorreto()
        {
            byte[] content = Encoding.UTF8.GetBytes("0123456789ABCDEFGHIJKLMNOPQRSTUVWXYZ");
            string targetFile = Path.Combine(_testOutbound, "fatiado.txt");
            File.WriteAllBytes(targetFile, content);

            // Offset 10, length 15 -> "ABCDEFGHIJKLMNOP" (15 bytes)
            var res = _service.GetFileForDownload("outbound", "fatiado.txt", "pixel9", offset: 10, length: 15);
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
        public void Download_OffsetInvalido_RetornaErro()
        {
            byte[] content = Encoding.UTF8.GetBytes("dados");
            string targetFile = Path.Combine(_testOutbound, "range_test.txt");
            File.WriteAllBytes(targetFile, content);

            var res = _service.GetFileForDownload("outbound", "range_test.txt", "pixel9", offset: 100, length: 10);
            Assert.False(res.Success);
            Assert.Equal("INVALID_RANGE", res.ErrorCode);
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
    }
}
