using System;
using System.Collections.Generic;
using System.Threading;
using System.Threading.Tasks;

namespace Command.Services.Sliders
{
    public interface ISliderTargetAdapter
    {
        string TargetId { get; }
        string Label { get; }
        double Min { get; }
        double Max { get; }
        double Step { get; }
        string Unit { get; }

        /// <summary>
        /// Minimum interval between consecutive writes for the same entityId to protect
        /// rate-limited clouds (Tuya), WebSockets (OBS/Home Assistant), and DDC/CI hardware.
        /// </summary>
        TimeSpan MinWriteInterval { get; }

        bool IsAvailable { get; }

        Task<IReadOnlyList<SliderTargetItemDto>> ListItemsAsync(CancellationToken ct = default);
        Task<SliderValueDto> GetValueAsync(string entityId, CancellationToken ct = default);
        Task<SliderValueDto> SetValueAsync(string entityId, double value, CancellationToken ct = default);
    }
}
