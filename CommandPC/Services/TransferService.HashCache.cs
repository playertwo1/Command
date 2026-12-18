using System;
using System.Collections.Generic;
using System.IO;
using System.Security.Cryptography;
using System.Threading;
using System.Threading.Tasks;

namespace Command.Services
{
    public partial class TransferService
    {
        internal const int DefaultMaxHashCacheEntries = 512;

        private static readonly StringComparer PathComparer =
            OperatingSystem.IsWindows() ? StringComparer.OrdinalIgnoreCase : StringComparer.Ordinal;

        private readonly object _hashCacheLock = new();
        private readonly Dictionary<FileHashCacheKey, Sha256CacheEntry> _hashCache = new(FileHashCacheKeyComparer.Instance);
        private readonly Dictionary<string, FileHashCacheKey> _hashCacheByPath = new(PathComparer);
        private readonly LinkedList<FileHashCacheKey> _hashCacheLru = new();
        private long _hashComputeCount;

        internal int MaxHashCacheEntries { get; set; } = DefaultMaxHashCacheEntries;
        internal Func<string, CancellationToken, Task<string>>? HashComputerOverride { get; set; }
        internal long HashComputeCount => Interlocked.Read(ref _hashComputeCount);

        internal int HashCacheCount
        {
            get
            {
                lock (_hashCacheLock)
                {
                    return _hashCache.Count;
                }
            }
        }

        private readonly record struct FileHashCacheKey(
            string CanonicalPath,
            long Length,
            long LastWriteTimeUtcTicks);

        private sealed class FileHashCacheKeyComparer : IEqualityComparer<FileHashCacheKey>
        {
            public static readonly FileHashCacheKeyComparer Instance = new();

            public bool Equals(FileHashCacheKey x, FileHashCacheKey y) =>
                x.Length == y.Length &&
                x.LastWriteTimeUtcTicks == y.LastWriteTimeUtcTicks &&
                PathComparer.Equals(x.CanonicalPath, y.CanonicalPath);

            public int GetHashCode(FileHashCacheKey obj) =>
                HashCode.Combine(
                    PathComparer.GetHashCode(obj.CanonicalPath),
                    obj.Length,
                    obj.LastWriteTimeUtcTicks);
        }

        private sealed class Sha256CacheEntry
        {
            public TaskCompletionSource<string> Tcs { get; } =
                new(TaskCreationOptions.RunContinuationsAsynchronously);

            public CancellationTokenSource? Cts { get; set; } = new();
            public LinkedListNode<FileHashCacheKey>? LruNode { get; set; }
            public int Waiters { get; set; }
            public bool IsCompleted { get; set; }
            public bool IsDone { get; set; }
            public string? Digest { get; set; }

            public Sha256CacheEntry()
            {
                // Observe any faulted task so unobserved exceptions never surface if all waiters canceled.
                _ = Tcs.Task.ContinueWith(
                    static t => _ = t.Exception,
                    CancellationToken.None,
                    TaskContinuationOptions.OnlyOnFaulted | TaskContinuationOptions.ExecuteSynchronously,
                    TaskScheduler.Default);
            }
        }

        private Task<string> GetOrComputeFileSha256Async(FileInfo fileInfo, CancellationToken cancellationToken)
        {
            cancellationToken.ThrowIfCancellationRequested();

            string canonicalPath = Path.GetFullPath(fileInfo.FullName);
            var key = new FileHashCacheKey(
                canonicalPath,
                fileInfo.Length,
                fileInfo.LastWriteTimeUtc.Ticks);

            Sha256CacheEntry entry;
            bool isOwner = false;

            lock (_hashCacheLock)
            {
                if (_hashCache.TryGetValue(key, out var existing))
                {
                    TouchLruLocked(existing);
                    if (existing.IsCompleted && existing.Digest is not null)
                    {
                        return Task.FromResult(existing.Digest);
                    }

                    existing.Waiters++;
                    entry = existing;
                }
                else
                {
                    if (_hashCacheByPath.TryGetValue(canonicalPath, out var staleKey) &&
                        !FileHashCacheKeyComparer.Instance.Equals(staleKey, key))
                    {
                        RemoveKeyLocked(staleKey);
                    }

                    entry = new Sha256CacheEntry { Waiters = 1 };
                    entry.LruNode = _hashCacheLru.AddFirst(key);
                    _hashCache[key] = entry;
                    _hashCacheByPath[canonicalPath] = key;
                    EvictIfNeededLocked();
                    isOwner = true;
                }
            }

            if (isOwner)
            {
                _ = RunHashComputationAsync(key, entry);
            }

            return AwaitEntryAsync(key, entry, cancellationToken);
        }

