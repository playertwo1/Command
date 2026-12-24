using System.Text.Json.Serialization;

namespace Command.Models
{
    public sealed class DesktopWindowDto
    {
        [JsonPropertyName("handle")]
        public long Handle { get; set; }

        [JsonPropertyName("title")]
        public string Title { get; set; } = string.Empty;

        [JsonPropertyName("processName")]
        public string ProcessName { get; set; } = string.Empty;

        [JsonPropertyName("processId")]
        public int ProcessId { get; set; }

        [JsonPropertyName("isFocused")]
        public bool IsFocused { get; set; }

        [JsonPropertyName("isMinimized")]
        public bool IsMinimized { get; set; }
    }

    public sealed class WindowActionRequest
    {
        [JsonPropertyName("action")]
        public string Action { get; set; } = string.Empty;

        [JsonPropertyName("confirmed")]
        public bool Confirmed { get; set; }
    }

    public sealed class WindowActionResultDto
    {
        [JsonPropertyName("success")]
        public bool Success { get; set; }

        [JsonPropertyName("handle")]
        public long Handle { get; set; }

        [JsonPropertyName("action")]
        public string Action { get; set; } = string.Empty;

        [JsonPropertyName("errorCode")]
        public string? ErrorCode { get; set; }

        [JsonPropertyName("errorMessage")]
        public string? ErrorMessage { get; set; }
    }
}
