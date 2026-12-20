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
        public string SessionId { get; }
        public string PcId { get; }
        public string DeviceId { get; }
        public AssistantInputMode Mode { get; }
        public DictationSessionLimits Limits { get; }
        public DateTimeOffset StartedAtUtc { get; }
        public DictationSessionState State { get; set; } = DictationSessionState.Recording;
        public long TotalBytesReceived { get; set; }
        public int NextExpectedSequence { get; set; }
        public string? ReviewedTargetFocusToken { get; set; }
        private readonly List<byte[]> _audioBuffers = new();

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
        }

        public void AddChunk(byte[] bytes)
        {
            _audioBuffers.Add(bytes);
            TotalBytesReceived += bytes.Length;
            NextExpectedSequence++;
        }

        public int BufferedChunkCount => _audioBuffers.Count;

        /// <summary>Zera e descarta todos os buffers de áudio da memória (T2.1 / privacidade).</summary>
        public void DiscardAudio()
        {
            foreach (var buf in _audioBuffers)
            {
                Array.Clear(buf, 0, buf.Length);
            }
            _audioBuffers.Clear();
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
        private readonly DictationSessionLimits _defaultLimits;
        private readonly TimeProvider _time;

        public DictationSessionService(
            DictationSessionLimits? defaultLimits = null,
            TimeProvider? time = null)
        {
            _defaultLimits = defaultLimits ?? new DictationSessionLimits();
            _time = time ?? TimeProvider.System;
        }

        public DictationSessionLimits DefaultLimits => _defaultLimits;

        public DictationSessionRecord StartSession(string pcId, string deviceId, AssistantInputMode mode)
        {
            var id = Guid.NewGuid().ToString("N");
            var record = new DictationSessionRecord(id, pcId, deviceId, mode, _defaultLimits, _time.GetUtcNow());
            _sessions[id] = record;
            return record;
        }

        public DictationSessionRecord? GetSession(string sessionId) =>
            _sessions.TryGetValue(sessionId, out var r) ? r : null;

        public DictationOperationResult AppendChunk(DictationAudioChunkHeader header, byte[] payload)
        {
            if (!_sessions.TryGetValue(header.SessionId, out var session))
                return new(false, DictationSessionState.Rejected, "SESSION_NOT_FOUND");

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
            if (header.IsFinal)
            {
                session.State = DictationSessionState.AwaitingReview;
            }
            return new(true, session.State);
        }

        public DictationOperationResult CancelSession(string sessionId)
        {
            if (!_sessions.TryGetValue(sessionId, out var session))
                return new(false, DictationSessionState.Rejected, "SESSION_NOT_FOUND");

            session.State = DictationSessionState.Cancelled;
            session.DiscardAudio();
            return new(true, DictationSessionState.Cancelled);
        }

        public void SetReviewFocusToken(string sessionId, string focusToken)
        {
            if (_sessions.TryGetValue(sessionId, out var session) &&
                session.State == DictationSessionState.AwaitingReview)
            {
                session.ReviewedTargetFocusToken = focusToken;
            }
        }

        public DictationOperationResult ValidateCommit(
            string sessionId,
            string currentFocusToken,
            string text,
            bool isProtectedField = false)
        {
            if (!_sessions.TryGetValue(sessionId, out var session))
                return new(false, DictationSessionState.Rejected, "SESSION_NOT_FOUND");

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
            session.DiscardAudio();
            return new(true, DictationSessionState.Committed, Text: text);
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
