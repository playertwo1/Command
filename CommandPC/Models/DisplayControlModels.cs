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

    public sealed class DisplayInputSourceOptionDto
    {
        public int Code { get; set; }
        public string Name { get; set; } = string.Empty;
        public string Label { get; set; } = string.Empty;
    }

    public static class DisplayInputSources
    {
        public static readonly IReadOnlyList<DisplayInputSourceOptionDto> StandardPresets = new[]
        {
            new DisplayInputSourceOptionDto { Code = 0x11, Name = "hdmi1", Label = "HDMI-1" },
            new DisplayInputSourceOptionDto { Code = 0x12, Name = "hdmi2", Label = "HDMI-2" },
            new DisplayInputSourceOptionDto { Code = 0x0F, Name = "dp1", Label = "DisplayPort-1" },
            new DisplayInputSourceOptionDto { Code = 0x10, Name = "dp2", Label = "DisplayPort-2" },
            new DisplayInputSourceOptionDto { Code = 0x03, Name = "dvi1", Label = "DVI-1" },
            new DisplayInputSourceOptionDto { Code = 0x01, Name = "vga1", Label = "VGA-1" }
        };

        public static bool TryFindByCode(int code, out DisplayInputSourceOptionDto? option)
        {
            foreach (var preset in StandardPresets)
            {
                if (preset.Code == code)
                {
                    option = preset;
                    return true;
                }
            }

            option = null;
            return false;
        }

        public static string GetNameOrHex(int code)
        {
            if (TryFindByCode(code, out var option) && option != null)
            {
                return option.Name;
            }

            return $"vcp:0x{code:X2}";
        }

        public static bool TryResolve(string? rawName, int? rawCode, out DisplayInputSourceOptionDto? option)
        {
            if (rawCode.HasValue)
            {
                return TryFindByCode(rawCode.Value, out option);
            }

            if (string.IsNullOrWhiteSpace(rawName))
            {
                option = null;
                return false;
            }

            string normalized = rawName.Trim().ToLowerInvariant()
                .Replace("-", string.Empty)
                .Replace("_", string.Empty)
                .Replace(" ", string.Empty);

            string canonical = normalized switch
            {
                "hdmi1" => "hdmi1",
                "hdmi2" => "hdmi2",
                "dp1" or "displayport1" => "dp1",
                "dp2" or "displayport2" => "dp2",
                "dvi1" or "dvi" => "dvi1",
                "vga1" or "vga" => "vga1",
                _ => string.Empty
            };

            if (!string.IsNullOrEmpty(canonical))
            {
                foreach (var preset in StandardPresets)
                {
                    if (string.Equals(preset.Name, canonical, StringComparison.OrdinalIgnoreCase))
                    {
                        option = preset;
                        return true;
                    }
                }
            }

            if (normalized.StartsWith("0x", StringComparison.OrdinalIgnoreCase) &&
                int.TryParse(normalized.Substring(2), System.Globalization.NumberStyles.HexNumber, System.Globalization.CultureInfo.InvariantCulture, out int hexCode))
            {
                return TryFindByCode(hexCode, out option);
            }

            if (int.TryParse(normalized, System.Globalization.NumberStyles.Integer, System.Globalization.CultureInfo.InvariantCulture, out int decCode))
            {
                return TryFindByCode(decCode, out option);
            }

            option = null;
            return false;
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
        public bool SupportsContrast { get; set; }
        public int? Contrast { get; set; }
        public bool SupportsInputSource { get; set; }
        public string? InputSource { get; set; }
        public IReadOnlyList<DisplayInputSourceOptionDto> AvailableInputs { get; set; } = Array.Empty<DisplayInputSourceOptionDto>();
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

    public sealed class SetDisplayContrastRequest
    {
        public string MonitorId { get; set; } = string.Empty;
        public int Contrast { get; set; }
        public string? RequestId { get; set; }
    }

    public sealed class SetDisplayInputSourceRequest
    {
        public string MonitorId { get; set; } = string.Empty;
        public string? InputSource { get; set; }
        public int? InputCode { get; set; }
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
