using System;
using System.Collections.Generic;

namespace Command.Models
{
    public static class TriggerEventTypes
    {
        public const string Startup = "startup";
        public const string Resume = "resume";
        public const string AppStart = "app_start";
        public const string AppExit = "app_exit";
        public const string Schedule = "schedule";

        public static readonly IReadOnlyList<string> All = new[]
        {
            Startup,
            Resume,
            AppStart,
            AppExit,
            Schedule
        };

        public static string Normalize(string? value) =>
            (value ?? string.Empty).Trim().ToLowerInvariant();

        public static bool IsValid(string? value)
        {
            var normalized = Normalize(value);
            return normalized is Startup or Resume or AppStart or AppExit or Schedule;
        }
    }

    public sealed class DeckTrigger
    {
        public string Id { get; set; } = string.Empty;
        public string Name { get; set; } = string.Empty;
        public bool Enabled { get; set; } = true;
        public string Event { get; set; } = TriggerEventTypes.Startup;
        public Dictionary<string, string> Parameters { get; set; } = new(StringComparer.OrdinalIgnoreCase);
        public StepCondition? Condition { get; set; }
        public int CooldownSeconds { get; set; }
        public string ProfileId { get; set; } = string.Empty;
        public string ButtonId { get; set; } = string.Empty;
        public string Gesture { get; set; } = "tap";
        public DateTimeOffset? LastFiredUtc { get; set; }
        public string? LastStatus { get; set; }
    }

    public sealed class TriggerExecutionResult
    {
        public bool Executed { get; init; }
        public bool Success { get; init; }
        public string Status { get; init; } = string.Empty;
        public string? ErrorCode { get; init; }
        public string? ErrorMessage { get; init; }

        public static TriggerExecutionResult Ok() => new()
        {
            Executed = true,
            Success = true,
            Status = "executed"
        };

        public static TriggerExecutionResult Skipped(string status, string? errorCode = null, string? errorMessage = null) => new()
        {
            Executed = false,
            Success = false,
            Status = status,
            ErrorCode = errorCode,
            ErrorMessage = errorMessage
        };

        public static TriggerExecutionResult Failed(string status, string errorCode, string errorMessage) => new()
        {
            Executed = false,
            Success = false,
            Status = status,
            ErrorCode = errorCode,
            ErrorMessage = errorMessage
        };
    }
}
