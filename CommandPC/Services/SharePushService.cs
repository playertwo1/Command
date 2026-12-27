using System;
using System.Collections.Generic;
using System.Linq;
using System.Threading;
using System.Threading.Tasks;
using Command.Hubs;
using Command.Models;
using Microsoft.AspNetCore.SignalR;
using Microsoft.Extensions.Logging;

namespace Command.Services
{
    public interface ISharePushService
    {
        Task<SharePushCreateResult> PushFileAsync(
            string? localFilePath,
            string? targetDeviceId = null,
            CancellationToken cancellationToken = default,
            string? rootId = null,
            string? relativePath = null);

        Task<SharePushBatchResult> PushFilesAsync(
            IReadOnlyList<string> localFilePaths,
            string? targetDeviceId = null,
            CancellationToken cancellationToken = default);

        Task<SharePushCreateResult> PushUrlAsync(
            string url,
            string? targetDeviceId = null,
            CancellationToken cancellationToken = default);

        IReadOnlyList<SharePushPayloadDto> GetPendingPushesForDevice(string? deviceId);

        bool AcknowledgePush(string pushId, string? deviceId);

        void MarkTokenConsumed(string token);
    }

    public sealed class SharePushService : ISharePushService
    {
        public const string EventName = "ReceiveSharePush";
        public const int MaxBatchFiles = 25;
        public static readonly TimeSpan PushLifetime = TransferService.PushTokenLifetime;

        private readonly ITransferService _transferService;
        private readonly IHubContext<DeckHub>? _hubContext;
        private readonly ILogger<SharePushService> _logger;
        private readonly object _lock = new();
        private readonly List<PendingPushEntry> _pending = new();

        internal Func<DateTimeOffset> Clock { get; set; } = () => DateTimeOffset.UtcNow;
        internal int MaxRegistrationConcurrency { get; set; } = Math.Clamp(Environment.ProcessorCount, 2, 4);

        private sealed class PendingPushEntry
        {
            public required SharePushPayloadDto Payload { get; init; }
            public string? TargetDeviceId { get; init; }
            public HashSet<string> AcknowledgedBy { get; } = new(StringComparer.OrdinalIgnoreCase);
            public HashSet<string> ConsumedTokens { get; } = new(StringComparer.Ordinal);
            public bool Consumed { get; set; }
        }

        public SharePushService(
            ITransferService transferService,
            ILogger<SharePushService> logger,
            IHubContext<DeckHub>? hubContext = null)
        {
            _transferService = transferService;
            _logger = logger;
            _hubContext = hubContext;
        }

        public async Task<SharePushCreateResult> PushFileAsync(
            string? localFilePath,
            string? targetDeviceId = null,
            CancellationToken cancellationToken = default,
            string? rootId = null,
            string? relativePath = null)
        {
            PushTokenRegistrationResult tokenResult;
            bool hasRootRef = !string.IsNullOrWhiteSpace(rootId) || !string.IsNullOrWhiteSpace(relativePath);
            if (hasRootRef)
            {
                tokenResult = await _transferService
                    .RegisterPushedFileFromRootAsync(rootId ?? string.Empty, relativePath ?? string.Empty, cancellationToken)
                    .ConfigureAwait(false);
            }
            else
            {
                tokenResult = await _transferService
                    .RegisterPushedFileAsync(localFilePath ?? string.Empty, cancellationToken)
                    .ConfigureAwait(false);
            }
            if (!tokenResult.Success)
            {
                return new SharePushCreateResult
                {
                    Success = false,
                    ErrorCode = tokenResult.ErrorCode,
                    ErrorMessage = tokenResult.ErrorMessage
                };
            }

            string? normalizedDeviceId = NormalizeDeviceId(targetDeviceId);
            var payload = new SharePushPayloadDto
            {
                PushId = Guid.NewGuid().ToString("N"),
                Kind = "file",
                FileName = tokenResult.FileName,
                SizeBytes = tokenResult.SizeBytes,
                Sha256 = tokenResult.Sha256,
                Token = tokenResult.Token,
                Url = null,
                SenderHost = Environment.MachineName,
                ExpiresAtUtc = tokenResult.ExpiresAtUtc,
            };

            EnqueuePending(payload, normalizedDeviceId);
            await BroadcastAsync(payload, normalizedDeviceId, cancellationToken).ConfigureAwait(false);

            return new SharePushCreateResult
            {
                Success = true,
                Payload = payload
            };
        }