        private async Task<string> AwaitEntryAsync(
            FileHashCacheKey key,
            Sha256CacheEntry entry,
            CancellationToken cancellationToken)
        {
            try
            {
                string digest = await entry.Tcs.Task.WaitAsync(cancellationToken).ConfigureAwait(false);
                lock (_hashCacheLock)
                {
                    if (entry.Waiters > 0)
                    {
                        entry.Waiters--;
                    }
                }

                return digest;
            }
            catch (OperationCanceledException) when (cancellationToken.IsCancellationRequested)
            {
                CancellationTokenSource? ctsToCancel = null;
                lock (_hashCacheLock)
                {
                    if (entry.Waiters > 0)
                    {
                        entry.Waiters--;
                    }

                    if (entry.Waiters == 0 && !entry.IsDone)
                    {
                        RemoveEntryIfMatchesLocked(key, entry);
                        ctsToCancel = entry.Cts;
                    }
                }

                if (ctsToCancel is not null)
                {
                    try
                    {
                        ctsToCancel.Cancel();
                    }
                    catch (ObjectDisposedException)
                    {
                        // Computation finished concurrently before cancel ran.
                    }
                }

                throw;
            }
            catch
            {
                lock (_hashCacheLock)
                {
                    if (entry.Waiters > 0)
                    {
                        entry.Waiters--;
                    }
                }

                throw;
            }
        }

        private async Task RunHashComputationAsync(FileHashCacheKey key, Sha256CacheEntry entry)
        {
            CancellationToken computeToken;
            lock (_hashCacheLock)
            {
                if (entry.Cts is null || entry.IsDone)
                {
                    return;
                }

                computeToken = entry.Cts.Token;
            }

            try
            {
                Interlocked.Increment(ref _hashComputeCount);
                var computer = HashComputerOverride ?? ComputeFileSha256Async;
                string digest = await computer(key.CanonicalPath, computeToken).ConfigureAwait(false);

                CancellationTokenSource? ctsToDispose;
                lock (_hashCacheLock)
                {
                    entry.Digest = digest;
                    entry.IsCompleted = true;
                    entry.IsDone = true;
                    ctsToDispose = entry.Cts;
                    entry.Cts = null;

                    if (_hashCache.TryGetValue(key, out var current) && ReferenceEquals(current, entry))
                    {
                        EvictIfNeededLocked();
                    }
                }

                ctsToDispose?.Dispose();
                entry.Tcs.TrySetResult(digest);
            }
            catch (OperationCanceledException oce)
            {
                CleanupFailedEntry(key, entry);
                entry.Tcs.TrySetCanceled(oce.CancellationToken);
            }
#pragma warning disable CA1031 // Propaga qualquer excecao do calculo de hash para o TaskCompletionSource compartilhado
            catch (Exception ex)
            {
                CleanupFailedEntry(key, entry);
                entry.Tcs.TrySetException(ex);
            }
#pragma warning restore CA1031
        }

        private void CleanupFailedEntry(FileHashCacheKey key, Sha256CacheEntry entry)
        {
            CancellationTokenSource? ctsToDispose;
            lock (_hashCacheLock)
            {
                entry.IsDone = true;
                ctsToDispose = entry.Cts;
                entry.Cts = null;
                RemoveEntryIfMatchesLocked(key, entry);
            }

            ctsToDispose?.Dispose();
        }

