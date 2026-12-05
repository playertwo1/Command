using System;
using System.IO;
using System.Linq;
using System.Security.Cryptography;
using System.Text.Json;
using System.Threading;
using System.Threading.Tasks;
using Command.Models;

namespace Command.Services;

public partial class TransferService
{
    public const int StreamingBlockSize = 4 * 1024 * 1024;
    private const long DiskReserve = 64L * 1024 * 1024;
    private static readonly TimeSpan SessionLifetime = TimeSpan.FromHours(24);
    private readonly SemaphoreSlim _streamingGate = new(1);
    private string SessionDirectory => Path.Combine(_outboundRoot, "..", "upload-sessions");

    public sealed record UploadMetadata(string RootId, string FileName, long TotalSize, string Sha256,
        string? ConflictPolicy = null, long ConfirmedOffset = 0);

    private sealed record UploadSession(UploadMetadata Metadata, string Owner, string Root,
        DateTime Updated, long Offset, string? PublishedName = null);

    private string SessionPath(Guid id) => Path.Combine(SessionDirectory, id.ToString("N") + ".json");
    private static string PartPath(string root, Guid id) => Path.Combine(root, $".command-{id:N}.uploading");

    private UploadSession? ReadSession(Guid id)
    {
        var path = SessionPath(id);
        return File.Exists(path) ? JsonSerializer.Deserialize<UploadSession>(File.ReadAllText(path)) : null;
    }

    private void SaveSession(Guid id, UploadSession session)
    {
        Directory.CreateDirectory(SessionDirectory);
        var path = SessionPath(id);
        var pending = path + ".tmp";
        File.WriteAllText(pending, JsonSerializer.Serialize(session));
        File.Move(pending, path, overwrite: true);
    }

    private static bool IsSafeRoot(string root)
    {
        for (DirectoryInfo? dir = new(root); dir != null; dir = dir.Parent)
        {
            if (!dir.Exists || (dir.Attributes & FileAttributes.ReparsePoint) != 0) return false;
        }
        return true;
    }

    private void DeleteSession(Guid id, UploadSession session)
    {
        if (session.PublishedName == null && IsSafeRoot(session.Root))
            File.Delete(PartPath(session.Root, id));
        File.Delete(SessionPath(id));
    }

    private int ExpireSessions(DateTime cutoff)
    {
        if (!Directory.Exists(SessionDirectory)) return 0;
        int count = 0;
        foreach (var path in Directory.EnumerateFiles(SessionDirectory, "*.json"))
        {
            if (!Guid.TryParseExact(Path.GetFileNameWithoutExtension(path), "N", out var id)) continue;
            var session = ReadSession(id);
            if (session != null && session.Updated < cutoff)
            {
                DeleteSession(id, session);
                count++;
            }
        }
        return count;
    }

    private bool HasCapacity(string root, long totalSize, long needed, Guid current)
    {
        var volume = Path.GetPathRoot(root)!;
        var drive = new DriveInfo(volume);
        if (drive.DriveFormat.Equals("FAT32", StringComparison.OrdinalIgnoreCase) && totalSize >= (1L << 32))
            return false;

        long available = drive.AvailableFreeSpace - DiskReserve;
        foreach (var path in Directory.EnumerateFiles(SessionDirectory, "*.json"))
        {
            if (!Guid.TryParseExact(Path.GetFileNameWithoutExtension(path), "N", out var id) || id == current)
                continue;
            var session = ReadSession(id);
            if (session is { PublishedName: null } &&
                string.Equals(Path.GetPathRoot(session.Root), volume, StringComparison.OrdinalIgnoreCase))
            {
                available -= Math.Min(Math.Max(0, available), session.Metadata.TotalSize - session.Offset);
            }
        }
        return available >= needed;
    }

    private static ChunkUploadResult Failure(string code, string message) =>
        new() { ErrorCode = code, ErrorMessage = message };

