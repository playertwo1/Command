using System;
using System.Collections.Generic;
using System.IO;
using System.Text;
using System.Text.RegularExpressions;
using Command.Lib;

namespace Command.Services
{
    public sealed record ServerLogEntry(
        string? Timestamp,
        string Level,
        string? Logger,
        string Message,
        string? Exception);

    public sealed record ServerLogsResponse(
        DateTime GeneratedAtUtc,
        string Source,
        bool Sanitized,
        bool Truncated,
        int TotalMatched,
        IReadOnlyList<ServerLogEntry> Entries);

    public interface IServerLogDiagnosticsService
    {
        ServerLogsResponse GetRecentLogs(int limit = ServerLogDiagnosticsService.DefaultLimit, string? minLevel = null, bool sanitize = true);
        string FormatSanitizedSupportLogTail(int limit = 30, string? minLevel = "Warn");
    }

    /// <summary>
    /// Lê o tail de Command.log com acesso compartilhado (sem bloquear escrita/rotação do NLog),
    /// aplica filtragem por nível, limite de linhas/bytes e redação de segredos e IPs.
    /// </summary>
    public sealed class ServerLogDiagnosticsService : IServerLogDiagnosticsService
    {
        public const int DefaultLimit = 200;
        public const int MaxLimit = 500;
        public const int MaxPayloadBytes = 128 * 1024;
        private const int MaxSingleEntryChars = 8 * 1024;
        private static readonly char[] LineBreakChars = new[] { '\r', '\n' };

        private static readonly Regex EntryStartRegex = new(
            @"^\d{4}-\d{2}-\d{2}\s+\d{2}:\d{2}:\d{2}(?:\.\d+)?\|",
            RegexOptions.Compiled);

        private static readonly Regex BearerHeaderRegex = new(
            @"(?i)\b(Bearer(?:\s+|:\s*))([^\s""',;]+)",
            RegexOptions.Compiled);

        private static readonly Regex ApiKeyHeaderRegex = new(
            @"(?i)((?:X-API-KEY|api[-_]?key)\s*[:=]\s*""?)([^""'\s,&;]+)",
            RegexOptions.Compiled);

        private static readonly Regex QuerySecretRegex = new(
            @"(?i)((?:^|[?&\s])(?:access_token|token|key|ticket|apiKey|api_key|secret|password)=)([^&\s""']+)",
            RegexOptions.Compiled);

        private static readonly Regex AnyIpv4Regex = new(
            @"\b(?:(?:25[0-5]|2[0-4]\d|1?\d?\d)\.){3}(?:25[0-5]|2[0-4]\d|1?\d?\d)\b",
            RegexOptions.Compiled);

        private readonly Func<string> _logPathProvider;

        public ServerLogDiagnosticsService()
            : this(Log.GetLogFilePath)
        {
        }

        internal ServerLogDiagnosticsService(Func<string> logPathProvider)
        {
            _logPathProvider = logPathProvider ?? throw new ArgumentNullException(nameof(logPathProvider));
        }

