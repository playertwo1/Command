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
        public static readonly TimeSpan PushLifetime = TransferService.PushTokenLifetime;

        private readonly ITransferService _transferService;
        private readonly IHubContext<DeckHub>? _hubContext;
        private readonly ILogger<SharePushService> _logger;
        private readonly object _lock = new();
        private readonly List<PendingPushEntry> _pending = new();

        internal Func<DateTimeOffset> Clock { get; set; } = () => DateTimeOffset.UtcNow;

        private sealed class PendingPushEntry
        {
            public required SharePushPayloadDto Payload { get; init; }
            public string? TargetDeviceId { get; init; }
            public HashSet<string> AcknowledgedBy { get; } = new(StringComparer.OrdinalIgnoreCase);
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

            lock (_lock)
            {
                PruneExpiredLocked(now);
                var entry = _pending.FirstOrDefault(e =>
                    string.Equals(e.Payload.PushId, pushId.Trim(), StringComparison.OrdinalIgnoreCase));
                if (entry is null) return false;

                entry.AcknowledgedBy.Add(deviceKey);

                // Se era direcionado a um dispositivo específico, pode ser removido da fila após ACK.
                if (entry.TargetDeviceId is not null &&
                    string.Equals(entry.TargetDeviceId, deviceKey, StringComparison.OrdinalIgnoreCase))
                {
                    entry.Consumed = true;
                    _pending.Remove(entry);
                }

                return true;
            }
        }

        public void MarkTokenConsumed(string token)
        {
            if (string.IsNullOrWhiteSpace(token)) return;
            lock (_lock)
            {
                for (int i = _pending.Count - 1; i >= 0; i--)
                {
                    if (string.Equals(_pending[i].Payload.Token, token, StringComparison.Ordinal))
                    {
                        _pending[i].Consumed = true;
                        _pending.RemoveAt(i);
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
