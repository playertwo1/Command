using System;
using System.Collections.Generic;
using System.Globalization;
using System.IO;
using System.Linq;
using System.Text.Json;
using System.Threading.Tasks;
using Command.Hubs;
using Command.Lib;
using Command.Models;
using Microsoft.AspNetCore.SignalR;
using Microsoft.Extensions.Logging;

namespace Command.Services
{
    /// <summary>
    /// Armazenamento persistente de variáveis personalizadas tipadas (string, number, bool)
    /// em variables.json sob AppPaths.RoamingDir, com sincronização em tempo real via SignalR.
    /// </summary>
    public class VariableService
    {
        public const string Event = "ReceiveVariables";

        private static readonly JsonSerializerOptions JsonOpts = new()
        {
            PropertyNameCaseInsensitive = true,
            WriteIndented = true,
        };

        private readonly ILogger<VariableService> _logger;
        private readonly IHubContext<DeckHub>? _hub;
        private readonly string? _customDataDir;
        private readonly object _lock = new();
        private readonly Dictionary<string, UserVariable> _variables;

        public VariableService(
            ILogger<VariableService> logger,
            IHubContext<DeckHub>? hub = null,
            string? dataDir = null)
        {
            _logger = logger;
            _hub = hub;
            _customDataDir = dataDir;
            _variables = Load();
        }

        private string FilePath => Path.Combine(_customDataDir ?? AppPaths.RoamingDir, "variables.json");

        public IReadOnlyList<UserVariable> GetAll()
        {
            lock (_lock)
            {
                return _variables.Values
                    .OrderBy(v => v.Name, StringComparer.OrdinalIgnoreCase)
                    .Select(v => v.Clone())
                    .ToList();
            }
        }

        public bool TryGet(string? name, out UserVariable variable)
        {
            if (string.IsNullOrWhiteSpace(name))
            {
                variable = null!;
                return false;
            }

            lock (_lock)
            {
                if (_variables.TryGetValue(name.Trim(), out var existing))
                {
                    variable = existing.Clone();
                    return true;
                }
            }

            variable = null!;
            return false;
        }

        /// <summary>Mapa compacto (nome -> valor em texto) enviado aos clientes em ReceiveVariables.</summary>
        public Dictionary<string, string> GetState()
        {
            lock (_lock)
            {
                return _variables.ToDictionary(kv => kv.Key, kv => kv.Value.Value, StringComparer.Ordinal);
            }
        }

        public UserVariable Upsert(string name, string type, string? value, string? initialValue = null)
        {
            var normalizedName = ValidateName(name);
            var normalizedType = NormalizeType(type);
            var normalizedValue = CoerceValue(normalizedType, value);
            var normalizedInitial = initialValue != null
                ? CoerceValue(normalizedType, initialValue)
                : normalizedValue;

            UserVariable saved;
            lock (_lock)
            {
                if (!_variables.ContainsKey(normalizedName) && _variables.Count >= VariableLimits.MaxVariables)
                {
                    throw new ArgumentException(
                        L.T("Limite máximo de {max} variáveis atingido.", ("max", VariableLimits.MaxVariables)));
                }

                var entry = new UserVariable
                {
                    Name = normalizedName,
                    Type = normalizedType,
                    Value = normalizedValue,
                    InitialValue = normalizedInitial,
                };
                _variables[normalizedName] = entry;
                Save();
                saved = entry.Clone();
            }

            _ = BroadcastAsync();
            return saved;
        }

        public bool Delete(string name)
        {
            if (string.IsNullOrWhiteSpace(name)) return false;
            var key = name.Trim();
            bool removed;
            lock (_lock)
            {
                removed = _variables.Remove(key);
                if (removed) Save();
            }

            if (removed) _ = BroadcastAsync();
            return removed;
        }

