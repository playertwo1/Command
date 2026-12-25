using System;
using System.Collections.Generic;
using System.Globalization;
using System.IO;
using System.Linq;
using System.Text.Json;
using System.Text.RegularExpressions;
using System.Threading;
using System.Threading.Tasks;
using Command.Hubs;
using Command.Lib;
using Command.Models;
using Microsoft.AspNetCore.SignalR;
using Microsoft.Extensions.DependencyInjection;
using Microsoft.Extensions.Logging;

namespace Command.Services
{
    /// <summary>
    /// Armazenamento persistente de variáveis tipadas do usuário (`string`, `number`, `bool`)
    /// para uso em ações do deck, condições de multi-ação/gatilhos e interpolação `{{ vars.name }}`.
    /// </summary>
    public sealed class VariableService
    {
        public const string Event = "ReceiveVariablesUpdate";
        public const string TypeString = VariableTypes.String;
        public const string TypeNumber = VariableTypes.Number;
        public const string TypeBool = VariableTypes.Bool;

        private static readonly Regex ValidNamePattern = new(@"^[A-Za-z_][A-Za-z0-9_\-\.]{0,63}$", RegexOptions.Compiled);
        private static readonly JsonSerializerOptions JsonOptions = new()
        {
            WriteIndented = true,
            PropertyNamingPolicy = JsonNamingPolicy.CamelCase,
            PropertyNameCaseInsensitive = true,
        };

        private readonly IHubContext<DeckHub>? _hub;
        private readonly ILogger<VariableService>? _logger;
        private readonly string _storagePath;
        private readonly object _lock = new();
        private readonly Dictionary<string, DeckVariable> _variables = new(StringComparer.OrdinalIgnoreCase);

        [ActivatorUtilitiesConstructor]
        public VariableService(
            IHubContext<DeckHub>? hub = null,
            ILogger<VariableService>? logger = null,
            string? storagePath = null)
        {
            _hub = hub;
            _logger = logger;
            _storagePath = string.IsNullOrWhiteSpace(storagePath)
                ? Path.Combine(AppPaths.RoamingDir, "variables.json")
                : storagePath;
            Load();
        }

        public VariableService(
            ILogger<VariableService>? logger,
            IHubContext<DeckHub>? hub,
            string? dataDir)
            : this(hub, logger, string.IsNullOrWhiteSpace(dataDir) ? null : Path.Combine(dataDir, "variables.json"))
        {
        }

        public static bool IsValidName(string? name)
        {
            if (string.IsNullOrWhiteSpace(name)) return false;
            var trimmed = name.Trim();
            if (string.Equals(trimmed, "_receivedAt", StringComparison.OrdinalIgnoreCase))
                return false;
            return ValidNamePattern.IsMatch(trimmed);
        }

        public static string NormalizeType(string? type)
        {
            return (type ?? TypeString).Trim().ToLowerInvariant() switch
            {
                TypeNumber or "num" or "int" or "double" or "float" => TypeNumber,
                TypeBool or "boolean" => TypeBool,
                TypeString or "text" or "" => TypeString,
                _ => throw new ArgumentException($"Tipo de variável inválido: '{type}'. Use string, number ou bool.", nameof(type)),
            };
        }

        public IReadOnlyList<DeckVariable> GetAll()
        {
            lock (_lock)
            {
                return _variables.Values
                    .OrderBy(v => v.Name, StringComparer.OrdinalIgnoreCase)
                    .Select(v => v with { })
                    .ToList();
            }
        }

        public bool TryGet(string? name, out DeckVariable variable)
        {
            if (string.IsNullOrWhiteSpace(name))
            {
                variable = default!;
                return false;
            }

            lock (_lock)
            {
                if (_variables.TryGetValue(name.Trim(), out var existing))
                {
                    variable = existing with { };
                    return true;
                }
            }

            variable = default!;
            return false;
        }

        public DeckVariable Upsert(string name, string? type, string? rawValue, string? initialValue = null) =>
            Set(name, type, rawValue, initialValue);