    private static ChunkUploadResult Confirmed(Guid id, UploadSession session) => new()
    {
        Success = true,
        UploadId = id.ToString("D"),
        FileName = session.PublishedName ?? session.Metadata.FileName,
        BytesReceived = session.Offset,
        IsComplete = session.PublishedName != null,
    };

    public async Task<ChunkUploadResult> StreamUploadAsync(Guid id, string owner, UploadMetadata? metadata,
        long? offset, long? contentLength, Stream? body, bool cancel, CancellationToken cancellation)
    {
        await _streamingGate.WaitAsync(cancellation);
        try
        {
            ExpireSessions(DateTime.UtcNow - SessionLifetime);
            var session = ReadSession(id);
            if (session != null && !string.Equals(session.Owner, owner, StringComparison.Ordinal))
                return Failure("SESSION_EXPIRED", "Sessão inexistente ou expirada.");

            if (cancel)
            {
                if (session != null) DeleteSession(id, session);
                return new ChunkUploadResult { Success = true };
            }

            if (metadata != null)
            {
                if (metadata.TotalSize < 0 || metadata.Sha256 == null || metadata.Sha256.Length != 64 ||
                    !metadata.Sha256.All(Uri.IsHexDigit))
                    return Failure("INVALID_METADATA", "Tamanho ou SHA-256 inválido.");

                if (metadata.ConfirmedOffset < 0 || metadata.ConfirmedOffset > metadata.TotalSize)
                    return Failure("INVALID_METADATA", "O progresso informado é inválido.");
                if (metadata.ConfirmedOffset > (session?.Offset ?? 0))
                    return Failure("SESSION_EXPIRED", "A sessão expirou. Tente novamente para iniciar do começo.");

                var validation = ValidateFileName(metadata.FileName);
                if (!validation.IsValid) return Failure(validation.ErrorCode, validation.ErrorMessage);
                metadata = metadata with { FileName = validation.CleanFileName, Sha256 = metadata.Sha256.ToLowerInvariant(), ConfirmedOffset = 0 };
                if (session != null && session.Metadata != metadata)
                    return Failure("SOURCE_CHANGED", "O arquivo ou destino mudou. Inicie uma nova sessão.");

                if (session == null)
                {
                    var resolved = ResolveUploadRoot(metadata.RootId);
                    if (resolved == null || !IsSafeRoot(resolved))
                        return Failure("DESTINATION_EXPIRED", "O destino deixou de estar autorizado.");
                    var root = Path.GetFullPath(resolved);
                    var target = Path.Combine(root, metadata.FileName);
                    if (File.Exists(target) && !IsConflictPolicy(metadata.ConflictPolicy))
                        return Failure("FILE_ALREADY_EXISTS", "Já existe um arquivo com esse nome no destino.");

                    Directory.CreateDirectory(SessionDirectory);
                    if (!HasCapacity(root, metadata.TotalSize, metadata.TotalSize, id))
                        return Failure("NO_SPACE", "Espaço insuficiente ou tamanho incompatível com o disco de destino.");

                    var part = PartPath(root, id);
                    using (File.Open(part, FileMode.CreateNew, FileAccess.Write, FileShare.None)) { }
                    session = new UploadSession(metadata, owner, root, DateTime.UtcNow, 0);
                    try
                    {
                        cancellation.ThrowIfCancellationRequested();
                        SaveSession(id, session);
                    }
                    catch { File.Delete(part); throw; }
                }
            }

            if (session == null) return Failure("SESSION_EXPIRED", "Sessão inexistente ou expirada.");
            var authorizedRoot = ResolveUploadRoot(session.Metadata.RootId);
            if (authorizedRoot == null || !IsSafeRoot(authorizedRoot) ||
                !string.Equals(Path.GetFullPath(authorizedRoot), session.Root, StringComparison.OrdinalIgnoreCase))
                return Failure("DESTINATION_EXPIRED", "O destino deixou de estar autorizado.");

            if (body == null || session.PublishedName != null) return Confirmed(id, session);

            long remaining = session.Metadata.TotalSize - session.Offset;
            if (offset != session.Offset || contentLength is null or < 0 or > StreamingBlockSize ||
                contentLength > remaining || (contentLength == 0 && remaining != 0))
                return Failure("INVALID_CHUNK_OFFSET", "Offset ou tamanho de bloco inválido. Tente retomar o envio.");

            if (!HasCapacity(session.Root, session.Metadata.TotalSize, remaining, id))
                return Failure("NO_SPACE", "Espaço insuficiente no disco de destino.");

            var partPath = PartPath(session.Root, id);
            if (!File.Exists(partPath) || (File.GetAttributes(partPath) & FileAttributes.ReparsePoint) != 0)
                return Failure("SESSION_EXPIRED", "O arquivo temporário da sessão está indisponível.");

            using (var file = new FileStream(partPath, FileMode.Open, FileAccess.Write, FileShare.None, 65536, useAsync: true))
            {
                if (file.Length < session.Offset)
                    return Failure("SESSION_EXPIRED", "O arquivo temporário da sessão foi alterado.");

                // Após desconexão ou queda do processo, descarte bytes ainda não confirmados.
                file.SetLength(session.Offset);
                file.Position = session.Offset;
                var buffer = new byte[65536];
                long pending = contentLength.Value;
                while (pending > 0)
                {
                    int read = await body.ReadAsync(buffer.AsMemory(0, (int)Math.Min(pending, buffer.Length)), cancellation);
                    if (read == 0) return Failure("INCOMPLETE_CHUNK", "Bloco incompleto. Tente retomar o envio.");
                    await file.WriteAsync(buffer.AsMemory(0, read), cancellation);
                    pending -= read;
                }
                await file.FlushAsync(cancellation);
                file.Flush(flushToDisk: true);
            }

            session = session with { Offset = session.Offset + contentLength.Value, Updated = DateTime.UtcNow };
            if (session.Offset == session.Metadata.TotalSize)
            {
                using var hash = SHA256.Create();
                string computed;
                using (var file = File.OpenRead(partPath))
                    computed = Convert.ToHexString(await hash.ComputeHashAsync(file, cancellation));

                if (!string.Equals(computed, session.Metadata.Sha256, StringComparison.OrdinalIgnoreCase))
                {
                    DeleteSession(id, session);
                    return Failure("CHECKSUM_MISMATCH", "A integridade do arquivo não pôde ser confirmada.");
                }

                var target = ResolveConflict(Path.Combine(session.Root, session.Metadata.FileName), session.Metadata.ConflictPolicy);
                if (File.Exists(target) && session.Metadata.ConflictPolicy != "replace")
                    return Failure("FILE_ALREADY_EXISTS", "Já existe um arquivo com esse nome no destino.");

                cancellation.ThrowIfCancellationRequested();
                File.Move(partPath, target, session.Metadata.ConflictPolicy == "replace");
                session = session with { PublishedName = Path.GetFileName(target) };
                SaveSession(id, session);
                var job = _jobHistoryService.GetOrCreateJob(id.ToString("N"), "transfer.upload", session.PublishedName, owner, out _);
                _jobHistoryService.UpdateJob(job.Id, "succeeded");
            }
            else
            {
                SaveSession(id, session);
            }
            return Confirmed(id, session);
        }
        catch (IOException ex) when ((ex.HResult & 0xffff) is 39 or 112)
        {
            return Failure("NO_SPACE", "O disco de destino ficou sem espaço.");
        }
        catch (Exception ex) when (ex is IOException or UnauthorizedAccessException or JsonException)
        {
            return Failure("WRITE_FAILED", "Não foi possível acessar o armazenamento da transferência.");
        }
        finally
        {
            _streamingGate.Release();
        }
    }
}