        public UserVariable ApplyOperation(string name, string operation, string? value = null, double step = 1)
        {
            var normalizedName = ValidateName(name);
            var op = (operation ?? "set").Trim().ToLowerInvariant();

            UserVariable updated;
            lock (_lock)
            {
                _variables.TryGetValue(normalizedName, out var existing);

                switch (op)
                {
                    case "set":
                        {
                            var targetType = existing?.Type ?? VariableTypes.String;
                            var coerced = CoerceValue(targetType, value);
                            if (existing == null)
                            {
                                EnsureCapacityForNew();
                                existing = new UserVariable
                                {
                                    Name = normalizedName,
                                    Type = targetType,
                                    Value = coerced,
                                    InitialValue = coerced,
                                };
                                _variables[normalizedName] = existing;
                            }
                            else
                            {
                                existing.Value = coerced;
                            }
                            break;
                        }

                    case "increment":
                    case "decrement":
                        {
                            if (double.IsNaN(step) || double.IsInfinity(step))
                                throw new ArgumentException(L.T("O passo deve ser um número válido."));

                            if (existing == null)
                            {
                                EnsureCapacityForNew();
                                existing = new UserVariable
                                {
                                    Name = normalizedName,
                                    Type = VariableTypes.Number,
                                    Value = "0",
                                    InitialValue = "0",
                                };
                                _variables[normalizedName] = existing;
                            }
                            else if (existing.Type != VariableTypes.Number)
                            {
                                throw new ArgumentException(
                                    L.T("A variável \"{name}\" não é numérica.", ("name", normalizedName)));
                            }

                            var current = ParseFiniteDouble(existing.Value);
                            var delta = op == "increment" ? step : -step;
                            var next = current + delta;
                            if (double.IsNaN(next) || double.IsInfinity(next))
                                throw new ArgumentException(L.T("O resultado numérico ultrapassou o limite suportado."));

                            existing.Value = FormatNumber(next);
                            break;
                        }

                    case "toggle":
                        {
                            if (existing == null)
                            {
                                EnsureCapacityForNew();
                                existing = new UserVariable
                                {
                                    Name = normalizedName,
                                    Type = VariableTypes.Bool,
                                    Value = "true",
                                    InitialValue = "false",
                                };
                                _variables[normalizedName] = existing;
                            }
                            else if (existing.Type != VariableTypes.Bool)
                            {
                                throw new ArgumentException(
                                    L.T("A variável \"{name}\" não é booleana.", ("name", normalizedName)));
                            }
                            else
                            {
                                var current = TryParseBool(existing.Value, out var b) && b;
                                existing.Value = current ? "false" : "true";
                            }
                            break;
                        }

                    case "reset":
                        {
                            if (existing == null)
                            {
                                throw new ArgumentException(
                                    L.T("Variável \"{name}\" não encontrada.", ("name", normalizedName)));
                            }

                            existing.Value = CoerceValue(existing.Type, existing.InitialValue);
                            break;
                        }

                    default:
                        throw new ArgumentException(
                            L.T("Operação de variável desconhecida: {operation}.", ("operation", op)));
                }

                Save();
                updated = existing.Clone();
            }

            _ = BroadcastAsync();
            return updated;
        }

        public static string ValidateName(string? name)
        {
            var trimmed = (name ?? string.Empty).Trim();
            if (!VariableLimits.NamePattern.IsMatch(trimmed) ||
                string.Equals(trimmed, "_receivedAt", StringComparison.Ordinal))
            {
                throw new ArgumentException(
                    L.T("Nome de variável inválido. Use apenas letras, números, sublinhado (_) e ponto (.), até 64 caracteres."));
            }
            return trimmed;
        }

        public static string NormalizeType(string? type)
        {
            var normalized = (type ?? VariableTypes.String).Trim().ToLowerInvariant();
            if (!VariableTypes.IsValid(normalized))
            {
                throw new ArgumentException(
                    L.T("Tipo de variável inválido. Use string, number ou bool."));
            }
            return normalized;
        }

        public static string CoerceValue(string type, string? rawValue)
        {
            var text = rawValue ?? string.Empty;
            if (text.Length > VariableLimits.MaxValueLength)
            {
                throw new ArgumentException(
                    L.T("Valor da variável excede o limite de {max} caracteres.", ("max", VariableLimits.MaxValueLength)));
            }

            switch (type)
            {
                case VariableTypes.Number:
                    {
                        if (string.IsNullOrWhiteSpace(text)) return "0";
                        if (!TryParseFiniteDouble(text, out var number))
                        {
                            throw new ArgumentException(L.T("Valor numérico inválido."));
                        }
                        return FormatNumber(number);
                    }

                case VariableTypes.Bool:
                    {
                        if (string.IsNullOrWhiteSpace(text)) return "false";
                        if (!TryParseBool(text, out var flag))
                        {
                            throw new ArgumentException(L.T("Valor booleano inválido. Use true ou false."));
                        }
                        return flag ? "true" : "false";
                    }

                default:
                    return text;
            }
        }