        public async Task<SharePushBatchResult> PushFilesAsync(
            IReadOnlyList<string> localFilePaths,
            string? targetDeviceId = null,
            CancellationToken cancellationToken = default)
        {
            var sanitizedPaths = localFilePaths?
                .Where(p => !string.IsNullOrWhiteSpace(p))
                .Select(p => p.Trim())
                .ToList() ?? new List<string>();

            if (sanitizedPaths.Count == 0)
            {
                return new SharePushBatchResult
                {
                    Success = false,
                    ErrorCode = "EMPTY_BATCH",
                    ErrorMessage = "Nenhum arquivo selecionado para envio."
                };
            }

            if (sanitizedPaths.Count > MaxBatchFiles)
            {
                return new SharePushBatchResult
                {
                    Success = false,
                    ErrorCode = "BATCH_LIMIT_EXCEEDED",
                    ErrorMessage = $"É possível enviar no máximo {MaxBatchFiles} arquivos por lote."
                };
            }

            var results = new PushTokenRegistrationResult[sanitizedPaths.Count];
            int concurrency = Math.Clamp(MaxRegistrationConcurrency, 1, MaxBatchFiles);
            using (var gate = new SemaphoreSlim(concurrency, concurrency))
            {
                var tasks = new Task[sanitizedPaths.Count];
                for (int i = 0; i < sanitizedPaths.Count; i++)
                {
                    int index = i;
                    string filePath = sanitizedPaths[index];
                    tasks[index] = Task.Run(async () =>
                    {
                        await gate.WaitAsync(cancellationToken).ConfigureAwait(false);
                        try
                        {
                            results[index] = await _transferService
                                .RegisterPushedFileAsync(filePath, cancellationToken)
                                .ConfigureAwait(false);
                        }
                        finally
                        {
                            gate.Release();
                        }
                    }, cancellationToken);
                }

                await Task.WhenAll(tasks).ConfigureAwait(false);
            }

            var registered = new List<PushTokenRegistrationResult>(sanitizedPaths.Count);
            var errors = new List<SharePushBatchItemError>();

            for (int i = 0; i < sanitizedPaths.Count; i++)
            {
                var tokenResult = results[i];
                if (tokenResult.Success)
                {
                    registered.Add(tokenResult);
                }
                else
                {
                    errors.Add(new SharePushBatchItemError
                    {
                        FilePath = sanitizedPaths[i],
                        ErrorCode = tokenResult.ErrorCode,
                        ErrorMessage = tokenResult.ErrorMessage
                    });
                }
            }

            if (registered.Count == 0)
            {
                return new SharePushBatchResult
                {
                    Success = false,
                    ErrorCode = errors.Count == 1 ? errors[0].ErrorCode : "ALL_FILES_FAILED",
                    ErrorMessage = errors.Count == 1
                        ? errors[0].ErrorMessage
                        : "Nenhum dos arquivos selecionados pôde ser enviado.",
                    Errors = errors
                };
            }

            string? normalizedDeviceId = NormalizeDeviceId(targetDeviceId);
            SharePushPayloadDto payload;

            if (registered.Count == 1)
            {
                var single = registered[0];
                payload = new SharePushPayloadDto
                {
                    PushId = Guid.NewGuid().ToString("N"),
                    Kind = "file",
                    FileName = single.FileName,
                    SizeBytes = single.SizeBytes,
                    Sha256 = single.Sha256,
                    Token = single.Token,
                    Url = null,
                    Files = null,
                    SenderHost = Environment.MachineName,
                    ExpiresAtUtc = single.ExpiresAtUtc,
                };
            }
            else
            {
                var items = registered.Select(r => new SharePushFileItemDto
                {
                    FileName = r.FileName,
                    SizeBytes = r.SizeBytes,
                    Sha256 = r.Sha256,
                    Token = r.Token,
                }).ToList();

                payload = new SharePushPayloadDto
                {
                    PushId = Guid.NewGuid().ToString("N"),
                    Kind = "file_batch",
                    FileName = null,
                    SizeBytes = items.Sum(i => i.SizeBytes),
                    Sha256 = null,
                    Token = null,
                    Url = null,
                    Files = items,
                    SenderHost = Environment.MachineName,
                    ExpiresAtUtc = registered.Min(r => r.ExpiresAtUtc),
                };
            }

            EnqueuePending(payload, normalizedDeviceId);
            await BroadcastAsync(payload, normalizedDeviceId, cancellationToken).ConfigureAwait(false);

            return new SharePushBatchResult
            {
                Success = true,
                Payload = payload,
                Errors = errors
            };
        }

