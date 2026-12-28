using System;
using System.Collections.Generic;
using System.Text.Json.Serialization;

namespace Command.Models
{
    public class WakeNetworkInterfaceDto
    {
        [JsonPropertyName("name")]
        public string Name { get; set; } = string.Empty;

        [JsonPropertyName("description")]
        public string Description { get; set; } = string.Empty;

        [JsonPropertyName("interfaceType")]
        public string InterfaceType { get; set; } = "unknown"; // "ethernet", "wifi", "virtual", "unknown"

        [JsonPropertyName("macAddress")]
        public string MacAddress { get; set; } = string.Empty;

        [JsonPropertyName("localIp")]
        public string LocalIp { get; set; } = string.Empty;

        [JsonPropertyName("subnetMask")]
        public string SubnetMask { get; set; } = string.Empty;

        [JsonPropertyName("broadcastIp")]
        public string BroadcastIp { get; set; } = "255.255.255.255";

        [JsonPropertyName("isEthernet")]
        public bool IsEthernet { get; set; }

        [JsonPropertyName("isTailscaleOrVpn")]
        public bool IsTailscaleOrVpn { get; set; }

        [JsonPropertyName("recommended")]
        public bool Recommended { get; set; }

        [JsonPropertyName("warning")]
        public string? Warning { get; set; }
    }

    public class NetworkWakeInfoDto
    {
        [JsonPropertyName("hostName")]
        public string HostName { get; set; } = string.Empty;

        [JsonPropertyName("macAddress")]
        public string MacAddress { get; set; } = string.Empty; // Formato: "AA:BB:CC:DD:EE:FF"

        [JsonPropertyName("localIp")]
        public string LocalIp { get; set; } = string.Empty;

        [JsonPropertyName("subnetMask")]
        public string SubnetMask { get; set; } = string.Empty;

        [JsonPropertyName("broadcastIp")]
        public string BroadcastIp { get; set; } = "255.255.255.255";

        [JsonPropertyName("wolPort")]
        public int WolPort { get; set; } = 9;

        [JsonPropertyName("supportsWakeOnLan")]
        public bool SupportsWakeOnLan { get; set; } = true;

        [JsonPropertyName("interfaceName")]
        public string InterfaceName { get; set; } = string.Empty;

        [JsonPropertyName("interfaceDescription")]
        public string InterfaceDescription { get; set; } = string.Empty;

        [JsonPropertyName("interfaceType")]
        public string InterfaceType { get; set; } = "unknown"; // "ethernet", "wifi", "virtual", "unknown"

        [JsonPropertyName("isEthernet")]
        public bool IsEthernet { get; set; }

        [JsonPropertyName("isTailscaleOrVpn")]
        public bool IsTailscaleOrVpn { get; set; }

        [JsonPropertyName("readiness")]
        public string Readiness { get; set; } = "unsupported"; // "ready", "warning", "unsupported"

        [JsonPropertyName("diagnosticMessage")]
        public string DiagnosticMessage { get; set; } = string.Empty;

        [JsonPropertyName("diagnosticSteps")]
        public List<string> DiagnosticSteps { get; set; } = new();

        [JsonPropertyName("candidateInterfaces")]
        public List<WakeNetworkInterfaceDto> CandidateInterfaces { get; set; } = new();
    }

    public class PowerActionRequest
    {
        [JsonPropertyName("action")]
        public string Action { get; set; } = string.Empty; // lock, sleep, hibernate, logoff, shutdown, restart ou display_off

        [JsonPropertyName("confirmed")]
        public bool Confirmed { get; set; }

        [JsonPropertyName("requestId")]
        public string? RequestId { get; set; }

        [JsonPropertyName("delaySeconds")]
        public int? DelaySeconds { get; set; }

        [JsonPropertyName("replaceExisting")]
        public bool ReplaceExisting { get; set; }
    }

    public class ScheduledPowerActionDto
    {
        [JsonPropertyName("active")]
        public bool Active { get; set; }

        [JsonPropertyName("scheduleId")]
        public string? ScheduleId { get; set; }

        [JsonPropertyName("action")]
        public string? Action { get; set; }

        [JsonPropertyName("scheduledAtUtc")]
        public DateTime? ScheduledAtUtc { get; set; }

        [JsonPropertyName("executeAtUtc")]
        public DateTime? ExecuteAtUtc { get; set; }

        [JsonPropertyName("remainingSeconds")]
        public int RemainingSeconds { get; set; }

        [JsonPropertyName("jobId")]
        public string? JobId { get; set; }

        [JsonPropertyName("requestedByDeviceId")]
        public string? RequestedByDeviceId { get; set; }

        [JsonPropertyName("message")]
        public string? Message { get; set; }

