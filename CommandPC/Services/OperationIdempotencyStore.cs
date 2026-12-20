using System.Collections.Concurrent;
using Command.Models;

namespace Command.Services
{
    public enum IdempotencyDecisionKind
    {
        Proceed,
        Replay,
        Conflict,
        Expired,
        InvalidRequest
    }

    public sealed record IdempotencyDecision(
        IdempotencyDecisionKind Kind,
        string? ErrorCode,
        OperationRecord? ExistingRecord);

    /// <summary>
    /// Registro thread-safe de idempotência para comandos unificados (U1.4).
    /// Garante que repetição do mesmo requestId não duplique efeitos e que
    /// mesmo requestId com payloadHash diferente seja recusado com IDEMPOTENCY_CONFLICT.
    /// </summary>
    public sealed class OperationIdempotencyStore
    {
        private readonly ConcurrentDictionary<string, OperationRecord> _records = new(StringComparer.Ordinal);
        private readonly TimeProvider _time;
        private readonly TimeSpan _defaultTtl;
        private readonly int _maxEntries;

        public OperationIdempotencyStore(
            TimeProvider? time = null,
            TimeSpan? defaultTtl = null,
            int maxEntries = 2048)
        {
            _time = time ?? TimeProvider.System;
            _defaultTtl = defaultTtl ?? TimeSpan.FromMinutes(15);
            _maxEntries = Math.Max(64, maxEntries);
        }

        public IdempotencyDecision Evaluate(OperationEnvelope envelope)
        {
            if (envelope is null ||
                string.IsNullOrWhiteSpace(envelope.RequestId) ||
                string.IsNullOrWhiteSpace(envelope.PcId) ||
                string.IsNullOrWhiteSpace(envelope.DeviceId) ||
                string.IsNullOrWhiteSpace(envelope.PayloadHash))
            {
                return new IdempotencyDecision(
                    IdempotencyDecisionKind.InvalidRequest,
                    CommandErrorCodes.PermissionDenied,
                    null);
            }

            var now = _time.GetUtcNow();
            PruneExpired(now);

            var key = BuildKey(envelope.PcId, envelope.DeviceId, envelope.RequestId);
            if (_records.TryGetValue(key, out var existing))
            {
                if (!string.Equals(existing.PayloadHash, envelope.PayloadHash, StringComparison.Ordinal))
                {
                    return new IdempotencyDecision(
                        IdempotencyDecisionKind.Conflict,
                        CommandErrorCodes.IdempotencyConflict,
                        existing);
                }

                return new IdempotencyDecision(
                    IdempotencyDecisionKind.Replay,
                    existing.ErrorCode,
                    existing);
            }

            if (envelope.IsExpired(now))
            {
                return new IdempotencyDecision(
                    IdempotencyDecisionKind.Expired,
                    CommandErrorCodes.OperationExpired,
                    null);
            }

            return new IdempotencyDecision(IdempotencyDecisionKind.Proceed, null, null);
        }

        public OperationRecord RecordOutcome(
            OperationEnvelope envelope,
            string category,
            OperationOutcomeState state,
            string? errorCode = null,
            string? summaryCode = null,
            TimeSpan? ttl = null)
        {
            ArgumentNullException.ThrowIfNull(envelope);

            var now = _time.GetUtcNow();
            var expires = now.Add(ttl ?? _defaultTtl);
            var record = new OperationRecord(
                envelope.RequestId,
                envelope.PayloadHash,
                category,
                state,
                errorCode,
                summaryCode,
                now,
                expires);

            var key = BuildKey(envelope.PcId, envelope.DeviceId, envelope.RequestId);
            _records[key] = record;

            if (_records.Count > _maxEntries)
            {
                PruneExpired(now);
            }

            return record;
        }

        public bool TryGet(string pcId, string deviceId, string requestId, out OperationRecord? record)
        {
            var now = _time.GetUtcNow();
            var key = BuildKey(pcId, deviceId, requestId);
            if (_records.TryGetValue(key, out var found) && found.ExpiresAtUtc > now)
            {
                record = found;
                return true;
            }

            record = null;
            return false;
        }

        public int PruneExpired(DateTimeOffset? nowUtc = null)
        {
            var now = nowUtc ?? _time.GetUtcNow();
            var removed = 0;
            foreach (var pair in _records)
            {
                if (pair.Value.ExpiresAtUtc <= now && _records.TryRemove(pair.Key, out _))
                {
                    removed++;
                }
            }
            return removed;
        }

        private static string BuildKey(string pcId, string deviceId, string requestId) =>
            $"{pcId.Trim()}|{deviceId.Trim()}|{requestId.Trim()}";
    }
}