        public async Task<SharePushCreateResult> PushUrlAsync(
            string url,
            string? targetDeviceId = null,
            CancellationToken cancellationToken = default)
        {
            if (string.IsNullOrWhiteSpace(url))
            {
                return new SharePushCreateResult
                {
                    Success = false,
                    ErrorCode = "INVALID_URL",
                    ErrorMessage = "A URL é obrigatória."
                };
            }

            string trimmed = url.Trim();
            if (!Uri.TryCreate(trimmed, UriKind.Absolute, out var uri) ||
                (!string.Equals(uri.Scheme, Uri.UriSchemeHttp, StringComparison.OrdinalIgnoreCase) &&
                 !string.Equals(uri.Scheme, Uri.UriSchemeHttps, StringComparison.OrdinalIgnoreCase)) ||
                string.IsNullOrWhiteSpace(uri.Host))
            {
                return new SharePushCreateResult
                {
                    Success = false,
                    ErrorCode = "INVALID_URL_SCHEME",
                    ErrorMessage = "Apenas URLs com esquema http ou https são permitidas."
                };
            }

            string? normalizedDeviceId = NormalizeDeviceId(targetDeviceId);
            var expiresAt = Clock().Add(PushLifetime);
            var payload = new SharePushPayloadDto
            {
                PushId = Guid.NewGuid().ToString("N"),
                Kind = "url",
                FileName = null,
                SizeBytes = null,
                Sha256 = null,
                Token = null,
                Url = uri.AbsoluteUri,
                SenderHost = Environment.MachineName,
                ExpiresAtUtc = expiresAt,
            };

            EnqueuePending(payload, normalizedDeviceId);
            await BroadcastAsync(payload, normalizedDeviceId, cancellationToken).ConfigureAwait(false);

            return new SharePushCreateResult
            {
                Success = true,
                Payload = payload
            };
        }

        public IReadOnlyList<SharePushPayloadDto> GetPendingPushesForDevice(string? deviceId)
        {
            var now = Clock();
            string deviceKey = NormalizeDeviceId(deviceId) ?? "*";

            lock (_lock)
            {
                PruneExpiredLocked(now);
                var result = new List<SharePushPayloadDto>();
                foreach (var entry in _pending)
                {
                    if (entry.Consumed) continue;
                    if (entry.TargetDeviceId is not null &&
                        !string.Equals(entry.TargetDeviceId, deviceKey, StringComparison.OrdinalIgnoreCase))
                    {
                        continue;
                    }

                    if (entry.AcknowledgedBy.Contains(deviceKey))
                    {
                        continue;
                    }

                    result.Add(entry.Payload);
                }

                return result;
            }
        }

