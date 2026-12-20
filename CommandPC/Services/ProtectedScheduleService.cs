using System;
using System.Collections.Concurrent;

namespace Command.Services
{
    public enum ScheduleDecisionKind
    {
        Execute,
        SuppressedDuplicate,
        Expired,
        DeferredUserActive,
        RecoveryCapReached
    }

    public sealed record ProtectedScheduleRule(
        string RuleId,
        string ActionId,
        TimeSpan Cooldown,
        TimeSpan MaxLateWindow,
        bool DeferWhenUserActive = true,
        int MaxRecoveryAttempts = 3);

    public sealed record ScheduleDecision(
        ScheduleDecisionKind Kind,
        string ReasonCode);

    /// <summary>
    /// Agendador protegido e limitador de recuperação para apps/agentes/rotinas (U7 / N5 + N6).
    /// Impede disparos duplicados, ignora agendamentos expirados após suspensão, respeita
    /// atividade do usuário e limita tentativas de recuperação.
    /// </summary>
    public sealed class ProtectedScheduleService
    {
        private readonly ConcurrentDictionary<string, DateTimeOffset> _lastFiredUtc = new(StringComparer.Ordinal);
        private readonly ConcurrentDictionary<string, int> _recoveryAttempts = new(StringComparer.Ordinal);
        private readonly TimeProvider _time;

        public ProtectedScheduleService(TimeProvider? time = null)
        {
            _time = time ?? TimeProvider.System;
        }

        public ScheduleDecision Evaluate(
            ProtectedScheduleRule rule,
            DateTimeOffset scheduledForUtc,
            bool isUserActive = false,
            bool isRecoveryAttempt = false)
        {
            ArgumentNullException.ThrowIfNull(rule);
            var now = _time.GetUtcNow();

            if (now - scheduledForUtc > rule.MaxLateWindow)
            {
                return new(ScheduleDecisionKind.Expired, "SCHEDULE_WINDOW_EXPIRED");
            }

            if (rule.DeferWhenUserActive && isUserActive)
            {
                return new(ScheduleDecisionKind.DeferredUserActive, "USER_ACTIVE");
            }

            if (_lastFiredUtc.TryGetValue(rule.RuleId, out var lastFired) &&
                now - lastFired < rule.Cooldown)
            {
                return new(ScheduleDecisionKind.SuppressedDuplicate, "DUPLICATE_WITHIN_COOLDOWN");
            }

            if (isRecoveryAttempt)
            {
                var attempts = _recoveryAttempts.AddOrUpdate(rule.RuleId, 1, (_, count) => count + 1);
                if (attempts > rule.MaxRecoveryAttempts)
                {
                    return new(ScheduleDecisionKind.RecoveryCapReached, "RECOVERY_CAP_REACHED");
                }
            }

            _lastFiredUtc[rule.RuleId] = now;
            return new(ScheduleDecisionKind.Execute, "ALLOWED");
        }

        public void ResetRecoveryCounter(string ruleId) => _recoveryAttempts.TryRemove(ruleId, out _);
    }
}