        private void PrunePathFromHashCache(string filePath)
        {
            string canonicalPath = Path.GetFullPath(filePath);
            lock (_hashCacheLock)
            {
                if (_hashCacheByPath.TryGetValue(canonicalPath, out var key))
                {
                    RemoveKeyLocked(key);
                }
            }
        }

        private void PruneDeletedOutboundTopLevelEntries(HashSet<string> existingTopLevelPaths)
        {
            string normalizedOutboundRoot = Path.GetFullPath(_outboundRoot)
                .TrimEnd(Path.DirectorySeparatorChar, Path.AltDirectorySeparatorChar);

            lock (_hashCacheLock)
            {
                List<FileHashCacheKey>? toRemove = null;
                foreach (var kvp in _hashCacheByPath)
                {
                    string? parentDir = Path.GetDirectoryName(kvp.Key)?
                        .TrimEnd(Path.DirectorySeparatorChar, Path.AltDirectorySeparatorChar);

                    if (parentDir is not null &&
                        PathComparer.Equals(parentDir, normalizedOutboundRoot) &&
                        !existingTopLevelPaths.Contains(kvp.Key))
                    {
                        toRemove ??= new List<FileHashCacheKey>();
                        toRemove.Add(kvp.Value);
                    }
                }

                if (toRemove is not null)
                {
                    foreach (var key in toRemove)
                    {
                        RemoveKeyLocked(key);
                    }
                }
            }
        }

        private void TouchLruLocked(Sha256CacheEntry entry)
        {
            if (entry.LruNode is not null && entry.LruNode.List == _hashCacheLru && entry.LruNode != _hashCacheLru.First)
            {
                _hashCacheLru.Remove(entry.LruNode);
                _hashCacheLru.AddFirst(entry.LruNode);
            }
        }

        private void RemoveEntryIfMatchesLocked(FileHashCacheKey key, Sha256CacheEntry entry)
        {
            if (_hashCache.TryGetValue(key, out var current) && ReferenceEquals(current, entry))
            {
                RemoveKeyLocked(key);
            }
        }

        private void RemoveKeyLocked(FileHashCacheKey key)
        {
            if (_hashCache.TryGetValue(key, out var entry))
            {
                _hashCache.Remove(key);
                if (entry.LruNode is not null && entry.LruNode.List == _hashCacheLru)
                {
                    _hashCacheLru.Remove(entry.LruNode);
                }
                entry.LruNode = null;
            }

            if (_hashCacheByPath.TryGetValue(key.CanonicalPath, out var indexedKey) &&
                FileHashCacheKeyComparer.Instance.Equals(indexedKey, key))
            {
                _hashCacheByPath.Remove(key.CanonicalPath);
            }
        }

        private void EvictIfNeededLocked()
        {
            int maxEntries = Math.Max(1, MaxHashCacheEntries);
            if (_hashCache.Count <= maxEntries)
            {
                return;
            }

            var node = _hashCacheLru.Last;
            while (_hashCache.Count > maxEntries && node is not null)
            {
                var prev = node.Previous;
                var candidateKey = node.Value;
                if (_hashCache.TryGetValue(candidateKey, out var entry) && entry.IsCompleted)
                {
                    RemoveKeyLocked(candidateKey);
                }

                node = prev;
            }
        }

        internal static async Task<string> ComputeFileSha256Async(string filePath, CancellationToken cancellationToken = default)
        {
            using var fs = new FileStream(
                filePath,
                FileMode.Open,
                FileAccess.Read,
                FileShare.Read,
                bufferSize: 81920,
                options: FileOptions.Asynchronous | FileOptions.SequentialScan);

            byte[] hash = await SHA256.HashDataAsync(fs, cancellationToken).ConfigureAwait(false);
            return Convert.ToHexString(hash).ToLowerInvariant();
        }
    }
}