        public bool AcknowledgePush(string pushId, string? deviceId)
        {
            if (string.IsNullOrWhiteSpace(pushId)) return false;
            var now = Clock();
            string deviceKey = NormalizeDeviceId(deviceId) ?? "*";
            List<string>? tokensToRevoke = null;

            lock (_lock)
            {
                PruneExpiredLocked(now);
                var entry = _pending.FirstOrDefault(e =>
                    string.Equals(e.Payload.PushId, pushId.Trim(), StringComparison.OrdinalIgnoreCase));
                if (entry is null) return false;

                entry.AcknowledgedBy.Add(deviceKey);

                tokensToRevoke = CollectTokens(entry.Payload);
                entry.Consumed = true;
                _pending.Remove(entry);
            }

            if (tokensToRevoke is { Count: > 0 })
            {
                _transferService.RevokePushedTokens(tokensToRevoke);
            }

            return true;
        }

        private static List<string> CollectTokens(SharePushPayloadDto payload)
        {
            var tokens = new List<string>();
            if (!string.IsNullOrWhiteSpace(payload.Token))
            {
                tokens.Add(payload.Token);
            }

            if (payload.Files is { Count: > 0 } files)
            {
                foreach (var file in files)
                {
                    if (!string.IsNullOrWhiteSpace(file.Token))
                    {
                        tokens.Add(file.Token);
                    }
                }
            }

            return tokens;
        }

        public void MarkTokenConsumed(string token)
        {
            if (string.IsNullOrWhiteSpace(token)) return;
            lock (_lock)
            {
                for (int i = _pending.Count - 1; i >= 0; i--)
                {
                    var entry = _pending[i];
                    if (string.Equals(entry.Payload.Token, token, StringComparison.Ordinal))
                    {
                        entry.ConsumedTokens.Add(token);
                        continue;
                    }

                    if (entry.Payload.Files is { Count: > 0 } files &&
                        files.Any(f => string.Equals(f.Token, token, StringComparison.Ordinal)))
                    {
                        entry.ConsumedTokens.Add(token);
                    }
                }
            }
        }

        private void EnqueuePending(SharePushPayloadDto payload, string? targetDeviceId)
        {
            var now = Clock();
            lock (_lock)
            {
                PruneExpiredLocked(now);
                _pending.Add(new PendingPushEntry
                {
                    Payload = payload,
                    TargetDeviceId = targetDeviceId,
                });
            }
        }

        private void PruneExpiredLocked(DateTimeOffset now)
        {
            _pending.RemoveAll(e => e.Consumed || e.Payload.ExpiresAtUtc <= now);
        }

        private async Task BroadcastAsync(
            SharePushPayloadDto payload,
            string? targetDeviceId,
            CancellationToken cancellationToken)
        {
            if (_hubContext is null) return;

            try
            {
                if (!string.IsNullOrWhiteSpace(targetDeviceId))
                {
                    await _hubContext.Clients
                        .Group(DeckHub.DeviceGroupName(targetDeviceId))
                        .SendAsync(EventName, payload, cancellationToken)
                        .ConfigureAwait(false);
                }
                else
                {
                    await _hubContext.Clients.All
                        .SendAsync(EventName, payload, cancellationToken)
                        .ConfigureAwait(false);
                }
            }
#pragma warning disable CA1031 // Best-effort SignalR broadcast; push remains queued for reconnect replay
            catch (Exception ex)
            {
                _logger.LogWarning(ex, "Falha ao emitir {EventName} para {PushId}; item mantido na fila de replay.",
                    EventName, payload.PushId);
            }
#pragma warning restore CA1031
        }

        private static string? NormalizeDeviceId(string? deviceId) =>
            string.IsNullOrWhiteSpace(deviceId) ? null : deviceId.Trim();
    }
}
