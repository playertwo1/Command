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
        public string Action { get; set; } = string.Empty; // lock, sleep, shutdown ou restart

        [JsonPropertyName("confirmed")]
        public bool Confirmed { get; set; }

        [JsonPropertyName("requestId")]
        public string? RequestId { get; set; }
    }

    public class PowerActionResultDto
    {
        [JsonPropertyName("success")]
        public bool Success { get; set; }

        [JsonPropertyName("action")]
        public string Action { get; set; } = string.Empty;

        [JsonPropertyName("status")]
        public string Status { get; set; } = "aborted"; // "succeeded", "failed", "aborted"

        [JsonPropertyName("jobId")]
        public string? JobId { get; set; }

        [JsonPropertyName("errorCode")]
        public string? ErrorCode { get; set; }

        [JsonPropertyName("errorMessage")]
        public string? ErrorMessage { get; set; }

        [JsonPropertyName("timestampUtc")]
        public DateTime TimestampUtc { get; set; } = DateTime.UtcNow;
    }
}