        public DeckVariable Set(string name, string? type, string? rawValue, string? initialValue = null)
        {
            var normalizedName = ValidateName(name);
            var normalizedType = NormalizeType(type);
            var canonicalValue = CanonicalizeValue(normalizedType, rawValue);
            string canonicalInitial;
            if (initialValue is not null)
            {
                canonicalInitial = CanonicalizeValue(normalizedType, initialValue);
            }
            else
            {
                canonicalInitial = canonicalValue;
            }

            DeckVariable updated;

            lock (_lock)
            {
                if (!_variables.ContainsKey(normalizedName) && _variables.Count >= VariableLimits.MaxVariables)
                {
                    throw new InvalidOperationException(
                        L.Ui("Limite máximo de {max} variáveis atingido.")
                            .Replace("{max}", VariableLimits.MaxVariables.ToString(CultureInfo.InvariantCulture)));
                }

                if (initialValue is null &&
                    _variables.TryGetValue(normalizedName, out var existing) &&
                    string.Equals(existing.Type, normalizedType, StringComparison.OrdinalIgnoreCase) &&
                    !string.IsNullOrEmpty(existing.InitialValue))
                {
                    canonicalInitial = existing.InitialValue;
                }

                updated = new DeckVariable(
                    normalizedName,
                    normalizedType,
                    canonicalValue,
                    DateTimeOffset.UtcNow,
                    canonicalInitial);
                _variables[normalizedName] = updated;
                SaveLocked();
            }

            BroadcastBestEffort();
            return updated;
        }

        public DeckVariable Increment(string name, double delta = 1)
        {
            var normalizedName = ValidateName(name);
            if (double.IsNaN(delta) || double.IsInfinity(delta))
                throw new ArgumentException("Incremento inválido.", nameof(delta));

            DeckVariable updated;
            lock (_lock)
            {
                double current = 0;
                string initialValue = "0";
                if (_variables.TryGetValue(normalizedName, out var existing))
                {
                    if (!string.Equals(existing.Type, TypeNumber, StringComparison.OrdinalIgnoreCase))
                    {
                        throw new InvalidOperationException(
                            $"A variável '{normalizedName}' é do tipo '{existing.Type}' e não pode ser incrementada.");
                    }

                    if (!double.TryParse(existing.Value, NumberStyles.Float, CultureInfo.InvariantCulture, out current))
                    {
                        current = 0;
                    }

                    initialValue = string.IsNullOrEmpty(existing.InitialValue) ? "0" : existing.InitialValue;
                }
                else if (_variables.Count >= VariableLimits.MaxVariables)
                {
                    throw new InvalidOperationException(
                        L.Ui("Limite máximo de {max} variáveis atingido.")
                            .Replace("{max}", VariableLimits.MaxVariables.ToString(CultureInfo.InvariantCulture)));
                }

                var next = current + delta;
                if (double.IsNaN(next) || double.IsInfinity(next))
                    throw new ArgumentException("Resultado numérico inválido.", nameof(delta));

                updated = new DeckVariable(
                    normalizedName,
                    TypeNumber,
                    FormatNumber(next),
                    DateTimeOffset.UtcNow,
                    initialValue);
                _variables[normalizedName] = updated;
                SaveLocked();
            }

            BroadcastBestEffort();
            return updated;
        }

        public DeckVariable Decrement(string name, double delta = 1) => Increment(name, -delta);

        public DeckVariable Toggle(string name)
        {
            var normalizedName = ValidateName(name);
            DeckVariable updated;
            lock (_lock)
            {
                bool current = false;
                string initialValue = "false";
                if (_variables.TryGetValue(normalizedName, out var existing))
                {
                    if (!string.Equals(existing.Type, TypeBool, StringComparison.OrdinalIgnoreCase))
                    {
                        throw new InvalidOperationException(
                            $"A variável '{normalizedName}' é do tipo '{existing.Type}' e não pode ser alternada.");
                    }

                    bool.TryParse(existing.Value, out current);
                    initialValue = string.IsNullOrEmpty(existing.InitialValue) ? "false" : existing.InitialValue;
                }
                else if (_variables.Count >= VariableLimits.MaxVariables)
                {
                    throw new InvalidOperationException(
                        L.Ui("Limite máximo de {max} variáveis atingido.")
                            .Replace("{max}", VariableLimits.MaxVariables.ToString(CultureInfo.InvariantCulture)));
                }

                updated = new DeckVariable(
                    normalizedName,
                    TypeBool,
                    (!current).ToString().ToLowerInvariant(),
                    DateTimeOffset.UtcNow,
                    initialValue);
                _variables[normalizedName] = updated;
                SaveLocked();
            }

            BroadcastBestEffort();
            return updated;
        }

