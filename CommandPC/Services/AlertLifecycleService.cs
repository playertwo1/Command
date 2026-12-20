using System;
using System.Collections.Generic;
using System.Globalization;
using System.Linq;
using System.Text;
using System.Text.Json.Serialization;

namespace Command.Services
{
    [JsonConverter(typeof(JsonStringEnumConverter))]
    public enum AlertSeverity
    {
        Info,
        Warning,
        Critical
    }

    [JsonConverter(typeof(JsonStringEnumConverter))]
    public enum AlertLifecycleState
    {
        Active,
        Acknowledged,
        Resolved
    }

    public sealed record AlertEntry(
        string Id,
        string DedupKey,
        string Category,
        AlertSeverity Severity,
        string SummaryCode,
        AlertLifecycleState State,
        int OccurrenceCount,
        DateTimeOffset FirstSeenAtUtc,
        DateTimeOffset LastSeenAtUtc,
        DateTimeOffset? AcknowledgedAtUtc = null,
        DateTimeOffset? ResolvedAtUtc = null);

    /// <summary>
    /// Central saneada de alertas com deduplicação, ciclo de vida, retenção e exportação CSV (U8 / N7).
    /// Neutraliza injeção de fórmulas em CSV e nunca armazena áudio, tela, texto digitado ou tokens.
    /// </summary>
    public sealed class AlertLifecycleService
    {
        private readonly List<AlertEntry> _alerts = new();
        private readonly object _lock = new();
        private readonly TimeProvider _time;

        public AlertLifecycleService(TimeProvider? time = null)
        {
            _time = time ?? TimeProvider.System;
        }

        public AlertEntry Raise(string dedupKey, string category, AlertSeverity severity, string summaryCode)
        {
            var now = _time.GetUtcNow();
            lock (_lock)
            {
                var idx = _alerts.FindIndex(a =>
                    a.State != AlertLifecycleState.Resolved &&
                    string.Equals(a.DedupKey, dedupKey, StringComparison.Ordinal));
                if (idx >= 0)
                {
                    var updated = _alerts[idx] with
                    {
                        OccurrenceCount = _alerts[idx].OccurrenceCount + 1,
                        LastSeenAtUtc = now,
                        Severity = severity > _alerts[idx].Severity ? severity : _alerts[idx].Severity
                    };
                    _alerts[idx] = updated;
                    return updated;
                }

                var entry = new AlertEntry(
                    Id: Guid.NewGuid().ToString("N"),
                    DedupKey: dedupKey,
                    Category: category,
                    Severity: severity,
                    SummaryCode: summaryCode,
                    State: AlertLifecycleState.Active,
                    OccurrenceCount: 1,
                    FirstSeenAtUtc: now,
                    LastSeenAtUtc: now);
                _alerts.Add(entry);
                return entry;
            }
        }

        public IReadOnlyList<AlertEntry> List(AlertLifecycleState? filter = null)
        {
            lock (_lock)
            {
                IEnumerable<AlertEntry> query = _alerts;
                if (filter.HasValue) query = query.Where(a => a.State == filter.Value);
                return query.OrderByDescending(a => a.LastSeenAtUtc).ToList();
            }
        }

        public bool Acknowledge(string id)
        {
            var now = _time.GetUtcNow();
            lock (_lock)
            {
                var idx = _alerts.FindIndex(a => a.Id == id);
                if (idx < 0 || _alerts[idx].State == AlertLifecycleState.Resolved) return false;
                _alerts[idx] = _alerts[idx] with
                {
                    State = AlertLifecycleState.Acknowledged,
                    AcknowledgedAtUtc = now
                };
                return true;
            }
        }

        public bool Resolve(string id)
        {
            var now = _time.GetUtcNow();
            lock (_lock)
            {
                var idx = _alerts.FindIndex(a => a.Id == id);
                if (idx < 0) return false;
                _alerts[idx] = _alerts[idx] with
                {
                    State = AlertLifecycleState.Resolved,
                    ResolvedAtUtc = now
                };
                return true;
            }
        }

        public int PruneResolvedOlderThan(TimeSpan retention)
        {
            var cutoff = _time.GetUtcNow() - retention;
            lock (_lock)
            {
                return _alerts.RemoveAll(a =>
                    a.State == AlertLifecycleState.Resolved &&
                    a.ResolvedAtUtc.HasValue &&
                    a.ResolvedAtUtc.Value <= cutoff);
            }
        }

        public string ExportCsv()
        {
            var snapshot = List();
            var sb = new StringBuilder();
            sb.AppendLine("id,category,severity,summaryCode,state,occurrences,firstSeenUtc,lastSeenUtc");
            foreach (var a in snapshot)
            {
                sb.Append(EscapeCsvCell(a.Id)).Append(',')
                  .Append(EscapeCsvCell(a.Category)).Append(',')
                  .Append(a.Severity).Append(',')
                  .Append(EscapeCsvCell(a.SummaryCode)).Append(',')
                  .Append(a.State).Append(',')
                  .Append(a.OccurrenceCount.ToString(CultureInfo.InvariantCulture)).Append(',')
                  .Append(a.FirstSeenAtUtc.ToString("O", CultureInfo.InvariantCulture)).Append(',')
                  .Append(a.LastSeenAtUtc.ToString("O", CultureInfo.InvariantCulture))
                  .AppendLine();
            }
            return sb.ToString();
        }

        private static string EscapeCsvCell(string value)
        {
            var safe = value ?? string.Empty;
            if (safe.Length > 0 && (safe[0] is '=' or '+' or '-' or '@'))
            {
                safe = "'" + safe;
            }
            return $"\"{safe.Replace("\"", "\"\"", StringComparison.Ordinal)}\"";
        }
    }
}
