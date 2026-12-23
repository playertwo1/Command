using System;
using System.Collections.Concurrent;
using System.Collections.Generic;
using System.Linq;
using Command.Models;

namespace Command.Services
{
    public enum DictationSessionState
    {
        Recording,
        AwaitingReview,
        Committed,
        Cancelled,
        Rejected
    }

    public sealed class DictationSessionRecord
    {
        private readonly object _sync = new();
        private readonly List<byte[]> _audioBuffers = new();

        public string SessionId { get; }
        public string PcId { get; }
        public string DeviceId { get; }
        public AssistantInputMode Mode { get; }
        public DictationSessionLimits Limits { get; }
        public DateTimeOffset StartedAtUtc { get; }
        public DateTimeOffset LastActivityAtUtc { get; internal set; }
        public DateTimeOffset? CompletedAtUtc { get; internal set; }
        public DictationSessionState State { get; set; } = DictationSessionState.Recording;
        public long TotalBytesReceived { get; set; }
        public int NextExpectedSequence { get; set; }
        public string? ReviewedTargetFocusToken { get; set; }
        internal bool IsEvicted { get; set; }
        internal object SyncRoot => _sync;

        public bool IsTerminal => State is DictationSessionState.Committed
            or DictationSessionState.Cancelled
            or DictationSessionState.Rejected;

        public DictationSessionRecord(
            string sessionId,
            string pcId,
            string deviceId,
            AssistantInputMode mode,
            DictationSessionLimits limits,
            DateTimeOffset startedAtUtc)
        {
            SessionId = sessionId;
            PcId = pcId;
            DeviceId = deviceId;
            Mode = mode;
            Limits = limits;
            StartedAtUtc = startedAtUtc;
            LastActivityAtUtc = startedAtUtc;
        }

        public void AddChunk(byte[] bytes)
        {
            lock (_sync)
            {
                _audioBuffers.Add(bytes);
                TotalBytesReceived += bytes.Length;
                NextExpectedSequence++;
            }
        }

        public int BufferedChunkCount
        {
            get
            {
                lock (_sync)
                {
                    return _audioBuffers.Count;
                }
            }
        }

        /// <summary>Zera e descarta todos os buffers de áudio da memória (T2.1 / privacidade).</summary>
        public void DiscardAudio()
        {
            lock (_sync)
            {
                foreach (var buf in _audioBuffers)
                {
                    Array.Clear(buf, 0, buf.Length);
                }
                _audioBuffers.Clear();
            }
        }
    }

    public sealed record DictationOperationResult(
        bool Ok,
        DictationSessionState State,
        string? ErrorCode = null,
        string? Text = null);

    /// <summary>
    /// Gerencia sessões locais de captura de voz e ditado (T2).
    /// Zero fallback de nuvem, zero persistência de áudio, descarte imediato ao cancelar/concluir,
    /// validação de foco no envio literal (sem Enter) e dicionário/snippets sob controle do usuário.
    /// </summary>
    public sealed class DictationSessionService
    {
        private readonly ConcurrentDictionary<string, DictationSessionRecord> _sessions = new(StringComparer.Ordinal);
        private readonly object _evictionLock = new();
        private readonly DictationSessionLimits _defaultLimits;
        private readonly TimeProvider _time;
        private readonly TimeSpan _activeSessionTtl;
        private readonly TimeSpan _terminalSessionTtl;
        private readonly int _maxSessions;

        public DictationSessionService(
            DictationSessionLimits? defaultLimits = null,
            TimeProvider? time = null,
            TimeSpan? activeSessionTtl = null,
            TimeSpan? terminalSessionTtl = null,
            int maxSessions = 64)
        {
            _defaultLimits = defaultLimits ?? new DictationSessionLimits();
            _time = time ?? TimeProvider.System;
            _activeSessionTtl = activeSessionTtl ?? TimeSpan.FromSeconds(Math.Max(_defaultLimits.MaxDurationSeconds, 60) + 60);
            _terminalSessionTtl = terminalSessionTtl ?? TimeSpan.FromMinutes(2);
            _maxSessions = Math.Max(1, maxSessions);
        }

        public DictationSessionLimits DefaultLimits => _defaultLimits;
        public int SessionCount => _sessions.Count;

        public DictationSessionRecord StartSession(string pcId, string deviceId, AssistantInputMode mode)
        {
            var now = _time.GetUtcNow();
            lock (_evictionLock)
            {
                PruneExpired(now);
                EvictForCapacity(now);

                var id = Guid.NewGuid().ToString("N");
                var record = new DictationSessionRecord(id, pcId, deviceId, mode, _defaultLimits, now);
                _sessions[id] = record;
                return record;
            }
        }

