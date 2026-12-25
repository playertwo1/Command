using System;
using System.Collections.Generic;

namespace Command.Services.Sliders
{
    public sealed class SliderTargetItemDto
    {
        public string Id { get; set; } = string.Empty;
        public string Label { get; set; } = string.Empty;
        public bool Available { get; set; } = true;
        public double? Min { get; set; }
        public double? Max { get; set; }
        public double? Step { get; set; }
        public string? Unit { get; set; }
    }

    public sealed class SliderTargetCategoryDto
    {
        public string Target { get; set; } = string.Empty;
        public string Label { get; set; } = string.Empty;
        public double Min { get; set; } = 0.0;
        public double Max { get; set; } = 100.0;
        public double Step { get; set; } = 1.0;
        public string Unit { get; set; } = "%";
        public bool Available { get; set; } = true;
        public IReadOnlyList<SliderTargetItemDto> Items { get; set; } = Array.Empty<SliderTargetItemDto>();
    }

    public sealed class SliderValueDto
    {
        public string Target { get; set; } = string.Empty;
        public string EntityId { get; set; } = string.Empty;
        public double Value { get; set; }
        public double Min { get; set; } = 0.0;
        public double Max { get; set; } = 100.0;
        public double Step { get; set; } = 1.0;
        public string Unit { get; set; } = "%";
        public bool Muted { get; set; }
        public bool Available { get; set; } = true;
        public bool Throttled { get; set; }
        public string? DisplayValue { get; set; }
        public DateTime UpdatedAtUtc { get; set; } = DateTime.UtcNow;
    }

    public sealed class SliderWriteRequest
    {
        public string Target { get; set; } = string.Empty;
        public string EntityId { get; set; } = string.Empty;
        public double Value { get; set; }
    }

    public sealed class SliderTargetInvalidException : Exception
    {
        public string Code { get; }

        public SliderTargetInvalidException(string code, string message) : base(message)
        {
            Code = code;
        }
    }

    public sealed class SliderTargetUnavailableException : Exception
    {
        public string Code { get; }

        public SliderTargetUnavailableException(string code, string message, Exception? inner = null)
            : base(message, inner)
        {
            Code = code;
        }
    }
}
