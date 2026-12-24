using System;
using System.Collections.Generic;

namespace Command.Models
{
    public static class DisplayControlMethods
    {
        public const string Wmi = "wmi";
        public const string Ddcci = "ddcci";
        public const string Unsupported = "unsupported";
    }

    public static class DisplayProjectionModes
    {
        public const string Internal = "internal";
        public const string Clone = "clone";
        public const string Extend = "extend";
        public const string External = "external";
        public const string Unknown = "unknown";

        public static readonly IReadOnlyList<string> AllowedModes = new[]
        {
            Internal,
            Clone,
            Extend,
            External
        };

        public static bool TryNormalize(string? value, out string normalized)
        {
            normalized = string.Empty;
            if (string.IsNullOrWhiteSpace(value))
            {
                return false;
            }

            switch (value.Trim().ToLowerInvariant())
            {
                case Internal:
                    normalized = Internal;
                    return true;
                case Clone:
                    normalized = Clone;
                    return true;
                case Extend:
                    normalized = Extend;
                    return true;
                case External:
                    normalized = External;
                    return true;
                default:
                    return false;
            }
        }
    }

    public sealed class DisplayMonitorStateDto
    {
        public string MonitorId { get; set; } = string.Empty;
        public string FriendlyName { get; set; } = string.Empty;
        public bool IsPrimary { get; set; }
        public bool IsInternal { get; set; }
        public string ControlMethod { get; set; } = DisplayControlMethods.Unsupported;
        public bool SupportsBrightness { get; set; }
        public int? Brightness { get; set; }
        public string? UnsupportedReason { get; set; }
    }

    public sealed class DisplayStateDto
    {
        public IReadOnlyList<DisplayMonitorStateDto> Displays { get; set; } = Array.Empty<DisplayMonitorStateDto>();
        public string ProjectionMode { get; set; } = DisplayProjectionModes.Unknown;
        public IReadOnlyList<string> SupportedModes { get; set; } = DisplayProjectionModes.AllowedModes;
        public bool CanModify { get; set; } = true;
        public string State { get; set; } = "ready";
        public string? ErrorCode { get; set; }
        public string? ErrorMessage { get; set; }
        public DateTime TimestampUtc { get; set; } = DateTime.UtcNow;
    }

    public sealed class SetDisplayBrightnessRequest
    {
        public string MonitorId { get; set; } = "all";
        public int Brightness { get; set; }
        public string? RequestId { get; set; }
    }

    public sealed class SetDisplayModeRequest
    {
        public string Mode { get; set; } = string.Empty;
        public string? RequestId { get; set; }
    }

    public sealed class DisplayControlResultDto
    {
        public bool Success { get; set; }
        public string Status { get; set; } = "failed";
        public DisplayStateDto? DisplayState { get; set; }
        public string? JobId { get; set; }
        public string? ErrorCode { get; set; }
        public string? ErrorMessage { get; set; }
        public DateTime TimestampUtc { get; set; } = DateTime.UtcNow;
    }
}
