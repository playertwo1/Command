using System;
using Command.Models;

namespace Command.Services
{
    public enum LidCloseAction
    {
        DoNothing,
        Sleep,
        Hibernate,
        Shutdown
    }

    public sealed record PowerPolicySnapshot(
        LidCloseAction AcLidAction,
        LidCloseAction DcLidAction,
        DateTimeOffset CapturedAtUtc);

    public sealed record AutonomousModeLease(
        string LeaseId,
        PowerPolicySnapshot OriginalPolicy,
        PowerPolicySnapshot AppliedPolicy,
        int BatteryAlertThresholdPercent,
        DateTimeOffset StartedAtUtc,
        DateTimeOffset ExpiresAtUtc);

    public sealed record PowerRestoreResult(
        bool Restored,
        bool ManualOverrideDetected,
        string StatusCode,
        PowerPolicySnapshot ResultingPolicy);

    /// <summary>
    /// Guarda de políticas de energia, tampa e modo autônomo (U6 / reconciliado de N4).
    /// Preserva configuração original, nunca sobrescreve ajuste manual posterior do usuário e
    /// trata perda de confirmação como resultado Unknown sem repetição automática.
    /// </summary>
    public sealed class PowerPolicyGuardService
    {
        private readonly TimeProvider _time;
        private AutonomousModeLease? _activeLease;
        private readonly object _lock = new();

        public PowerPolicyGuardService(TimeProvider? time = null)
        {
            _time = time ?? TimeProvider.System;
        }

        public AutonomousModeLease? ActiveLease
        {
            get { lock (_lock) return _activeLease; }
        }

        public AutonomousModeLease BeginAutonomousMode(
            PowerPolicySnapshot currentPolicy,
            PowerPolicySnapshot desiredPolicy,
            TimeSpan duration,
            int batteryAlertThresholdPercent = 25)
        {
            var now = _time.GetUtcNow();
            var safeThreshold = Math.Clamp(batteryAlertThresholdPercent, 5, 80);
            var safeDuration = duration <= TimeSpan.Zero ? TimeSpan.FromMinutes(30) : duration;

            var lease = new AutonomousModeLease(
                LeaseId: Guid.NewGuid().ToString("N"),
                OriginalPolicy: currentPolicy,
                AppliedPolicy: desiredPolicy,
                BatteryAlertThresholdPercent: safeThreshold,
                StartedAtUtc: now,
                ExpiresAtUtc: now.Add(safeDuration));

            lock (_lock) _activeLease = lease;
            return lease;
        }

        public bool IsLeaseExpired()
        {
            lock (_lock)
            {
                return _activeLease is not null && _time.GetUtcNow() >= _activeLease.ExpiresAtUtc;
            }
        }

        public PowerRestoreResult EvaluateRestore(PowerPolicySnapshot observedCurrentPolicy)
        {
            AutonomousModeLease? lease;
            lock (_lock)
            {
                lease = _activeLease;
                _activeLease = null;
            }

            if (lease is null)
            {
                return new PowerRestoreResult(
                    Restored: false,
                    ManualOverrideDetected: false,
                    StatusCode: "NO_ACTIVE_LEASE",
                    ResultingPolicy: observedCurrentPolicy);
            }

            // Se o usuário alterou manualmente após aplicarmos o modo autônomo, preserva a escolha manual!
            if (observedCurrentPolicy.AcLidAction != lease.AppliedPolicy.AcLidAction ||
                observedCurrentPolicy.DcLidAction != lease.AppliedPolicy.DcLidAction)
            {
                return new PowerRestoreResult(
                    Restored: false,
                    ManualOverrideDetected: true,
                    StatusCode: "MANUAL_OVERRIDE_PRESERVED",
                    ResultingPolicy: observedCurrentPolicy);
            }

            return new PowerRestoreResult(
                Restored: true,
                ManualOverrideDetected: false,
                StatusCode: "ORIGINAL_POLICY_RESTORED",
                ResultingPolicy: lease.OriginalPolicy);
        }

        public static OperationOutcomeState ClassifySuspendedTransition(bool confirmationReceived) =>
            confirmationReceived ? OperationOutcomeState.Completed : OperationOutcomeState.Unknown;
    }
}