        public ServerLogsResponse GetRecentLogs(int limit = DefaultLimit, string? minLevel = null, bool sanitize = true)
        {
            var effectiveLimit = ClampLimit(limit);
            var minRank = ParseMinLevelRank(minLevel);
            var logPath = _logPathProvider();
            var sourceName = string.IsNullOrWhiteSpace(logPath) ? "Command.log" : Path.GetFileName(logPath);

            if (string.IsNullOrWhiteSpace(logPath) || !File.Exists(logPath))
            {
                return new ServerLogsResponse(
                    GeneratedAtUtc: DateTime.UtcNow,
                    Source: sourceName,
                    Sanitized: sanitize,
                    Truncated: false,
                    TotalMatched: 0,
                    Entries: Array.Empty<ServerLogEntry>());
            }

            List<MutableLogEntry> parsed;
            try
            {
                parsed = ReadAndParseEntries(logPath);
            }
            catch (IOException)
            {
                return EmptyResponse(sourceName, sanitize);
            }
            catch (UnauthorizedAccessException)
            {
                return EmptyResponse(sourceName, sanitize);
            }

            var matched = new List<MutableLogEntry>();
            foreach (var entry in parsed)
            {
                if (GetLevelRank(entry.Level) >= minRank)
                {
                    matched.Add(entry);
                }
            }

            var totalMatched = matched.Count;
            var truncated = totalMatched > effectiveLimit;
            var startIdx = Math.Max(0, totalMatched - effectiveLimit);

            var selectedReversed = new List<ServerLogEntry>();
            var usedBytes = 0;

            for (var i = totalMatched - 1; i >= startIdx; i--)
            {
                var raw = matched[i];
                var message = sanitize ? SanitizeLogText(raw.Message) : raw.Message;
                var exception = string.IsNullOrWhiteSpace(raw.Exception)
                    ? null
                    : (sanitize ? SanitizeLogText(raw.Exception) : raw.Exception);
                var logger = string.IsNullOrWhiteSpace(raw.Logger)
                    ? null
                    : (sanitize ? SanitizeLogText(raw.Logger) : raw.Logger);

                if (message.Length > MaxSingleEntryChars)
                {
                    message = string.Concat(message.AsSpan(0, MaxSingleEntryChars), "...[truncated]");
                    truncated = true;
                }

                if (exception != null && exception.Length > MaxSingleEntryChars)
                {
                    exception = string.Concat(exception.AsSpan(0, MaxSingleEntryChars), "...[truncated]");
                    truncated = true;
                }

                var entry = new ServerLogEntry(
                    Timestamp: raw.Timestamp,
                    Level: NormalizeLevel(raw.Level),
                    Logger: logger,
                    Message: message,
                    Exception: exception);

                var entryBytes = EstimateEntryBytes(entry);
                if (selectedReversed.Count > 0 && usedBytes + entryBytes > MaxPayloadBytes)
                {
                    truncated = true;
                    break;
                }

                selectedReversed.Add(entry);
                usedBytes += entryBytes;
            }

            selectedReversed.Reverse();

            return new ServerLogsResponse(
                GeneratedAtUtc: DateTime.UtcNow,
                Source: sourceName,
                Sanitized: sanitize,
                Truncated: truncated,
                TotalMatched: totalMatched,
                Entries: selectedReversed);
        }

        public string FormatSanitizedSupportLogTail(int limit = 30, string? minLevel = "Warn")
        {
            var response = GetRecentLogs(limit: limit, minLevel: minLevel, sanitize: true);
            if (response.Entries.Count == 0)
            {
                return "- (no recent warnings or errors)";
            }

            var sb = new StringBuilder();
            foreach (var entry in response.Entries)
            {
                var ts = string.IsNullOrWhiteSpace(entry.Timestamp) ? "unknown-time" : entry.Timestamp;
                var loggerPart = string.IsNullOrWhiteSpace(entry.Logger) ? string.Empty : $" {entry.Logger}:";
                sb.AppendLine(System.Globalization.CultureInfo.InvariantCulture, $"- [{ts}] [{entry.Level.ToUpperInvariant()}]{loggerPart} {entry.Message}");
                if (!string.IsNullOrWhiteSpace(entry.Exception))
                {
                    var firstLine = entry.Exception.Split(LineBreakChars, StringSplitOptions.RemoveEmptyEntries);
                    if (firstLine.Length > 0)
                    {
                        sb.AppendLine(System.Globalization.CultureInfo.InvariantCulture, $"  Exception: {firstLine[0]}");
                    }
                }
            }

            return sb.ToString().TrimEnd();
        }

        public static string SanitizeLogText(string? input)
        {
            if (string.IsNullOrEmpty(input))
            {
                return string.Empty;
            }

            var sanitized = SensitiveTextSanitizer.SanitizeText(input);
            sanitized = BearerHeaderRegex.Replace(sanitized, "$1[REDACTED_KEY]");
            sanitized = ApiKeyHeaderRegex.Replace(sanitized, "$1[REDACTED_KEY]");
            sanitized = QuerySecretRegex.Replace(sanitized, "$1[REDACTED_KEY]");
            sanitized = AnyIpv4Regex.Replace(sanitized, SensitiveTextSanitizer.RedactedIp);
            return sanitized;
        }

        private static ServerLogsResponse EmptyResponse(string sourceName, bool sanitize) =>
            new(
                GeneratedAtUtc: DateTime.UtcNow,
                Source: sourceName,
                Sanitized: sanitize,
                Truncated: false,
                TotalMatched: 0,
                Entries: Array.Empty<ServerLogEntry>());

        private static int ClampLimit(int limit)
        {
            if (limit <= 0) return DefaultLimit;
            return Math.Min(limit, MaxLimit);
        }

        private static int ParseMinLevelRank(string? minLevel)
        {
            if (string.IsNullOrWhiteSpace(minLevel))
            {
                return 0;
            }

            return GetLevelRank(minLevel.Trim());
        }