        public DeckVariable Reset(string name)
        {
            var normalizedName = ValidateName(name);
            DeckVariable updated;
            lock (_lock)
            {
                if (!_variables.TryGetValue(normalizedName, out var existing))
                {
                    throw new InvalidOperationException(
                        L.Ui("Variável \"{name}\" não encontrada.").Replace("{name}", normalizedName));
                }

                var resetValue = !string.IsNullOrEmpty(existing.InitialValue)
                    ? CanonicalizeValue(existing.Type, existing.InitialValue)
                    : existing.Type switch
                    {
                        TypeNumber => "0",
                        TypeBool => "false",
                        _ => string.Empty,
                    };

                updated = existing with
                {
                    Value = resetValue,
                    UpdatedAtUtc = DateTimeOffset.UtcNow,
                };
                _variables[normalizedName] = updated;
                SaveLocked();
            }

            BroadcastBestEffort();
            return updated;
        }

        public DeckVariable ApplyOperation(
            string name,
            string operation,
            string? value = null,
            double step = 1,
            string? type = null)
        {
            var normalizedName = ValidateName(name);
            var op = (operation ?? "set").Trim().ToLowerInvariant();
            switch (op)
            {
                case "set":
                    {
                        var resolvedType = !string.IsNullOrWhiteSpace(type)
                            ? type
                            : (TryGet(normalizedName, out var existing) ? existing.Type : TypeString);
                        return Set(normalizedName, resolvedType, value ?? string.Empty);
                    }
                case "increment":
                    return Increment(normalizedName, step);
                case "decrement":
                    return Decrement(normalizedName, step);
                case "toggle":
                    return Toggle(normalizedName);
                case "reset":
                    return Reset(normalizedName);
                default:
                    throw new ArgumentException(
                        L.Ui("Operação de variável desconhecida: {operation}.").Replace("{operation}", op),
                        nameof(operation));
            }
        }

        public bool Delete(string name)
        {
            if (string.IsNullOrWhiteSpace(name)) return false;
            bool removed;
            lock (_lock)
            {
                removed = _variables.Remove(name.Trim());
                if (removed) SaveLocked();
            }

            if (removed) BroadcastBestEffort();
            return removed;
        }

        /// <summary>
        /// Payload compacto enviado via SignalR (`ReceiveVariablesUpdate`): mapa `nome -> valor tipado`.
        /// </summary>
        public Dictionary<string, object?> GetStatePayload()
        {
            lock (_lock)
            {
                var payload = new Dictionary<string, object?>(_variables.Count, StringComparer.OrdinalIgnoreCase);
                foreach (var v in _variables.Values)
                {
                    payload[v.Name] = v.Type switch
                    {
                        TypeNumber when double.TryParse(v.Value, NumberStyles.Float, CultureInfo.InvariantCulture, out var n) => n,
                        TypeBool when bool.TryParse(v.Value, out var b) => b,
                        _ => v.Value,
                    };
                }
                return payload;
            }
        }

        public Dictionary<string, object?> GetState() => GetStatePayload();

        private static string ValidateName(string? name)
        {
            if (!IsValidName(name))
            {
                throw new ArgumentException(
                    "Nome de variável inválido. Use letras, números, '_', '-' ou '.' (1-64 caracteres, começando com letra ou '_').",
                    nameof(name));
            }
            return name!.Trim();
        }

        private static string CanonicalizeValue(string type, string? rawValue)
        {
            var raw = rawValue ?? string.Empty;
            if (raw.Length > VariableLimits.MaxValueLength)
            {
                throw new ArgumentException(
                    L.Ui("Valor da variável excede o limite de {max} caracteres.")
                        .Replace("{max}", VariableLimits.MaxValueLength.ToString(CultureInfo.InvariantCulture)),
                    nameof(rawValue));
            }

            return type switch
            {
                TypeNumber => TryParseFiniteDouble(raw, out var num)
                    ? FormatNumber(num)
                    : throw new ArgumentException($"Valor numérico inválido: '{raw}'.", nameof(rawValue)),
                TypeBool => TryParseBool(raw, out var b)
                    ? b.ToString().ToLowerInvariant()
                    : throw new ArgumentException($"Valor booleano inválido: '{raw}'.", nameof(rawValue)),
                _ => raw,
            };
        }

