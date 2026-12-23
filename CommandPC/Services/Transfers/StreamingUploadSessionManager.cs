using System;
using System.Collections.Concurrent;
using System.Collections.Generic;
using System.IO;
using System.Linq;
using System.Security.Cryptography;
using System.Text.Json;
using System.Threading;
using System.Threading.Tasks;
using Command.Models;

namespace Command.Services.Transfers;

internal sealed class StreamingUploadSessionManager
{
    internal const int StreamingBlockSize = 4 * 1024 * 1024;
    private const long DiskReserve = 64L * 1024 * 1024;
    private static readonly TimeSpan SessionLifetime = TimeSpan.FromHours(24);

    private readonly string _sessionDirectory;
    private readonly IJobHistoryService _jobHistoryService;
    private readonly Func<string, string?> _resolveUploadRoot;

    private readonly ConcurrentDictionary<Guid, SessionLock> _sessionLocks = new();
    private readonly ConcurrentDictionary<string, object> _directoryPublishLocks = new(StringComparer.OrdinalIgnoreCase);
    private readonly object _metadataLock = new();
    private readonly Dictionary<Guid, UploadSession> _sessionIndex = new();
    private DateTime _lastExpirationCheckUtc = DateTime.MinValue;
    private int _sessionReadCount;

    public StreamingUploadSessionManager(
        string sessionDirectory,
        IJobHistoryService jobHistoryService,
        Func<string, string?> resolveUploadRoot)
    {
        _sessionDirectory = sessionDirectory;
        _jobHistoryService = jobHistoryService;
        _resolveUploadRoot = resolveUploadRoot;
    }

    internal TimeSpan ExpirationCheckInterval { get; set; } = TimeSpan.FromMinutes(1);
    internal int ActiveSessionLockCount => _sessionLocks.Count;
    internal int SessionReadCount => Volatile.Read(ref _sessionReadCount);

    private sealed class SessionLock
    {
        public SemaphoreSlim Gate { get; } = new(1, 1);
        public int RefCount;
    }

    private readonly struct SessionLockLease : IDisposable
    {
        private readonly StreamingUploadSessionManager? _owner;
        private readonly Guid _id;
        private readonly SessionLock? _entry;

        public SessionLockLease(StreamingUploadSessionManager owner, Guid id, SessionLock entry)
        {
            _owner = owner;
            _id = id;
            _entry = entry;
        }

        public void Dispose()
        {
            if (_owner != null && _entry != null)
                _owner.ReleaseSessionLock(_id, _entry);
        }
    }

    private async Task<SessionLockLease> AcquireSessionLockAsync(Guid id, CancellationToken cancellation)
    {
        SessionLock entry;
        lock (_sessionLocks)
        {
            entry = _sessionLocks.GetOrAdd(id, static _ => new SessionLock());
            entry.RefCount++;
        }

        try
        {
            await entry.Gate.WaitAsync(cancellation);
            return new SessionLockLease(this, id, entry);
        }
        catch
        {
            ReleaseSessionLockRef(id, entry);
            throw;
        }
    }

    private bool TryAcquireSessionLock(Guid id, out SessionLockLease lease)
    {
        SessionLock entry;
        lock (_sessionLocks)
        {
            entry = _sessionLocks.GetOrAdd(id, static _ => new SessionLock());
            entry.RefCount++;
        }

        if (!entry.Gate.Wait(0))
        {
            ReleaseSessionLockRef(id, entry);
            lease = default;
            return false;
        }

        lease = new SessionLockLease(this, id, entry);
        return true;
    }

    private void ReleaseSessionLock(Guid id, SessionLock entry)
    {
        entry.Gate.Release();
        ReleaseSessionLockRef(id, entry);
    }

    private void ReleaseSessionLockRef(Guid id, SessionLock entry)
    {
        bool shouldDispose = false;
        lock (_sessionLocks)
        {
            entry.RefCount--;
            if (entry.RefCount == 0)
            {
                _sessionLocks.TryRemove(new KeyValuePair<Guid, SessionLock>(id, entry));
                shouldDispose = true;
            }
        }

        if (shouldDispose)
            entry.Gate.Dispose();
    }

    private object GetDirectoryPublishLock(string root)
    {
        var key = Path.GetFullPath(root).TrimEnd(Path.DirectorySeparatorChar, Path.AltDirectorySeparatorChar);
        return _directoryPublishLocks.GetOrAdd(key, static _ => new object());
    }