        private static int GetLevelRank(string? level)
        {
            if (string.IsNullOrWhiteSpace(level)) return 0;
            return level.Trim().ToUpperInvariant() switch
            {
                "TRACE" => 0,
                "DEBUG" => 1,
                "INFO" or "INFORMATION" => 2,
                "WARN" or "WARNING" => 3,
                "ERROR" => 4,
                "FATAL" or "CRITICAL" => 5,
                _ => 2,
            };
        }

        private static string NormalizeLevel(string? level)
        {
            if (string.IsNullOrWhiteSpace(level)) return "Info";
            return level.Trim().ToUpperInvariant() switch
            {
                "TRACE" => "Trace",
                "DEBUG" => "Debug",
                "INFO" or "INFORMATION" => "Info",
                "WARN" or "WARNING" => "Warn",
                "ERROR" => "Error",
                "FATAL" or "CRITICAL" => "Fatal",
                _ => level.Trim(),
            };
        }

        private static List<MutableLogEntry> ReadAndParseEntries(string logPath)
        {
            var entries = new List<MutableLogEntry>();

            using var stream = new FileStream(
                logPath,
                FileMode.Open,
                FileAccess.Read,
                FileShare.ReadWrite | FileShare.Delete);
            using var reader = new StreamReader(stream, Encoding.UTF8, detectEncodingFromByteOrderMarks: true);

            string? line;
            while ((line = reader.ReadLine()) != null)
            {
                if (EntryStartRegex.IsMatch(line))
                {
                    entries.Add(ParseEntryLine(line));
                }
                else if (entries.Count > 0)
                {
                    var current = entries[entries.Count - 1];
                    if (string.IsNullOrEmpty(current.Exception))
                    {
                        current.Exception = line;
                    }
                    else
                    {
                        current.Exception = string.Concat(current.Exception, "\n", line);
                    }
                }
                else if (!string.IsNullOrWhiteSpace(line))
                {
                    entries.Add(new MutableLogEntry(null, "Info", null, line, null));
                }
            }

            return entries;
        }

        private static MutableLogEntry ParseEntryLine(string line)
        {
            // Layout NLog.config: ${longdate}|${level}|${logger}|${message}|${exception:format=tostring}
            // Fallback Log.cs:    ${longdate}|${level}|${message}|${exception:format=tostring}
            var parts = line.Split('|', 5);
            if (parts.Length >= 5)
            {
                return new MutableLogEntry(
                    timestamp: parts[0].Trim(),
                    level: parts[1].Trim(),
                    logger: string.IsNullOrWhiteSpace(parts[2]) ? null : parts[2].Trim(),
                    message: parts[3].Trim(),
                    exception: string.IsNullOrWhiteSpace(parts[4]) ? null : parts[4].Trim());
            }

            if (parts.Length == 4)
            {
                return new MutableLogEntry(
                    timestamp: parts[0].Trim(),
                    level: parts[1].Trim(),
                    logger: null,
                    message: parts[2].Trim(),
                    exception: string.IsNullOrWhiteSpace(parts[3]) ? null : parts[3].Trim());
            }

            if (parts.Length == 3)
            {
                return new MutableLogEntry(
                    timestamp: parts[0].Trim(),
                    level: parts[1].Trim(),
                    logger: null,
                    message: parts[2].Trim(),
                    exception: null);
            }

            return new MutableLogEntry(null, "Info", null, line, null);
        }

        private static int EstimateEntryBytes(ServerLogEntry entry)
        {
            var bytes = 64;
            if (entry.Timestamp != null) bytes += Encoding.UTF8.GetByteCount(entry.Timestamp);
            bytes += Encoding.UTF8.GetByteCount(entry.Level);
            if (entry.Logger != null) bytes += Encoding.UTF8.GetByteCount(entry.Logger);
            bytes += Encoding.UTF8.GetByteCount(entry.Message);
            if (entry.Exception != null) bytes += Encoding.UTF8.GetByteCount(entry.Exception);
            return bytes;
        }

        private sealed class MutableLogEntry
        {
            public string? Timestamp { get; }
            public string Level { get; }
            public string? Logger { get; }
            public string Message { get; }
            public string? Exception { get; set; }

            public MutableLogEntry(string? timestamp, string level, string? logger, string message, string? exception)
            {
                Timestamp = timestamp;
                Level = level;
                Logger = logger;
                Message = message;
                Exception = exception;
            }
        }
    }
}