        internal static bool TryParseFiniteDouble(string? raw, out double value)
        {
            if (string.IsNullOrWhiteSpace(raw))
            {
                value = 0;
                return false;
            }
            if (double.TryParse(raw.Trim(), NumberStyles.Float, CultureInfo.InvariantCulture, out var num) &&
                !double.IsNaN(num) && !double.IsInfinity(num))
            {
                value = num;
                return true;
            }
            value = 0;
            return false;
        }

        internal static bool TryParseBool(string? raw, out bool value)
        {
            switch ((raw ?? string.Empty).Trim().ToLowerInvariant())
            {
                case "true":
                case "1":
                case "yes":
                case "sim":
                case "on":
                    value = true;
                    return true;
                case "false":
                case "0":
                case "no":
                case "nao":
                case "não":
                case "off":
                    value = false;
                    return true;
                default:
                    value = false;
                    return false;
            }
        }

        private static string FormatNumber(double value)
        {
            if (Math.Abs(value - Math.Truncate(value)) < 1e-9 && Math.Abs(value) < 1e15)
            {
                return ((long)Math.Truncate(value)).ToString(CultureInfo.InvariantCulture);
            }
            return value.ToString("G15", CultureInfo.InvariantCulture);
        }

        private void Load()
        {
            try
            {
                if (!File.Exists(_storagePath)) return;
                var json = File.ReadAllText(_storagePath);
                var loaded = JsonSerializer.Deserialize<List<DeckVariable>>(json, JsonOptions);
                if (loaded is null) return;

                lock (_lock)
                {
                    _variables.Clear();
                    foreach (var item in loaded)
                    {
                        if (!IsValidName(item.Name)) continue;
                        var type = item.Type is TypeNumber or TypeBool or TypeString ? item.Type : TypeString;
                        _variables[item.Name.Trim()] = item with
                        {
                            Name = item.Name.Trim(),
                            Type = type,
                            Value = item.Value ?? string.Empty,
                            InitialValue = item.InitialValue ?? string.Empty,
                        };
                    }
                }
            }
#pragma warning disable CA1031 // Corrupt variables file should not crash startup
            catch (Exception ex)
            {
                _logger?.LogWarning(ex, "VariableService: falha ao ler {Path}", _storagePath);
            }
#pragma warning restore CA1031
        }

        private void SaveLocked()
        {
            try
            {
                var dir = Path.GetDirectoryName(_storagePath);
                if (!string.IsNullOrEmpty(dir)) Directory.CreateDirectory(dir);
                var tmp = _storagePath + ".tmp";
                var ordered = _variables.Values.OrderBy(v => v.Name, StringComparer.OrdinalIgnoreCase).ToList();
                File.WriteAllText(tmp, JsonSerializer.Serialize(ordered, JsonOptions));
                File.Move(tmp, _storagePath, overwrite: true);
            }
#pragma warning disable CA1031 // Best-effort atomic persistence
            catch (Exception ex)
            {
                _logger?.LogWarning(ex, "VariableService: falha ao salvar {Path}", _storagePath);
            }
#pragma warning restore CA1031
        }

        private void BroadcastBestEffort()
        {
            if (_hub is null) return;
            var payload = GetStatePayload();
            _ = Task.Run(async () =>
            {
                try
                {
                    await _hub.Clients.All.SendAsync(Event, payload, CancellationToken.None);
                }
#pragma warning disable CA1031 // Best-effort SignalR broadcast
                catch (Exception ex)
                {
                    _logger?.LogDebug(ex, "VariableService: falha ao enviar {Event}", Event);
                }
#pragma warning restore CA1031
            });
        }
    }

    public sealed record DeckVariable(
        string Name,
        string Type,
        string Value,
        DateTimeOffset UpdatedAtUtc,
        string InitialValue = "");
}
