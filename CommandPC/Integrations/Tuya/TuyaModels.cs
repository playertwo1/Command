using System;
using System.Collections.Generic;
using System.Globalization;
using System.Linq;
using System.Text.Json;
using System.Text.Json.Serialization;

namespace Command.Services.Tuya
{
    /// <summary>Sessao de uma conta Tuya, persistida em %LocalAppData%\Command\tuya.json.</summary>
    public class TuyaConfig
    {
        public string? UserCode { get; set; }
        public TuyaToken? Token { get; set; }

        /// <summary>
        /// Registro de app usado no login por QR. Fica em configuracao (e nao hardcoded) porque
        /// e o unico ponto que muda quando/se a Tuya aprovar um registro proprio do Command.
        /// O default aponta para o registro publico do Home Assistant, que so e aceito pelos
        /// apps Smart Life e Tuya Smart -- apps de marca (Nova Digital etc) recusam o scan.
        /// </summary>
        public string ClientId { get; set; } = "HA_3y9q4ak7g4ephrvke";
        public string Schema { get; set; } = "haauthorize";

        public bool HasSession => Token != null && !string.IsNullOrEmpty(Token.AccessToken);
    }

    public class TuyaToken
    {
        [JsonPropertyName("access_token")] public string AccessToken { get; set; } = "";
        [JsonPropertyName("refresh_token")] public string RefreshToken { get; set; } = "";
        [JsonPropertyName("uid")] public string Uid { get; set; } = "";
        [JsonPropertyName("terminal_id")] public string TerminalId { get; set; } = "";
        [JsonPropertyName("endpoint")] public string Endpoint { get; set; } = "";

        /// <summary>Instante (epoch ms) em que o token foi emitido.</summary>
        [JsonPropertyName("t")] public long IssuedAt { get; set; }

        /// <summary>Validade em SEGUNDOS a partir de IssuedAt (a API devolve assim).</summary>
        [JsonPropertyName("expire_time")] public long ExpiresInSeconds { get; set; }

        [JsonIgnore] public long ExpiresAtMs => IssuedAt + ExpiresInSeconds * 1000;
    }

    public class TuyaHome
    {
        public string Id { get; set; } = "";
        public string Name { get; set; } = "";
    }

    public class TuyaRoom
    {
        public string Id { get; set; } = "";
        public string Name { get; set; } = "";
    }

    public class TuyaDevice
    {
        public string Id { get; set; } = "";
        public string Name { get; set; } = "";
        public string Category { get; set; } = "";
        public string? ProductName { get; set; }
        public string? HomeId { get; set; }
        public string? HomeName { get; set; }
        public string? RoomId { get; set; }
        public string? RoomName { get; set; }
        public bool Online { get; set; }
        public string? Icon { get; set; }

        /// <summary>Estado atual por code de DP (ex.: switch_led -> true).</summary>
        public Dictionary<string, object?> Status { get; set; } = new();

        /// <summary>Funcoes comandaveis; alimenta os campos em cascata do editor de botao.</summary>
        public Dictionary<string, TuyaFunction> Functions { get; set; } = new();

        /// <summary>
        /// Mapa dpId -> code usado para traduzir os relatos do MQTT. Dispositivos com
        /// support_local reportam por dpId numerico; sem ele, o push vem inutilizavel.
        /// </summary>
        public Dictionary<string, string> DpIdToCode { get; set; } = new();

        public bool SupportLocal { get; set; }
    }

    public class TuyaFunction
    {
        /// <summary>Boolean | Integer | Enum | Json | String | Raw</summary>
        public string Type { get; set; } = "";

        /// <summary>JSON cru dos limites: {"min":10,"max":1000,...} ou {"range":[...]}.</summary>
        public string? Values { get; set; }
    }

    /// <summary>
    /// Politica de seguranca da integracao Tuya: restringe dispositivos a luzes, interruptores
    /// e tomadas autorizados, e restringe DPs a funcoes seguras (sem cameras, fechaduras ou
    /// comandos arbitrarios).
    /// </summary>
    public static class TuyaDevicePolicy
    {
        private static readonly HashSet<string> AllowedLightCategories = new(System.StringComparer.OrdinalIgnoreCase)
        {
            "dj", "dd", "dc",
        };

        private static readonly HashSet<string> AllowedOutletCategories = new(System.StringComparer.OrdinalIgnoreCase)
        {
            "cz", "pc",
        };

        private static readonly HashSet<string> AllowedSwitchCategories = new(System.StringComparer.OrdinalIgnoreCase)
        {
            "kg",
        };

        /// <summary>Somente categorias seguras de luz, interruptor e tomada.</summary>
        public static bool IsAllowedCategory(string? category)
            => IsLightCategory(category) || IsOutletCategory(category) || IsSwitchCategory(category);

        public static bool IsLightCategory(string? category)
            => !string.IsNullOrWhiteSpace(category) && AllowedLightCategories.Contains(category.Trim());