    private sealed record UploadSession(TransferService.UploadMetadata Metadata, string Owner, string Root,
        DateTime Updated, long Offset, string? PublishedName = null, string? PendingName = null);

    private string SessionPath(Guid id) => Path.Combine(_sessionDirectory, id.ToString("N") + ".json");
    private static string PartPath(string root, Guid id) => Path.Combine(root, $".command-{id:N}.uploading");

    internal void HydrateSessionIndex()
    {
        if (!Directory.Exists(_sessionDirectory)) return;

        var loaded = new Dictionary<Guid, UploadSession>();
        foreach (var path in Directory.EnumerateFiles(_sessionDirectory, "*.json"))
        {
            if (!Guid.TryParseExact(Path.GetFileNameWithoutExtension(path), "N", out var id)) continue;
            try
            {
                var session = ReadSession(id);
                if (session != null)
                    loaded[id] = session;
            }
            catch (Exception ex) when (ex is IOException or UnauthorizedAccessException or JsonException)
            {
                // Ignora sessões corrompidas ou ilegíveis na inicialização.
            }
        }

        lock (_metadataLock)
        {
            foreach (var (id, session) in loaded)
                _sessionIndex[id] = session;
            _lastExpirationCheckUtc = DateTime.UtcNow;
        }
    }

    private UploadSession? ReadSession(Guid id)
    {
        var path = SessionPath(id);
        if (!File.Exists(path)) return null;
        Interlocked.Increment(ref _sessionReadCount);
        return JsonSerializer.Deserialize<UploadSession>(File.ReadAllText(path));
    }

    private UploadSession? GetSession(Guid id)
    {
        lock (_metadataLock)
        {
            if (_sessionIndex.TryGetValue(id, out var cached))
                return cached;
        }

        var loaded = ReadSession(id);
        if (loaded != null)
        {
            lock (_metadataLock)
            {
                _sessionIndex[id] = loaded;
            }
        }
        return loaded;
    }

    private void SaveSession(Guid id, UploadSession session)
    {
        Directory.CreateDirectory(_sessionDirectory);
        var path = SessionPath(id);
        var pending = path + ".tmp";
        File.WriteAllText(pending, JsonSerializer.Serialize(session));
        File.Move(pending, path, overwrite: true);
        lock (_metadataLock)
        {
            _sessionIndex[id] = session;
        }
    }

    private void RemoveSessionFromIndex(Guid id)
    {
        lock (_metadataLock)
        {
            _sessionIndex.Remove(id);
        }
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
        if (Directory.Exists(_sessionDirectory))
            File.Delete(SessionPath(id));
        RemoveSessionFromIndex(id);
    }

    private void MaybeExpireSessions()
    {
        var now = DateTime.UtcNow;
        lock (_metadataLock)
        {
            if (now - _lastExpirationCheckUtc < ExpirationCheckInterval)
                return;
            _lastExpirationCheckUtc = now;
        }

        ExpireSessions(now - SessionLifetime);
    }

    internal int CleanOrphanedParts(TimeSpan? olderThan = null)
    {
        return ExpireSessions(DateTime.UtcNow - (olderThan ?? SessionLifetime));
    }

    private int ExpireSessions(DateTime cutoff)
    {
        List<Guid>? expiredIds = null;
        lock (_metadataLock)
        {
            foreach (var (id, session) in _sessionIndex)
            {
                if (session.Updated < cutoff)
                    (expiredIds ??= new List<Guid>()).Add(id);
            }
        }

        if (expiredIds == null) return 0;

        int count = 0;
        foreach (var id in expiredIds)
        {
            if (!TryAcquireSessionLock(id, out var lease))
                continue;

            using (lease)
            {
                UploadSession? current;
                lock (_metadataLock)
                {
                    _sessionIndex.TryGetValue(id, out current);
                }

                if (current != null && current.Updated < cutoff)
                {
                    DeleteSession(id, current);
                    count++;
                }
            }
        }
        return count;
    }

