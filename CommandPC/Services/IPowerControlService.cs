using Command.Models;

namespace Command.Services
{
    public interface IPowerControlService
    {
        NetworkWakeInfoDto GetWakeInfo();
        PowerActionResultDto ExecutePowerAction(PowerActionRequest request, string? deviceId = null);
        ScheduledPowerActionDto GetScheduledPowerAction();
        CancelScheduledPowerActionResultDto CancelScheduledPowerAction(string? scheduleId = null, string? deviceId = null);
        LidPowerPolicyStatusDto GetLidPolicyStatus();
        LidPowerPolicyStatusDto SetLidPolicy(LidPowerPolicyUpdateRequest request, string? deviceId = null);
        string FormatMacAddress(byte[]? physicalBytes);
        bool IsValidMacAddress(string? macAddress);
        string NormalizeMacAddress(string? macAddress);
    }
}