        public static bool IsOutletCategory(string? category)
            => !string.IsNullOrWhiteSpace(category) && AllowedOutletCategories.Contains(category.Trim());

        public static bool IsSwitchCategory(string? category)
            => !string.IsNullOrWhiteSpace(category) && AllowedSwitchCategories.Contains(category.Trim());

        /// <summary>Interruptores/tomadas expõem somente liga/desliga; luzes também aceitam capacidades tipadas.</summary>
        public static bool IsAllowedFunction(string? category, string? code, TuyaFunction? fn)
        {
            if (!IsAllowedCategory(category) || string.IsNullOrWhiteSpace(code) || fn == null) return false;
            var type = (fn.Type ?? "").Trim();
            if (type.Equals("Boolean", System.StringComparison.OrdinalIgnoreCase))
                return IsSwitchCode(code);
            if (!IsLightCategory(category)) return false;
            if (type.Equals("Integer", System.StringComparison.OrdinalIgnoreCase))
                return code.StartsWith("bright", System.StringComparison.OrdinalIgnoreCase) ||
                       code.StartsWith("temp_value", System.StringComparison.OrdinalIgnoreCase);
            if (type.Equals("Json", System.StringComparison.OrdinalIgnoreCase))
                return code.Equals("colour_data", System.StringComparison.OrdinalIgnoreCase) ||
                       code.Equals("colour_data_v2", System.StringComparison.OrdinalIgnoreCase);
            if (type.Equals("Enum", System.StringComparison.OrdinalIgnoreCase))
                return code.Equals("work_mode", System.StringComparison.OrdinalIgnoreCase);
            return false;
        }

        /// <summary>
        /// Valida e normaliza o valor contra a especificacao declarada pelo aparelho. Nunca lanca:
        /// valor ou especificacao malformados (JSON de outro tipo, numero fora do decimal, etc.)
        /// voltam como <c>false</c> com uma mensagem, e nada e enviado.
        /// </summary>
        public static bool TryPrepareCommand(TuyaDevice device, string code, object? value,
            out object? preparedValue, out string? error)
        {
            try
            {
                return PrepareCommand(device, code, value, out preparedValue, out error);
            }
            catch (Exception ex) when (ex is InvalidOperationException or ArgumentException or FormatException
                                           or OverflowException or JsonException)
            {
                preparedValue = null;
                error = "Valor ou especificacao Tuya invalidos.";
                return false;
            }
        }

        private static bool PrepareCommand(TuyaDevice device, string code, object? value,
            out object? preparedValue, out string? error)
        {
            preparedValue = null;
            error = null;
            if (!IsAllowedCategory(device.Category))
            {
                error = "Categoria de dispositivo Tuya nao permitida.";
                return false;
            }
            if (!device.Functions.TryGetValue(code, out var fn) || !IsAllowedFunction(device.Category, code, fn))
            {
                error = "Funcao Tuya nao permitida.";
                return false;
            }

            var type = fn.Type.Trim();
            if (type.Equals("Boolean", System.StringComparison.OrdinalIgnoreCase))
            {
                if (TryBoolean(value, out var boolean))
                {
                    preparedValue = boolean;
                    return true;
                }
                error = "A funcao Tuya exige valor booleano.";
                return false;
            }

            if (type.Equals("Integer", System.StringComparison.OrdinalIgnoreCase))
            {
                if (!TryDecimal(value, out var number) || number != decimal.Truncate(number) ||
                    number < long.MinValue || number > long.MaxValue ||
                    !TryIntegerRange(fn.Values, number))
                {
                    error = "Valor inteiro fora da faixa declarada pelo dispositivo.";
                    return false;
                }
                preparedValue = decimal.ToInt64(number);
                return true;
            }

            if (type.Equals("Enum", System.StringComparison.OrdinalIgnoreCase))
            {
                var text = ScalarString(value);
                if (text != null && IsDeclaredEnumValue(fn.Values, text))
                {
                    preparedValue = text;
                    return true;
                }
                error = "Valor nao permitido para a funcao Tuya.";
                return false;
            }

            if (type.Equals("Json", System.StringComparison.OrdinalIgnoreCase) && TryPrepareColor(value, out var colorJson))
            {
                preparedValue = colorJson;
                return true;
            }

            error = "Valor JSON de cor invalido; use h (0..360), s e v (0..1000).";
            return false;
        }

        public static Dictionary<string, TuyaFunction> FilterAllowedFunctions(string category,
            IDictionary<string, TuyaFunction> functions)
        {
            var filtered = new Dictionary<string, TuyaFunction>();
            foreach (var (code, fn) in functions)
            {
                if (IsAllowedFunction(category, code, fn))
                    filtered[code] = fn;
            }
            return filtered;
        }

        private static bool TryBoolean(object? value, out bool result)
        {
            if (value is JsonElement element)
            {
                if (element.ValueKind == JsonValueKind.True) { result = true; return true; }
                if (element.ValueKind == JsonValueKind.False) { result = false; return true; }
                if (element.ValueKind == JsonValueKind.String && bool.TryParse(element.GetString(), out result)) return true;
            }
            if (value is bool boolean) { result = boolean; return true; }
            if (value is string text && bool.TryParse(text, out result)) return true;
            result = false;
            return false;
        }

