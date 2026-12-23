using System;
using System.Buffers;
using System.Collections.Generic;
using System.IO;
using System.Text;
using System.Text.RegularExpressions;
using System.Threading;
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
        internal const int DefaultChunkSize = 64 * 1024;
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
        private readonly int _chunkSize;
        private long _lastBytesRead;

        internal long LastBytesRead => Volatile.Read(ref _lastBytesRead);

        public ServerLogDiagnosticsService()
            : this(Log.GetLogFilePath, DefaultChunkSize)
        {
        }

        internal ServerLogDiagnosticsService(Func<string> logPathProvider)
            : this(logPathProvider, DefaultChunkSize)
        {
        }

        internal ServerLogDiagnosticsService(Func<string> logPathProvider, int chunkSize)
        {
            _logPathProvider = logPathProvider ?? throw new ArgumentNullException(nameof(logPathProvider));
            _chunkSize = chunkSize > 0 ? chunkSize : DefaultChunkSize;
        }

        public ServerLogsResponse GetRecentLogs(int limit = DefaultLimit, string? minLevel = null, bool sanitize = true)
        {
            Volatile.Write(ref _lastBytesRead, 0);

            var effectiveLimit = ClampLimit(limit);
            var minRank = ParseMinLevelRank(minLevel);
            var logPath = _logPathProvider();
            var sourceName = string.IsNullOrWhiteSpace(logPath) ? "Command.log" : Path.GetFileName(logPath);

            if (string.IsNullOrWhiteSpace(logPath) || !File.Exists(logPath))
            {
                return EmptyResponse(sourceName, sanitize);
            }

            try
            {
                using var stream = new FileStream(
                    logPath,
                    FileMode.Open,
                    FileAccess.Read,
                    FileShare.ReadWrite | FileShare.Delete);

                var entries = ReadTailEntriesBackward(
                    stream,
                    _chunkSize,
                    effectiveLimit,
                    minRank,
                    sanitize,
                    out var totalMatched,
                    out var truncated,
                    out var bytesRead);

                Volatile.Write(ref _lastBytesRead, bytesRead);

                return new ServerLogsResponse(
                    GeneratedAtUtc: DateTime.UtcNow,
                    Source: sourceName,
                    Sanitized: sanitize,
                    Truncated: truncated,
                    TotalMatched: totalMatched,
                    Entries: entries);
            }
            catch (IOException)
            {
                return EmptyResponse(sourceName, sanitize);
            }
            catch (UnauthorizedAccessException)
            {
                return EmptyResponse(sourceName, sanitize);
            }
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

        private static List<ServerLogEntry> ReadTailEntriesBackward(
            FileStream stream,
            int chunkSize,
            int effectiveLimit,
            int minRank,
            bool sanitize,
            out int totalMatched,
            out bool truncated,
            out long bytesRead)
        {
            var matchedCount = 0;
            var isTruncated = false;
            long totalBytesRead = 0;

            var selectedReversed = new List<ServerLogEntry>();
            var continuationLinesReversed = new List<string>();
            var usedBytes = 0;
            var stoppedEarly = false;

            bool TryAppendEntry(MutableLogEntry raw, bool hasMoreBefore)
            {
                if (GetLevelRank(raw.Level) < minRank)
                {
                    return false;
                }

                matchedCount++;

                var message = sanitize ? SanitizeLogText(raw.Message) : raw.Message;
                var exception = string.IsNullOrWhiteSpace(raw.Exception)
                    ? null
                    : (sanitize ? SanitizeLogText(raw.Exception) : raw.Exception);
                var logger = string.IsNullOrWhiteSpace(raw.Logger)
                    ? null
                    : (sanitize ? SanitizeLogText(raw.Logger) : raw.Logger);

                var entryTruncated = false;
                if (message.Length > MaxSingleEntryChars)
                {
                    message = string.Concat(message.AsSpan(0, MaxSingleEntryChars), "...[truncated]");
                    entryTruncated = true;
                }

                if (exception != null && exception.Length > MaxSingleEntryChars)
                {
                    exception = string.Concat(exception.AsSpan(0, MaxSingleEntryChars), "...[truncated]");
                    entryTruncated = true;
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
                    isTruncated = true;
                    stoppedEarly = true;
                    return true;
                }

                if (entryTruncated)
                {
                    isTruncated = true;
                }

                selectedReversed.Add(entry);
                usedBytes += entryBytes;

                if (selectedReversed.Count >= effectiveLimit)
                {
                    if (hasMoreBefore)
                    {
                        isTruncated = true;
                    }

                    stoppedEarly = true;
                    return true;
                }

                return false;
            }

            foreach (var backwardLine in ReadLinesBackward(stream, chunkSize, read => totalBytesRead = read))
            {
                var line = backwardLine.Text;
                if (EntryStartRegex.IsMatch(line))
                {
                    var raw = ParseEntryLine(line);
                    if (GetLevelRank(raw.Level) >= minRank)
                    {
                        if (continuationLinesReversed.Count > 0)
                        {
                            raw.Exception = AssembleException(raw.Exception, continuationLinesReversed);
                        }

                        continuationLinesReversed.Clear();

                        if (TryAppendEntry(raw, backwardLine.HasMoreBefore))
                        {
                            break;
                        }
                    }
                    else
                    {
                        continuationLinesReversed.Clear();
                    }
                }
                else
                {
                    continuationLinesReversed.Add(line);
                }
            }

            // If we reached byte 0 without stopping early and there are leading non-header lines,
            // match the forward parser's fallback behavior for orphan top-of-file lines.
            if (!stoppedEarly && continuationLinesReversed.Count > 0)
            {
                var firstNonWhitespaceIdx = -1;
                for (var i = continuationLinesReversed.Count - 1; i >= 0; i--)
                {
                    if (!string.IsNullOrWhiteSpace(continuationLinesReversed[i]))
                    {
                        firstNonWhitespaceIdx = i;
                        break;
                    }
                }

                if (firstNonWhitespaceIdx >= 0)
                {
                    string? orphanException = null;
                    if (firstNonWhitespaceIdx > 0)
                    {
                        var sb = new StringBuilder();
                        for (var i = firstNonWhitespaceIdx - 1; i >= 0; i--)
                        {
                            var contLine = continuationLinesReversed[i];
                            if (sb.Length == 0)
                            {
                                sb.Append(contLine);
                            }
                            else
                            {
                                sb.Append('\n').Append(contLine);
                            }
                        }

                        orphanException = sb.Length > 0 ? sb.ToString() : null;
                    }

                    var orphanEntry = new MutableLogEntry(
                        timestamp: null,
                        level: "Info",
                        logger: null,
                        message: continuationLinesReversed[firstNonWhitespaceIdx],
                        exception: orphanException);

                    TryAppendEntry(orphanEntry, hasMoreBefore: false);
                }
            }

            totalMatched = matchedCount;
            truncated = isTruncated;
            bytesRead = totalBytesRead;
            selectedReversed.Reverse();
            return selectedReversed;
        }

        private static string? AssembleException(string? initialException, List<string> continuationLinesReversed)
        {
            var estimatedCapacity = (initialException?.Length ?? 0) + continuationLinesReversed.Count;
            for (var i = 0; i < continuationLinesReversed.Count; i++)
            {
                estimatedCapacity += continuationLinesReversed[i].Length;
            }

            var sb = new StringBuilder(estimatedCapacity);
            if (!string.IsNullOrEmpty(initialException))
            {
                sb.Append(initialException);
            }

            for (var i = continuationLinesReversed.Count - 1; i >= 0; i--)
            {
                var contLine = continuationLinesReversed[i];
                if (sb.Length == 0)
                {
                    sb.Append(contLine);
                }
                else
                {
                    sb.Append('\n').Append(contLine);
                }
            }

            return sb.Length > 0 ? sb.ToString() : null;
        }

        private static IEnumerable<BackwardLine> ReadLinesBackward(
            FileStream stream,
            int chunkSize,
            Action<long> reportBytesRead)
        {
            var position = stream.Length;
            if (position == 0)
            {
                reportBytesRead(0);
                yield break;
            }

            var buffer = ArrayPool<byte>.Shared.Rent(chunkSize);
            var pendingFragments = new List<byte[]>();
            var pendingTotalBytes = 0;
            long totalBytesRead = 0;
            var isAtEof = true;
            var emittedAnyLine = false;

            try
            {
                while (position > 0)
                {
                    var bytesToRead = (int)Math.Min(chunkSize, position);
                    position -= bytesToRead;
                    stream.Seek(position, SeekOrigin.Begin);

                    var bytesRead = 0;
                    while (bytesRead < bytesToRead)
                    {
                        var read = stream.Read(buffer, bytesRead, bytesToRead - bytesRead);
                        if (read == 0)
                        {
                            break;
                        }

                        bytesRead += read;
                    }

                    totalBytesRead += bytesRead;
                    reportBytesRead(totalBytesRead);

                    if (bytesRead == 0)
                    {
                        break;
                    }

                    var segmentEnd = bytesRead;
                    if (isAtEof)
                    {
                        isAtEof = false;
                        if (segmentEnd > 0 && buffer[segmentEnd - 1] == (byte)'\n')
                        {
                            segmentEnd--;
                        }
                    }

                    for (var i = segmentEnd - 1; i >= 0; i--)
                    {
                        if (buffer[i] == (byte)'\n')
                        {
                            var lineStart = i + 1;
                            var line = DecodeLine(
                                buffer,
                                lineStart,
                                segmentEnd - lineStart,
                                pendingFragments,
                                pendingTotalBytes,
                                stripUtf8Bom: false);

                            pendingFragments.Clear();
                            pendingTotalBytes = 0;
                            emittedAnyLine = true;

                            yield return new BackwardLine(line, hasMoreBefore: true);
                            segmentEnd = i;
                        }
                    }

                    if (position == 0)
                    {
                        var isBomOnlyFile = !emittedAnyLine
                            && pendingTotalBytes == 0
                            && segmentEnd == 3
                            && buffer[0] == 0xEF
                            && buffer[1] == 0xBB
                            && buffer[2] == 0xBF;

                        if (!isBomOnlyFile)
                        {
                            var firstLine = DecodeLine(
                                buffer,
                                0,
                                segmentEnd,
                                pendingFragments,
                                pendingTotalBytes,
                                stripUtf8Bom: true);

                            yield return new BackwardLine(firstLine, hasMoreBefore: false);
                        }

                        yield break;
                    }

                    if (segmentEnd > 0)
                    {
                        var fragment = new byte[segmentEnd];
                        Buffer.BlockCopy(buffer, 0, fragment, 0, segmentEnd);
                        pendingFragments.Add(fragment);
                        pendingTotalBytes += segmentEnd;
                    }
                }
            }
            finally
            {
                ArrayPool<byte>.Shared.Return(buffer);
            }
        }

        private static string DecodeLine(
            byte[] buffer,
            int offset,
            int count,
            List<byte[]> pendingFragments,
            int pendingTotalBytes,
            bool stripUtf8Bom)
        {
            if (pendingTotalBytes == 0)
            {
                var span = buffer.AsSpan(offset, count);
                if (stripUtf8Bom && span.Length >= 3 && span[0] == 0xEF && span[1] == 0xBB && span[2] == 0xBF)
                {
                    span = span.Slice(3);
                }

                if (span.Length > 0 && span[span.Length - 1] == (byte)'\r')
                {
                    span = span.Slice(0, span.Length - 1);
                }

                return span.Length == 0 ? string.Empty : Encoding.UTF8.GetString(span);
            }

            var totalLength = count + pendingTotalBytes;
            var combined = ArrayPool<byte>.Shared.Rent(totalLength);
            try
            {
                if (count > 0)
                {
                    Buffer.BlockCopy(buffer, offset, combined, 0, count);
                }

                var writePos = count;
                for (var i = pendingFragments.Count - 1; i >= 0; i--)
                {
                    var fragment = pendingFragments[i];
                    Buffer.BlockCopy(fragment, 0, combined, writePos, fragment.Length);
                    writePos += fragment.Length;
                }

                var span = combined.AsSpan(0, totalLength);
                if (stripUtf8Bom && span.Length >= 3 && span[0] == 0xEF && span[1] == 0xBB && span[2] == 0xBF)
                {
                    span = span.Slice(3);
                }

                if (span.Length > 0 && span[span.Length - 1] == (byte)'\r')
                {
                    span = span.Slice(0, span.Length - 1);
                }

                return span.Length == 0 ? string.Empty : Encoding.UTF8.GetString(span);
            }
            finally
            {
                ArrayPool<byte>.Shared.Return(combined);
            }
        }

        private readonly struct BackwardLine
        {
            public string Text { get; }
            public bool HasMoreBefore { get; }

            public BackwardLine(string text, bool hasMoreBefore)
            {
                Text = text;
                HasMoreBefore = hasMoreBefore;
            }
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
