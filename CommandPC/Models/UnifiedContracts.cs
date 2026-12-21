using System.Text.Json.Serialization;

namespace Command.Models
{
    /// <summary>
    /// Códigos canônicos de erro de contrato unificado (U1).
    /// Compartilhados entre CommandPC (.NET 8) e o app Android (Flutter).
    /// </summary>
    public static class CommandErrorCodes
    {
        public const string PermissionDenied = "PERMISSION_DENIED";
        public const string StreamBusy = "STREAM_BUSY";
        public const string SessionAlreadyActive = "SESSION_ALREADY_ACTIVE";
        public const string SessionExpired = "SESSION_EXPIRED";
        public const string SessionLocked = "SESSION_LOCKED";
        public const string NoActiveSession = "NO_ACTIVE_SESSION";
        public const string VersionIncompatible = "VERSION_INCOMPATIBLE";
        public const string IdempotencyConflict = "IDEMPOTENCY_CONFLICT";
        public const string OperationExpired = "OPERATION_EXPIRED";
        public const string UnknownOutcome = "UNKNOWN_OUTCOME";
        public const string RateLimited = "RATE_LIMITED";
        public const string DictationCommandBlocked = "DICTATION_COMMAND_BLOCKED";
    }

    /// <summary>
    /// Estados verificáveis de uma operação ou etapa de tarefa (U1.2 / U1.4).
    /// Não inclui sucesso otimista.
    /// </summary>
    [JsonConverter(typeof(JsonStringEnumConverter))]
    public enum OperationOutcomeState
    {
        Draft,
        AwaitingClarification,
        AwaitingConfirmation,
        Accepted,
        Executing,
        Paused,
        Completed,
        Partial,
        Cancelled,
        Failed,
        Unknown,
        Rejected
    }

    /// <summary>
    /// Modo explícito de entrada no assistente (U1.2).
    /// Um pedido em modo Dictation NUNCA executa ações nem passa pelo planejador.
    /// </summary>
    [JsonConverter(typeof(JsonStringEnumConverter))]
    public enum AssistantInputMode
    {
        Task,
        Dictation
    }

    /// <summary>
    /// Capacidade individual anunciada pelo host para um dispositivo autenticado.
    /// Schema disponível não concede autorização: o campo Permission reflete a role efetiva.
    /// </summary>
    public sealed record CapabilityEntry(
        string Id,
        bool Supported,
        bool Authorized,
        string MinHostVersion,
        string RequiredRole,
        string? Reason = null);

    /// <summary>
    /// Manifesto de capacidades do host CommandPC (U1.4).
    /// </summary>
    public sealed record CapabilitiesManifest(
        string HostId,
        string HostVersion,
        string ProtocolVersion,
        string EffectiveRole,
        DateTimeOffset GeneratedAtUtc,
        int TtlSeconds,
        IReadOnlyDictionary<string, CapabilityEntry> Capabilities)
    {
        public DateTimeOffset ExpiresAtUtc => GeneratedAtUtc.AddSeconds(TtlSeconds);
    }

    /// <summary>
    /// Envelope comum de comando com destino, identidade da operação e validade (U1.4).
    /// </summary>
    public sealed record OperationEnvelope(
        string RequestId,
        string PcId,
        string DeviceId,
        string PayloadHash,
        DateTimeOffset IssuedAtUtc,
        DateTimeOffset ExpiresAtUtc)
    {
        public bool IsExpired(DateTimeOffset nowUtc) => nowUtc >= ExpiresAtUtc;
    }

    /// <summary>
    /// Registro saneado de resultado de operação (sem áudio, transcrição, texto ou segredos).
    /// </summary>
    public sealed record OperationRecord(
        string RequestId,
        string PayloadHash,
        string Category,
        OperationOutcomeState State,
        string? ErrorCode,
        string? SummaryCode,
        DateTimeOffset RecordedAtUtc,
        DateTimeOffset ExpiresAtUtc);

    /// <summary>
    /// Limites de sessão de ditado por voz (U1.2 / Arara-voice).
    /// </summary>
    public sealed record DictationSessionLimits(
        int SampleRateHz = 16000,
        int Channels = 1,
        int BitsPerSample = 16,
        int MaxDurationSeconds = 120,
        long MaxTotalBytes = 4 * 1024 * 1024,
        bool CloudFallbackAllowed = false);

    /// <summary>
    /// Cabeçalho de bloco de áudio enviado em sessão autenticada de ditado.
    /// </summary>
    public sealed record DictationAudioChunkHeader(
        string SessionId,
        string PcId,
        int SequenceNumber,
        int ByteLength,
        bool IsFinal);

    /// <summary>
    /// Etapa individual tipada de um plano de tarefa (U1.2 / T1 / T3).
    /// </summary>
    public sealed record TaskPlanStep(
        string StepId,
        string ActionId,
        IReadOnlyDictionary<string, string> Parameters,
        bool RequiresConfirmation,
        string ExpectedVerification,
        string? Precondition = null);

    /// <summary>
    /// Proposta estruturada de plano para revisão do usuário antes da execução.
    /// </summary>
    public sealed record TaskPlanProposal(
        string PlanId,
        string PcId,
        AssistantInputMode Mode,
        string? SessionGeneration,
        DateTimeOffset ExpiresAtUtc,
        IReadOnlyList<TaskPlanStep> Steps,
        string? ClarificationPrompt = null)
    {
        public bool IsValidForExecution(DateTimeOffset nowUtc) =>
            Mode == AssistantInputMode.Task &&
            string.IsNullOrWhiteSpace(ClarificationPrompt) &&
            Steps.Count > 0 &&
            nowUtc < ExpiresAtUtc;
    }

    /// <summary>
    /// Estado saneado de execução de uma tarefa (sem conteúdo privado em logs).
    /// </summary>
    public sealed record TaskExecutionSnapshot(
        string TaskId,
        string PcId,
        AssistantInputMode Mode,
        OperationOutcomeState State,
        int CompletedSteps,
        int TotalSteps,
        string? ActiveStepId,
        string? ErrorCode,
        DateTimeOffset UpdatedAtUtc);
}
