using System;
using System.Collections.Concurrent;
using System.Collections.Generic;
using System.Globalization;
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
        DateTimeOffset ExpiresAtUtc,
        string Pin = "");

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
        public const int MaxFailedPinAttempts = 5;
        private static readonly TimeSpan SessionRetention = TimeSpan.FromMinutes(15);

        private sealed record TicketEntry(string SessionId, DateTimeOffset ExpiresAtUtc);

        private sealed class PinEntry
        {
            public PinEntry(string sessionId, string ticketHash, string pinHash, DateTimeOffset expiresAtUtc)
            {
                SessionId = sessionId;
                TicketHash = ticketHash;
                PinHash = pinHash;
                ExpiresAtUtc = expiresAtUtc;
            }

            public string SessionId { get; }
            public string TicketHash { get; }
            public string PinHash { get; }
            public DateTimeOffset ExpiresAtUtc { get; }
            public int FailedAttempts { get; set; }
        }

        private sealed record SessionEntry(
            string SessionId,
            DateTimeOffset ExpiresAtUtc,
            PairingSessionStatus Status,
            string? DeviceId,
            DateTimeOffset? PairedAtUtc);

        private readonly ConcurrentDictionary<string, TicketEntry> _tickets = new(StringComparer.Ordinal);
        private readonly ConcurrentDictionary<string, SessionEntry> _sessions = new(StringComparer.Ordinal);
        private readonly Dictionary<string, PinEntry> _pinsBySession = new(StringComparer.Ordinal);
        private readonly object _pinLock = new();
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
            var ticketHash = Hash(ticket);

            foreach (var old in _tickets)
                if (old.Value.ExpiresAtUtc <= now) _tickets.TryRemove(old.Key, out _);

            foreach (var old in _sessions)
            {
                var referenceTime = old.Value.PairedAtUtc ?? old.Value.ExpiresAtUtc;
                if (referenceTime.Add(SessionRetention) <= now)
                    _sessions.TryRemove(old.Key, out _);
            }

            string pin;
            lock (_pinLock)
            {
                PruneExpiredPinsLocked(now);
                pin = GenerateUniquePinLocked();
                var pinHash = Hash(pin);
                _pinsBySession[sessionId] = new PinEntry(sessionId, ticketHash, pinHash, expiresAt);
            }

            _tickets[ticketHash] = new TicketEntry(sessionId, expiresAt);
            _sessions[sessionId] = new SessionEntry(
                sessionId,
                expiresAt,
                PairingSessionStatus.Pending,
                DeviceId: null,
                PairedAtUtc: null);

            return new IssuedPairingTicket(sessionId, ticket, expiresAt, pin);
        }

        public bool TryConsume(string? ticket) => TryConsume(ticket, out _);

        public bool TryConsume(string? ticket, out string? sessionId)
        {
            sessionId = null;
            if (string.IsNullOrEmpty(ticket) || ticket.Length > 128) return false;
            var ticketHash = Hash(ticket);

            TicketEntry? entry;
            lock (_pinLock)
            {
                if (!_tickets.TryRemove(ticketHash, out entry)) return false;
                _pinsBySession.Remove(entry.SessionId);
            }

            if (entry.ExpiresAtUtc <= _timeProvider.GetUtcNow())
            {
                MarkExpired(entry.SessionId);
                return false;
            }

            sessionId = entry.SessionId;
            return true;
        }

        public bool TryConsumePin(string? pin, out string? sessionId)
        {
            sessionId = null;
            var now = _timeProvider.GetUtcNow();
            var normalizedPin = NormalizePin(pin);
            var pinHash = normalizedPin is not null ? Hash(normalizedPin) : null;
            List<string>? expiredSessions = null;

            lock (_pinLock)
            {
                PruneExpiredPinsLocked(now, ref expiredSessions);

                if (pinHash is not null)
                {
                    foreach (var entry in _pinsBySession.Values)
                    {
                        if (CryptographicOperations.FixedTimeEquals(
                            Encoding.UTF8.GetBytes(entry.PinHash),
                            Encoding.UTF8.GetBytes(pinHash)))
                        {
                            _pinsBySession.Remove(entry.SessionId);
                            _tickets.TryRemove(entry.TicketHash, out _);
                            sessionId = entry.SessionId;
                            break;
                        }
                    }
                }

                if (sessionId is null)
                {
                    List<string>? lockedOutSessions = null;
                    foreach (var entry in _pinsBySession.Values)
                    {
                        entry.FailedAttempts++;
                        if (entry.FailedAttempts >= MaxFailedPinAttempts)
                        {
                            lockedOutSessions ??= new List<string>();
                            lockedOutSessions.Add(entry.SessionId);
                        }
                    }

                    if (lockedOutSessions is not null)
                    {
                        foreach (var lockedId in lockedOutSessions)
                        {
                            if (_pinsBySession.Remove(lockedId, out var removed))
                            {
                                _tickets.TryRemove(removed.TicketHash, out _);
                            }

                            expiredSessions ??= new List<string>();
                            expiredSessions.Add(lockedId);
                        }
                    }
                }
            }

            if (expiredSessions is not null)
            {
                foreach (var expiredId in expiredSessions)
                {
                    MarkExpired(expiredId);
                }
            }

            return sessionId is not null;
        }

        private void PruneExpiredPinsLocked(DateTimeOffset now)
        {
            List<string>? ignored = null;
            PruneExpiredPinsLocked(now, ref ignored);
        }

        private void PruneExpiredPinsLocked(DateTimeOffset now, ref List<string>? expiredSessions)
        {
            List<string>? toRemove = null;
            foreach (var kv in _pinsBySession)
            {
                if (kv.Value.ExpiresAtUtc <= now)
                {
                    toRemove ??= new List<string>();
                    toRemove.Add(kv.Key);
                }
            }

            if (toRemove is null) return;
            foreach (var id in toRemove)
            {
                if (_pinsBySession.Remove(id, out var removed))
                {
                    _tickets.TryRemove(removed.TicketHash, out _);
                }

                expiredSessions ??= new List<string>();
                expiredSessions.Add(id);
            }
        }

        private string GenerateUniquePinLocked()
        {
            for (var attempt = 0; attempt < 16; attempt++)
            {
                var candidate = RandomNumberGenerator.GetInt32(0, 1_000_000)
                    .ToString("D6", CultureInfo.InvariantCulture);
                var candidateHash = Hash(candidate);
                var collision = false;
                foreach (var existing in _pinsBySession.Values)
                {
                    if (string.Equals(existing.PinHash, candidateHash, StringComparison.Ordinal))
                    {
                        collision = true;
                        break;
                    }
                }

                if (!collision) return candidate;
            }

            return RandomNumberGenerator.GetInt32(0, 1_000_000)
                .ToString("D6", CultureInfo.InvariantCulture);
        }

        internal static string? NormalizePin(string? pin)
        {
            if (string.IsNullOrWhiteSpace(pin) || pin.Length > 32) return null;
            Span<char> digits = stackalloc char[6];
            var count = 0;
            foreach (var ch in pin)
            {
                if (ch is ' ' or '-' or '\t') continue;
                if (ch < '0' || ch > '9') return null;
                if (count >= 6) return null;
                digits[count++] = ch;
            }

            return count == 6 ? new string(digits) : null;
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