        private static bool TryDecimal(object? value, out decimal result)
        {
            if (value is JsonElement element)
            {
                if (element.ValueKind == JsonValueKind.Number) return element.TryGetDecimal(out result);
                if (element.ValueKind == JsonValueKind.String)
                    return decimal.TryParse(element.GetString(), NumberStyles.Number, CultureInfo.InvariantCulture, out result);
            }
            if (value is decimal number) { result = number; return true; }
            var text = ScalarString(value);
            return decimal.TryParse(text, NumberStyles.Number, CultureInfo.InvariantCulture, out result);
        }

        private static string? ScalarString(object? value) => value switch
        {
            string text => text,
            JsonElement element when element.ValueKind == JsonValueKind.String => element.GetString(),
            JsonElement element when element.ValueKind == JsonValueKind.Number => element.GetRawText(),
            byte or sbyte or short or ushort or int or uint or long or ulong or float or double or decimal
                => Convert.ToString(value, CultureInfo.InvariantCulture),
            _ => null,
        };

        /// <summary>Raiz do JSON de limites; so objeto serve (array, texto ou numero sao spec malformada).</summary>
        private static bool TryParseObject(string? json, out JsonDocument? doc)
        {
            doc = null;
            if (string.IsNullOrWhiteSpace(json)) return false;
            try
            {
                var parsed = JsonDocument.Parse(json);
                if (parsed.RootElement.ValueKind != JsonValueKind.Object)
                {
                    parsed.Dispose();
                    return false;
                }
                doc = parsed;
                return true;
            }
            catch (Exception ex) when (ex is JsonException or ArgumentException) { return false; }
        }

        /// <summary>Propriedade numerica de um objeto; outro tipo de valor nao e numero (e nao lanca).</summary>
        private static bool TryGetNumber(JsonElement obj, string name, out decimal number)
        {
            number = 0;
            return obj.ValueKind == JsonValueKind.Object &&
                   obj.TryGetProperty(name, out var element) &&
                   element.ValueKind == JsonValueKind.Number &&
                   element.TryGetDecimal(out number);
        }

        private static bool TryIntegerRange(string? values, decimal value)
        {
            if (!TryParseObject(values, out var doc)) return false;
            using (doc)
            {
                var root = doc!.RootElement;
                if (!TryGetNumber(root, "min", out var min) || !TryGetNumber(root, "max", out var max) ||
                    min > max || value < min || value > max)
                    return false;

                var step = 1m;
                if (root.TryGetProperty("step", out _))
                {
                    // step declarado mas ilegivel (texto, null, estouro): spec malformada, recusa.
                    if (!TryGetNumber(root, "step", out step) || step <= 0) return false;
                }

                try { return (value - min) % step == 0; }
                catch (OverflowException) { return false; }
            }
        }

        private static bool IsDeclaredEnumValue(string? values, string value)
        {
            if (!TryParseObject(values, out var doc)) return false;
            using (doc)
            {
                return doc!.RootElement.TryGetProperty("range", out var range) &&
                       range.ValueKind == JsonValueKind.Array &&
                       range.EnumerateArray().Any(item => item.ValueKind == JsonValueKind.String &&
                           string.Equals(item.GetString(), value, StringComparison.Ordinal));
            }
        }

        private static bool TryPrepareColor(object? value, out string json)
        {
            json = "";
            var text = value is JsonElement element
                ? element.ValueKind == JsonValueKind.Object ? element.GetRawText() : ScalarString(value)
                : ScalarString(value);
            if (!TryParseObject(text, out var doc)) return false;
            using (doc)
            {
                var root = doc!.RootElement;
                if (root.EnumerateObject().Count() != 3 ||
                    !TryGetNumber(root, "h", out var h) || h is < 0 or > 360 ||
                    !TryGetNumber(root, "s", out var s) || s is < 0 or > 1000 ||
                    !TryGetNumber(root, "v", out var v) || v is < 0 or > 1000)
                    return false;
                json = root.GetRawText();
                return true;
            }
        }

        private static bool IsSwitchCode(string code)
        {
            if (code is "switch" or "switch_led" or "switch_all") return true;
            if (!code.StartsWith("switch_", System.StringComparison.Ordinal)) return false;

            var suffix = code["switch_".Length..];
            if (suffix.StartsWith("led_", System.StringComparison.Ordinal))
                suffix = suffix["led_".Length..];
            else if (suffix.StartsWith("usb_", System.StringComparison.Ordinal))
                suffix = suffix["usb_".Length..];
            else if (suffix.StartsWith("usb", System.StringComparison.Ordinal))
                suffix = suffix["usb".Length..];

            if (suffix.Length == 0) return false;
            foreach (var ch in suffix)
            {
                if (ch < '0' || ch > '9') return false;
            }
            return true;
        }
    }
}