    private bool HasCapacityLocked(string root, long totalSize, long needed, Guid current)
    {
        var volume = Path.GetPathRoot(root)!;
        var drive = new DriveInfo(volume);
        if (drive.DriveFormat.Equals("FAT32", StringComparison.OrdinalIgnoreCase) && totalSize >= (1L << 32))
            return false;

        long available = drive.AvailableFreeSpace - DiskReserve;
        foreach (var (id, session) in _sessionIndex)
        {
            if (id == current) continue;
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
        LateDigest = session.Metadata.LateDigest,
        AwaitingDigest = session.Metadata.LateDigest && session.PublishedName == null &&
            session.Offset == session.Metadata.TotalSize,
    };

    private static bool IsSha256(string? value) =>
        value is { Length: 64 } && value.All(Uri.IsHexDigit);

    private static async Task<string> HashFileAsync(string path, CancellationToken cancellation)
    {
        await using var file = new FileStream(path, FileMode.Open, FileAccess.Read, FileShare.Read, 1 << 20, useAsync: true);
        return Convert.ToHexString(await SHA256.HashDataAsync(file, cancellation));
    }

    /// <summary>
    /// Confere quantidade total e digest do temporário e só então publica. A intenção de publicar é gravada
    /// antes de mover, para que uma queda entre mover e gravar o recibo seja reconciliada, nunca repetida.
    /// </summary>
    private async Task<ChunkUploadResult> VerifyAndPublishAsync(Guid id, UploadSession session, string owner,
        string expectedSha256, CancellationToken cancellation)
    {
        var partPath = PartPath(session.Root, id);
        if (!File.Exists(partPath) || (File.GetAttributes(partPath) & FileAttributes.ReparsePoint) != 0)
            return Failure("SESSION_EXPIRED", "O arquivo temporário da sessão está indisponível.");
        if (new FileInfo(partPath).Length != session.Metadata.TotalSize)
            return Failure("INVALID_CHUNK_OFFSET", "O tamanho recebido não confere com o informado.");

        var computed = await HashFileAsync(partPath, cancellation);
        if (!string.Equals(computed, expectedSha256, StringComparison.OrdinalIgnoreCase))
        {
            DeleteSession(id, session);
            return Failure("CHECKSUM_MISMATCH", "A integridade do arquivo não pôde ser confirmada.");
        }

        lock (GetDirectoryPublishLock(session.Root))
        {
            var target = TransferPathPolicy.ResolveConflict(Path.Combine(session.Root, session.Metadata.FileName), session.Metadata.ConflictPolicy);
            if (File.Exists(target) && session.Metadata.ConflictPolicy != "replace")
                return Failure("FILE_ALREADY_EXISTS", "Já existe um arquivo com esse nome no destino.");

            cancellation.ThrowIfCancellationRequested();
            session = session with { PendingName = Path.GetFileName(target), Metadata = session.Metadata with { Sha256 = computed.ToLowerInvariant() } };
            SaveSession(id, session);
            File.Move(partPath, target, session.Metadata.ConflictPolicy == "replace");
            session = session with { PublishedName = Path.GetFileName(target), PendingName = null };
            SaveSession(id, session);
        }

        var job = _jobHistoryService.GetOrCreateJob(id.ToString("N"), "transfer.upload", session.PublishedName!, owner, out _);
        _jobHistoryService.UpdateJob(job.Id, "succeeded");
        return Confirmed(id, session);
    }

    /// <summary>
    /// Finaliza uma sessão de digest tardio. Repetir a finalização devolve o mesmo recibo, sem nova publicação.
    /// </summary>
    internal async Task<ChunkUploadResult> FinalizeStreamUploadAsync(Guid id, string owner, string? sha256,
        CancellationToken cancellation)
    {
        using var sessionLease = await AcquireSessionLockAsync(id, cancellation);
        try
        {
            var session = ReadSession(id);
            if (session != null)
            {
                lock (_metadataLock)
                {
                    _sessionIndex[id] = session;
                }
            }
            else
            {
                RemoveSessionFromIndex(id);
            }

            if (session == null || !string.Equals(session.Owner, owner, StringComparison.Ordinal))
                return Failure("SESSION_EXPIRED", "Sessão inexistente ou expirada.");
            if (!session.Metadata.LateDigest)
                return Failure("INVALID_METADATA", "Esta sessão não usa digest na finalização.");
            if (!IsSha256(sha256))
                return Failure("INVALID_METADATA", "SHA-256 inválido.");
            sha256 = sha256!.ToLowerInvariant();

            if (session.PublishedName != null)
                return string.Equals(session.Metadata.Sha256, sha256, StringComparison.Ordinal)
                    ? Confirmed(id, session)
                    : Failure("CHECKSUM_MISMATCH", "O digest informado difere do arquivo já publicado.");

            var authorizedRoot = _resolveUploadRoot(session.Metadata.RootId);
            if (authorizedRoot == null || !IsSafeRoot(authorizedRoot) ||
                !TransferPathPolicy.TryResolveSubDirectory(authorizedRoot, session.Metadata.SubPath, out var expectedTargetDir, out _, out _, out _) ||
                !string.Equals(Path.GetFullPath(expectedTargetDir), session.Root, StringComparison.OrdinalIgnoreCase))
                return Failure("DESTINATION_EXPIRED", "O destino deixou de estar autorizado.");

            if (session.Offset != session.Metadata.TotalSize)
                return Failure("INVALID_CHUNK_OFFSET", "Ainda faltam bytes antes de finalizar.");

            var partPath = PartPath(session.Root, id);
            if (session.PendingName != null && !File.Exists(partPath))
                return await ReconcilePublicationAsync(id, session, owner, sha256, cancellation);

            return await VerifyAndPublishAsync(id, session, owner, sha256, cancellation);
        }
        catch (IOException ex) when ((ex.HResult & 0xffff) is 39 or 112)
        {
            return Failure("NO_SPACE", "O disco de destino ficou sem espaço.");
        }
        catch (Exception ex) when (ex is IOException or UnauthorizedAccessException or JsonException)
        {
            return Failure("WRITE_FAILED", "Não foi possível acessar o armazenamento da transferência.");
        }
    }

    /// <summary>Estado indeterminado (movido, recibo não gravado): confirma pelo conteúdo ou recusa, nunca republica.</summary>
    private async Task<ChunkUploadResult> ReconcilePublicationAsync(Guid id, UploadSession session, string owner,
        string sha256, CancellationToken cancellation)
    {
        var target = Path.Combine(session.Root, session.PendingName!);
        if (File.Exists(target) && new FileInfo(target).Length == session.Metadata.TotalSize &&
            string.Equals(await HashFileAsync(target, cancellation), sha256, StringComparison.OrdinalIgnoreCase))
        {
            session = session with { PublishedName = session.PendingName, PendingName = null };
            SaveSession(id, session);
            var job = _jobHistoryService.GetOrCreateJob(id.ToString("N"), "transfer.upload", session.PublishedName!, owner, out _);
            _jobHistoryService.UpdateJob(job.Id, "succeeded");
            return Confirmed(id, session);
        }
        return Failure("PUBLISH_UNCERTAIN", "Não foi possível confirmar a publicação anterior. Confira a pasta de destino antes de reenviar.");
    }

    internal async Task<ChunkUploadResult> StreamUploadAsync(Guid id, string owner, TransferService.UploadMetadata? metadata,
        long? offset, long? contentLength, Stream? body, bool cancel, CancellationToken cancellation)
    {
        MaybeExpireSessions();

        using var sessionLease = await AcquireSessionLockAsync(id, cancellation);
        try
        {
            var session = GetSession(id);
            if (session != null && !string.Equals(session.Owner, owner, StringComparison.Ordinal))
                return Failure("SESSION_EXPIRED", "Sessão inexistente ou expirada.");

            if (cancel)
            {
                if (session != null) DeleteSession(id, session);
                return new ChunkUploadResult { Success = true };
            }

            if (metadata != null)
            {
                bool digestOk = metadata.LateDigest
                    ? string.IsNullOrEmpty(metadata.Sha256) || IsSha256(metadata.Sha256)
                    : IsSha256(metadata.Sha256);
                if (metadata.TotalSize < 0 || !digestOk)
                    return Failure("INVALID_METADATA", "Tamanho ou SHA-256 inválido.");

                if (metadata.ConfirmedOffset < 0 || metadata.ConfirmedOffset > metadata.TotalSize)
                    return Failure("INVALID_METADATA", "O progresso informado é inválido.");
                if (metadata.ConfirmedOffset > (session?.Offset ?? 0))
                    return Failure("SESSION_EXPIRED", "A sessão expirou. Tente novamente para iniciar do começo.");

                var validation = TransferPathPolicy.ValidateFileName(metadata.FileName);
                if (!validation.IsValid) return Failure(validation.ErrorCode, validation.ErrorMessage);
                string? normalizedSubPath = null;
                if (!string.IsNullOrWhiteSpace(metadata.SubPath))
                {
                    var subCheck = TransferPathPolicy.ValidateSubPath(metadata.SubPath);
                    if (!subCheck.IsValid) return Failure(subCheck.ErrorCode, subCheck.ErrorMessage);
                    normalizedSubPath = string.IsNullOrEmpty(subCheck.NormalizedSubPath) ? null : subCheck.NormalizedSubPath;
                }
                metadata = metadata with
                {
                    FileName = validation.CleanFileName,
                    Sha256 = metadata.LateDigest ? "" : metadata.Sha256!.ToLowerInvariant(),
                    ConfirmedOffset = 0,
                    SubPath = normalizedSubPath,
                };
                if (session != null && session.Metadata != metadata)
                    return Failure("SOURCE_CHANGED", "O arquivo ou destino mudou. Inicie uma nova sessão.");

                if (session == null)
                {
                    var resolved = _resolveUploadRoot(metadata.RootId);
                    if (resolved == null || !IsSafeRoot(resolved))
                        return Failure("DESTINATION_EXPIRED", "O destino deixou de estar autorizado.");
                    if (!TransferPathPolicy.TryResolveSubDirectory(
                            resolved,
                            metadata.SubPath,
                            out var targetDir,
                            out _,
                            out var subErrCode,
                            out var subErrMsg))
                        return Failure(subErrCode, subErrMsg);
                    var root = Path.GetFullPath(targetDir);
                    var target = Path.Combine(root, metadata.FileName);
                    if (File.Exists(target) && !TransferPathPolicy.IsConflictPolicy(metadata.ConflictPolicy))
                        return Failure("FILE_ALREADY_EXISTS", "Já existe um arquivo com esse nome no destino.");

                    Directory.CreateDirectory(_sessionDirectory);
                    var pendingSession = new UploadSession(metadata, owner, root, DateTime.UtcNow, 0);
                    lock (_metadataLock)
                    {
                        if (!HasCapacityLocked(root, metadata.TotalSize, metadata.TotalSize, id))
                            return Failure("NO_SPACE", "Espaço insuficiente ou tamanho incompatível com o disco de destino.");
                        _sessionIndex[id] = pendingSession;
                    }

                    var part = PartPath(root, id);
                    try
                    {
                        using (File.Open(part, FileMode.CreateNew, FileAccess.Write, FileShare.None)) { }
                        cancellation.ThrowIfCancellationRequested();
                        SaveSession(id, pendingSession);
                        session = pendingSession;
                    }
                    catch
                    {
                        RemoveSessionFromIndex(id);
                        TransferPathPolicy.TryDeleteFile(part);
                        throw;
                    }
                }
            }

            if (session == null) return Failure("SESSION_EXPIRED", "Sessão inexistente ou expirada.");
            var authorizedRoot = _resolveUploadRoot(session.Metadata.RootId);
            if (authorizedRoot == null || !IsSafeRoot(authorizedRoot) ||
                !TransferPathPolicy.TryResolveSubDirectory(authorizedRoot, session.Metadata.SubPath, out var expectedTargetDir, out _, out _, out _) ||
                !string.Equals(Path.GetFullPath(expectedTargetDir), session.Root, StringComparison.OrdinalIgnoreCase))
                return Failure("DESTINATION_EXPIRED", "O destino deixou de estar autorizado.");

            if (body == null || session.PublishedName != null) return Confirmed(id, session);

            long remaining = session.Metadata.TotalSize - session.Offset;
            if (offset != session.Offset || contentLength is null or < 0 or > StreamingBlockSize ||
                contentLength > remaining || (contentLength == 0 && remaining != 0))
                return Failure("INVALID_CHUNK_OFFSET", "Offset ou tamanho de bloco inválido. Tente retomar o envio.");

            bool hasCapacity;
            lock (_metadataLock)
            {
                hasCapacity = HasCapacityLocked(session.Root, session.Metadata.TotalSize, remaining, id);
            }
            if (!hasCapacity)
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
                await Task.Run(() => file.Flush(flushToDisk: true), cancellation);
            }

            session = session with { Offset = session.Offset + contentLength.Value, Updated = DateTime.UtcNow };
            if (session.Offset == session.Metadata.TotalSize && !session.Metadata.LateDigest)
                return await VerifyAndPublishAsync(id, session, owner, session.Metadata.Sha256!, cancellation);

            // Com digest tardio, o último byte NÃO é sucesso: a sessão fica aguardando a finalização.
            SaveSession(id, session);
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
    }
}
