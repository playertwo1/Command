using System;
using System.Collections.Concurrent;
using System.Security.Cryptography;
using System.Text;

namespace Command.Auth
{
    public enum PairingSessionStatus
    {
        Pending,
        Paired,
        Expired,
    }

    public sealed record IssuedPairingTicket(
        string SessionId,
        string Ticket,
        DateTimeOffset ExpiresAtUtc);

    public sealed record PairingSessionSnapshot(
        string SessionId,
        PairingSessionStatus Status,
        DateTimeOffset ExpiresAtUtc,
        string? DeviceId,
        DateTimeOffset? PairedAtUtc);

    public sealed record PairingCompletedEvent(
        string SessionId,
        string DeviceId,
        DateTimeOffset PairedAtUtc);

    public sealed class ControlPairingTicketStore
    {
        public static readonly TimeSpan TicketLifetime = TimeSpan.FromMinutes(2);
        private static readonly TimeSpan SessionRetention = TimeSpan.FromMinutes(15);

        private sealed record TicketEntry(string SessionId, DateTimeOffset ExpiresAtUtc);

        private sealed record SessionEntry(
            string SessionId,
            DateTimeOffset ExpiresAtUtc,
            PairingSessionStatus Status,
            string? DeviceId,
            DateTimeOffset? PairedAtUtc);

        private readonly ConcurrentDictionary<string, TicketEntry> _tickets = new(StringComparer.Ordinal);
        private readonly ConcurrentDictionary<string, SessionEntry> _sessions = new(StringComparer.Ordinal);
        private readonly TimeProvider _timeProvider;

        public static ControlPairingTicketStore Shared { get; } = new();

        public event Action<PairingCompletedEvent>? PairingCompleted;

        public ControlPairingTicketStore(TimeProvider? timeProvider = null) =>
            _timeProvider = timeProvider ?? TimeProvider.System;

        public string Issue() => IssueSession().Ticket;

        public IssuedPairingTicket IssueSession()
        {
            var ticket = ToBase64Url(RandomNumberGenerator.GetBytes(32));
            var sessionId = ToBase64Url(RandomNumberGenerator.GetBytes(18));
            var now = _timeProvider.GetUtcNow();
            var expiresAt = now.Add(TicketLifetime);

            foreach (var old in _tickets)
                if (old.Value.ExpiresAtUtc <= now) _tickets.TryRemove(old.Key, out _);

            foreach (var old in _sessions)
            {
                var referenceTime = old.Value.PairedAtUtc ?? old.Value.ExpiresAtUtc;
                if (referenceTime.Add(SessionRetention) <= now)
                    _sessions.TryRemove(old.Key, out _);
            }

            _tickets[Hash(ticket)] = new TicketEntry(sessionId, expiresAt);
            _sessions[sessionId] = new SessionEntry(
                sessionId,
                expiresAt,
                PairingSessionStatus.Pending,
                DeviceId: null,
                PairedAtUtc: null);

            return new IssuedPairingTicket(sessionId, ticket, expiresAt);
        }

        public bool TryConsume(string? ticket) => TryConsume(ticket, out _);

        public bool TryConsume(string? ticket, out string? sessionId)
        {
            sessionId = null;
            if (string.IsNullOrEmpty(ticket) || ticket.Length > 128) return false;
            if (!_tickets.TryRemove(Hash(ticket), out var entry)) return false;

            if (entry.ExpiresAtUtc <= _timeProvider.GetUtcNow())
            {
                MarkExpired(entry.SessionId);
                return false;
            }

            sessionId = entry.SessionId;
            return true;
        }

        public void MarkPaired(string sessionId, string deviceId)
        {
            if (string.IsNullOrWhiteSpace(sessionId) || string.IsNullOrWhiteSpace(deviceId))
                return;

            var pairedAt = _timeProvider.GetUtcNow();
            var updated = false;
            _sessions.AddOrUpdate(
                sessionId,
                id =>
                {
                    updated = true;
                    return new SessionEntry(id, pairedAt, PairingSessionStatus.Paired, deviceId, pairedAt);
                },
                (_, existing) =>
                {
                    if (existing.Status == PairingSessionStatus.Paired)
                        return existing;

                    updated = true;
                    return existing with
                    {
                        Status = PairingSessionStatus.Paired,
                        DeviceId = deviceId,
                        PairedAtUtc = pairedAt,
                    };
                });

            if (!updated) return;

            var handlers = PairingCompleted;
            if (handlers is null) return;

            var evt = new PairingCompletedEvent(sessionId, deviceId, pairedAt);
            foreach (var subscriber in handlers.GetInvocationList())
            {
                try
                {
                    ((Action<PairingCompletedEvent>)subscriber)(evt);
                }
#pragma warning disable CA1031 // Isolate UI subscriber failures so pairing completion never breaks
                catch (Exception ex)
                {
                    NLog.LogManager.GetCurrentClassLogger().Debug(ex, "PairingCompleted subscriber failed.");
                }
#pragma warning restore CA1031
            }
        }

        public void MarkExpired(string sessionId)
        {
            if (string.IsNullOrWhiteSpace(sessionId)) return;
            _sessions.TryGetValue(sessionId, out var existing);
            if (existing is null || existing.Status != PairingSessionStatus.Pending) return;
            _sessions.TryUpdate(sessionId, existing with { Status = PairingSessionStatus.Expired }, existing);
        }

        public PairingSessionSnapshot? GetSession(string? sessionId)
        {
            if (string.IsNullOrWhiteSpace(sessionId) || sessionId.Length > 128) return null;
            if (!_sessions.TryGetValue(sessionId, out var entry)) return null;

            var status = entry.Status;
            if (status == PairingSessionStatus.Pending && _timeProvider.GetUtcNow() >= entry.ExpiresAtUtc)
            {
                status = PairingSessionStatus.Expired;
                _sessions.TryUpdate(sessionId, entry with { Status = status }, entry);
            }

            return new PairingSessionSnapshot(
                entry.SessionId,
                status,
                entry.ExpiresAtUtc,
                entry.DeviceId,
                entry.PairedAtUtc);
        }

        private static string Hash(string value) => Convert.ToHexString(
            SHA256.HashData(Encoding.UTF8.GetBytes(value))).ToLowerInvariant();

        private static string ToBase64Url(byte[] bytes) => Convert.ToBase64String(bytes)
            .TrimEnd('=').Replace('+', '-').Replace('/', '_');
    }
}