        public DictationSessionRecord? GetSession(string sessionId)
        {
            var now = _time.GetUtcNow();
            PruneExpired(now);
            return _sessions.TryGetValue(sessionId, out var r) ? r : null;
        }

        public int PruneExpired(DateTimeOffset? nowUtc = null)
        {
            var now = nowUtc ?? _time.GetUtcNow();
            var removed = 0;

            foreach (var pair in _sessions)
            {
                var session = pair.Value;
                lock (session.SyncRoot)
                {
                    if (session.IsEvicted || !IsExpired(session, now))
                        continue;

                    EvictSessionLocked(session, now);
                    removed++;
                }
            }

            return removed;
        }

        public DictationOperationResult AppendChunk(DictationAudioChunkHeader header, byte[] payload)
        {
            var now = _time.GetUtcNow();
            PruneExpired(now);

            if (!_sessions.TryGetValue(header.SessionId, out var session))
                return new(false, DictationSessionState.Rejected, "SESSION_NOT_FOUND");

            lock (session.SyncRoot)
            {
                if (session.IsEvicted || IsExpired(session, now))
                {
                    if (!session.IsEvicted)
                        EvictSessionLocked(session, now);
                    return new(false, DictationSessionState.Rejected, "SESSION_NOT_FOUND");
                }

                if (!string.Equals(session.PcId, header.PcId, StringComparison.OrdinalIgnoreCase))
                    return new(false, session.State, "PC_MISMATCH");

                if (session.State != DictationSessionState.Recording)
                    return new(false, session.State, "SESSION_NOT_RECORDING");

                if (header.SequenceNumber != session.NextExpectedSequence)
                    return new(false, session.State, "OUT_OF_ORDER_CHUNK");

                if (payload.Length != header.ByteLength ||
                    session.TotalBytesReceived + payload.Length > session.Limits.MaxTotalBytes)
                {
                    return new(false, session.State, "AUDIO_LIMIT_EXCEEDED");
                }

                session.AddChunk(payload);
                session.LastActivityAtUtc = now;
                if (header.IsFinal)
                {
                    session.State = DictationSessionState.AwaitingReview;
                }
                return new(true, session.State);
            }
        }

        public DictationOperationResult CancelSession(string sessionId)
        {
            var now = _time.GetUtcNow();
            PruneExpired(now);

            if (!_sessions.TryGetValue(sessionId, out var session))
                return new(false, DictationSessionState.Rejected, "SESSION_NOT_FOUND");

            lock (session.SyncRoot)
            {
                if (session.IsEvicted)
                    return new(false, DictationSessionState.Rejected, "SESSION_NOT_FOUND");

                session.State = DictationSessionState.Cancelled;
                session.LastActivityAtUtc = now;
                session.CompletedAtUtc ??= now;
                session.DiscardAudio();
                return new(true, DictationSessionState.Cancelled);
            }
        }

        public DictationOperationResult SetReviewFocusToken(string sessionId, string focusToken)
        {
            var now = _time.GetUtcNow();
            PruneExpired(now);

            if (!_sessions.TryGetValue(sessionId, out var session))
                return new(false, DictationSessionState.Rejected, "SESSION_NOT_FOUND");

            lock (session.SyncRoot)
            {
                if (session.IsEvicted || IsExpired(session, now))
                {
                    if (!session.IsEvicted)
                        EvictSessionLocked(session, now);
                    return new(false, DictationSessionState.Rejected, "SESSION_NOT_FOUND");
                }

                if (session.State != DictationSessionState.AwaitingReview)
                    return new(false, session.State, "INVALID_SESSION_STATE");

                if (string.IsNullOrWhiteSpace(focusToken))
                    return new(false, session.State, "INVALID_FOCUS_TOKEN");

                session.ReviewedTargetFocusToken = focusToken;
                session.LastActivityAtUtc = now;
                return new(true, session.State);
            }
        }

