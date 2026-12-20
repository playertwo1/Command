using System;
using System.Text.Json.Serialization;

namespace Command.Models
{
    [JsonConverter(typeof(JsonStringEnumConverter))]
    public enum SensorAvailability
    {
        Available,
        Unavailable,
        Stale,
        Unsupported
    }

    public sealed record SensorReading<T>(
        string Id,
        T? Value,
        string Unit,
        string Source,
        DateTimeOffset SampledAtUtc,
        SensorAvailability Availability,
        string? Reason = null);

    public sealed record BatteryTelemetryDto(
        int? ChargePercent,
        bool? OnAcPower,
        bool? IsCharging,
        int? EstimatedMinutesRemaining,
        SensorAvailability Availability,
        string Source,
        DateTimeOffset SampledAtUtc,
        string? Reason = null);

    public sealed record NotebookTelemetrySnapshot(
        string HostName,
        DateTimeOffset GeneratedAtUtc,
        BatteryTelemetryDto Battery,
        SensorReading<double?> CpuTempCelsius,
        SensorReading<double?> GpuTempCelsius,
        SensorReading<string> LidState);
}