        public static bool TryParseFiniteDouble(string? raw, out double value)
        {
            if (!string.IsNullOrWhiteSpace(raw) &&
                double.TryParse(raw.Trim(), NumberStyles.Float, CultureInfo.InvariantCulture, out var parsed) &&
                !double.IsNaN(parsed) &&
                !double.IsInfinity(parsed))
            {
                value = parsed == 0 ? 0 : parsed;
                return true;
            }
            value = 0;
            return false;
        }

        public static bool TryParseBool(string? raw, out bool value)
        {
            var trimmed = (raw ?? string.Empty).Trim().ToLowerInvariant();
            switch (trimmed)
            {
                case "true":
                case "1":
                    value = true;
                    return true;
                case "false":
                case "0":
                    value = false;
                    return true;
                default:
                    value = false;
                    return false;
            }
        }

        private static double ParseFiniteDouble(string? raw) =>
            TryParseFiniteDouble(raw, out var d) ? d : 0;

        private static string FormatNumber(double value)
        {
            if (value == 0) value = 0;
            return value.ToString("G15", CultureInfo.InvariantCulture);
        }

        private void EnsureCapacityForNew()
        {
            if (_variables.Count >= VariableLimits.MaxVariables)
            {
                throw new ArgumentException(
                    L.T("Limite máximo de {max} variáveis atingido.", ("max", VariableLimits.MaxVariables)));
            }
        }

        private async Task BroadcastAsync()
        {
            if (_hub == null) return;
            try
            {
                await _hub.Clients.All.SendAsync(Event, GetState());
            }
#pragma warning disable CA1031 // Best-effort SignalR broadcast
            catch (Exception ex)
            {
                Lib.Log.Debug(ex, "VariableService: falha ao transmitir estado ({Event})", Event);
            }
#pragma warning restore CA1031
        }

        private Dictionary<string, UserVariable> Load()
        {
            var result = new Dictionary<string, UserVariable>(StringComparer.Ordinal);
            try
            {
                if (!File.Exists(FilePath)) return result;
                var list = JsonSerializer.Deserialize<List<UserVariable>>(File.ReadAllText(FilePath), JsonOpts);
                if (list == null) return result;
                foreach (var item in list)
                {
                    if (item == null || !VariableLimits.NamePattern.IsMatch(item.Name ?? string.Empty))
                        continue;
                    if (string.Equals(item.Name, "_receivedAt", StringComparison.Ordinal))
                        continue;
                    var type = VariableTypes.IsValid(item.Type?.Trim().ToLowerInvariant())
                        ? item.Type!.Trim().ToLowerInvariant()
                        : VariableTypes.String;
                    try
                    {
                        var coercedValue = CoerceValue(type, item.Value);
                        var coercedInitial = CoerceValue(type, item.InitialValue);
                        result[item.Name] = new UserVariable
                        {
                            Name = item.Name,
                            Type = type,
                            Value = coercedValue,
                            InitialValue = coercedInitial,
                        };
                    }
                    catch (ArgumentException)
                    {
                        // Ignora entrada corrompida individualmente sem descartar as demais.
                    }
                    if (result.Count >= VariableLimits.MaxVariables) break;
                }
            }
#pragma warning disable CA1031 // Fallback to empty variable store on corrupt or unreadable file
            catch (Exception ex)
            {
                _logger.LogWarning(ex, "variables.json ilegivel, iniciando sem variaveis");
            }
#pragma warning restore CA1031
            return result;
        }

        private void Save()
        {
            try
            {
                var dir = Path.GetDirectoryName(FilePath);
                if (!string.IsNullOrEmpty(dir)) Directory.CreateDirectory(dir);
                var tmp = FilePath + ".tmp";
                var ordered = _variables.Values.OrderBy(v => v.Name, StringComparer.Ordinal).ToList();
                File.WriteAllText(tmp, JsonSerializer.Serialize(ordered, JsonOpts));
                File.Move(tmp, FilePath, overwrite: true);
            }
#pragma warning disable CA1031 // Best-effort variable persistence
            catch (Exception ex)
            {
                _logger.LogWarning(ex, "Falha ao gravar variables.json");
            }
#pragma warning restore CA1031
        }
    }
}