        public DictationOperationResult ValidateCommit(
            string sessionId,
            string currentFocusToken,
            string text,
            bool isProtectedField = false)
        {
            var now = _time.GetUtcNow();
            PruneExpired(now);

            if (!_sessions.TryGetValue(sessionId, out var session))
                return new(false, DictationSessionState.Rejected, "SESSION_NOT_FOUND");

            lock (session.SyncRoot)
            {
                if (session.IsEvicted || IsExpired(session, now))
                {
                    if (!session.IsEvicted)
                        EvictSessionLocked(session, now);
                    return new(false, DictationSessionState.Rejected, "SESSION_NOT_FOUND");
                }

                if (session.Mode != AssistantInputMode.Dictation)
                    return new(false, DictationSessionState.Rejected, CommandErrorCodes.DictationCommandBlocked);

                if (session.State != DictationSessionState.AwaitingReview)
                    return new(false, session.State, "INVALID_SESSION_STATE");

                if (isProtectedField)
                    return new(false, session.State, "PROTECTED_FIELD_BLOCKED");

                if (string.IsNullOrWhiteSpace(session.ReviewedTargetFocusToken) ||
                    !string.Equals(session.ReviewedTargetFocusToken, currentFocusToken, StringComparison.Ordinal))
                {
                    return new(false, session.State, "FOCUS_CHANGED");
                }

                session.State = DictationSessionState.Committed;
                session.LastActivityAtUtc = now;
                session.CompletedAtUtc = now;
                session.DiscardAudio();
                return new(true, DictationSessionState.Committed, Text: text);
            }
        }

        private bool IsExpired(DictationSessionRecord session, DateTimeOffset now)
        {
            if (session.IsTerminal)
            {
                var terminalSince = session.CompletedAtUtc ?? session.LastActivityAtUtc;
                return now - terminalSince >= _terminalSessionTtl;
            }

            return now - session.LastActivityAtUtc >= _activeSessionTtl;
        }

        private void EvictForCapacity(DateTimeOffset now)
        {
            while (_sessions.Count >= _maxSessions)
            {
                var candidate = SelectEvictionCandidate();
                if (candidate is null)
                    break;

                lock (candidate.SyncRoot)
                {
                    if (!candidate.IsEvicted)
                    {
                        EvictSessionLocked(candidate, now);
                    }
                    else
                    {
                        _sessions.TryRemove(new KeyValuePair<string, DictationSessionRecord>(candidate.SessionId, candidate));
                    }
                }
            }
        }

        private DictationSessionRecord? SelectEvictionCandidate()
        {
            DictationSessionRecord? oldestTerminal = null;
            DateTimeOffset oldestTerminalTime = DateTimeOffset.MaxValue;
            DictationSessionRecord? oldestActive = null;
            DateTimeOffset oldestActiveTime = DateTimeOffset.MaxValue;

            foreach (var session in _sessions.Values)
            {
                lock (session.SyncRoot)
                {
                    if (session.IsEvicted)
                        continue;

                    if (session.IsTerminal)
                    {
                        var ts = session.CompletedAtUtc ?? session.LastActivityAtUtc;
                        if (ts < oldestTerminalTime)
                        {
                            oldestTerminalTime = ts;
                            oldestTerminal = session;
                        }
                    }
                    else
                    {
                        var ts = session.LastActivityAtUtc;
                        if (ts < oldestActiveTime)
                        {
                            oldestActiveTime = ts;
                            oldestActive = session;
                        }
                    }
                }
            }

            return oldestTerminal ?? oldestActive;
        }

        private void EvictSessionLocked(DictationSessionRecord session, DateTimeOffset now)
        {
            if (!session.IsTerminal)
            {
                session.State = DictationSessionState.Cancelled;
                session.CompletedAtUtc = now;
            }

            session.DiscardAudio();
            session.IsEvicted = true;
            _sessions.TryRemove(new KeyValuePair<string, DictationSessionRecord>(session.SessionId, session));
        }

        /// <summary>
        /// Aplica dicionário de termos e expansão exata de snippets (somente em ditado literal).
        /// Nunca executa comandos ou interpreta intenções.
        /// </summary>
        public static string ApplyVocabularyAndSnippets(
            string rawText,
            IReadOnlyDictionary<string, string>? dictionary = null,
            IReadOnlyDictionary<string, string>? snippets = null)
        {
            if (string.IsNullOrEmpty(rawText)) return rawText;

            var trimmed = rawText.Trim();
            if (snippets is not null && snippets.TryGetValue(trimmed, out var expanded))
            {
                return expanded;
            }

            var output = rawText;
            if (dictionary is not null)
            {
                foreach (var (from, to) in dictionary)
                {
                    if (!string.IsNullOrEmpty(from))
                    {
                        output = output.Replace(from, to, StringComparison.OrdinalIgnoreCase);
                    }
                }
            }
            return output;
        }
    }
}