        public static ScheduledPowerActionDto Inactive() => new()
        {
            Active = false,
            RemainingSeconds = 0
        };
    }

    public class CancelScheduledPowerActionRequest
    {
        [JsonPropertyName("scheduleId")]
        public string? ScheduleId { get; set; }

        [JsonPropertyName("requestId")]
        public string? RequestId { get; set; }
    }

    public class CancelScheduledPowerActionResultDto
    {
        [JsonPropertyName("success")]
        public bool Success { get; set; }

        [JsonPropertyName("cancelled")]
        public bool Cancelled { get; set; }

        [JsonPropertyName("scheduleId")]
        public string? ScheduleId { get; set; }

        [JsonPropertyName("jobId")]
        public string? JobId { get; set; }

        [JsonPropertyName("errorCode")]
        public string? ErrorCode { get; set; }

        [JsonPropertyName("errorMessage")]
        public string? ErrorMessage { get; set; }

        [JsonPropertyName("message")]
        public string? Message { get; set; }

        [JsonPropertyName("scheduledAction")]
        public ScheduledPowerActionDto? ScheduledAction { get; set; }
    }

    public class PowerActionResultDto
    {
        [JsonPropertyName("success")]
        public bool Success { get; set; }

        [JsonPropertyName("action")]
        public string Action { get; set; } = string.Empty;

        [JsonPropertyName("status")]
        public string Status { get; set; } = "aborted"; // "succeeded", "scheduled", "failed", "aborted"

        [JsonPropertyName("jobId")]
        public string? JobId { get; set; }

        [JsonPropertyName("errorCode")]
        public string? ErrorCode { get; set; }

        [JsonPropertyName("errorMessage")]
        public string? ErrorMessage { get; set; }

        [JsonPropertyName("message")]
        public string? Message { get; set; }

        [JsonPropertyName("scheduledAction")]
        public ScheduledPowerActionDto? ScheduledAction { get; set; }

        [JsonPropertyName("timestampUtc")]
        public DateTime TimestampUtc { get; set; } = DateTime.UtcNow;
    }

    public class LidPowerPolicyUpdateRequest
    {
        [JsonPropertyName("keepAwakeOnAc")]
        public bool KeepAwakeOnAc { get; set; }

        [JsonPropertyName("confirmed")]
        public bool Confirmed { get; set; }

        [JsonPropertyName("requestId")]
        public string? RequestId { get; set; }
    }

    public class LidPowerPolicyStatusDto
    {
        [JsonPropertyName("lidPresent")]
        public bool LidPresent { get; set; }

        [JsonPropertyName("canModify")]
        public bool CanModify { get; set; }

        /// <summary>
        /// Estados possíveis: inactive, active_by_command, configured_externally,
        /// unsupported_no_lid, blocked_by_policy, permission_denied,
        /// scheme_changed, modified_externally, error
        /// </summary>
        [JsonPropertyName("state")]
        public string State { get; set; } = "inactive";

        [JsonPropertyName("activeSchemeGuid")]
        public string? ActiveSchemeGuid { get; set; }

        [JsonPropertyName("activeSchemeName")]
        public string? ActiveSchemeName { get; set; }

        [JsonPropertyName("acActionIndex")]
        public int? AcActionIndex { get; set; }

        [JsonPropertyName("dcActionIndex")]
        public int? DcActionIndex { get; set; }

        [JsonPropertyName("acActionLabel")]
        public string? AcActionLabel { get; set; }

        [JsonPropertyName("dcActionLabel")]
        public string? DcActionLabel { get; set; }

        [JsonPropertyName("keepAwakeOnAc")]
        public bool KeepAwakeOnAc { get; set; }

        [JsonPropertyName("managedByCommand")]
        public bool ManagedByCommand { get; set; }

        [JsonPropertyName("canUndo")]
        public bool CanUndo { get; set; }

        [JsonPropertyName("previousAcActionIndex")]
        public int? PreviousAcActionIndex { get; set; }

        [JsonPropertyName("previousAcActionLabel")]
        public string? PreviousAcActionLabel { get; set; }

        [JsonPropertyName("requiresLocalIntervention")]
        public bool RequiresLocalIntervention { get; set; }

        [JsonPropertyName("warningMessage")]
        public string? WarningMessage { get; set; }

        [JsonPropertyName("errorCode")]
        public string? ErrorCode { get; set; }

        [JsonPropertyName("errorMessage")]
        public string? ErrorMessage { get; set; }

        [JsonPropertyName("jobId")]
        public string? JobId { get; set; }

        [JsonPropertyName("timestampUtc")]
        public DateTime TimestampUtc { get; set; } = DateTime.UtcNow;
    }
}
