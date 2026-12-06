using System.Collections.Generic;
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
        private static readonly HashSet<string> AllowedCategories = new(System.StringComparer.OrdinalIgnoreCase)
        {
            // Luzes e dimmers
            "dj", "dd", "dc", "xdd", "fwd", "tgq", "fwl", "tyndj", "sxd", "gyd",
            // Tomadas, reguas e interruptores
            "cz", "pc", "kg", "tdq",
        };

        /// <summary>Somente categorias seguras de luz, interruptor e tomada.</summary>
        public static bool IsAllowedCategory(string? category)
            => !string.IsNullOrWhiteSpace(category) && AllowedCategories.Contains(category.Trim());

        /// <summary>Somente DPs seguros de energia, brilho, temperatura de cor e cor.</summary>
        public static bool IsAllowedFunction(string? code, TuyaFunction? fn)
        {
            if (string.IsNullOrWhiteSpace(code) || fn == null) return false;
            var type = (fn.Type ?? "").Trim();
            if (type.Equals("Boolean", System.StringComparison.OrdinalIgnoreCase))
                return IsSwitchCode(code);
            if (type.Equals("Integer", System.StringComparison.OrdinalIgnoreCase))
                return code.StartsWith("bright", System.StringComparison.Ordinal) ||
                       code.StartsWith("temp_value", System.StringComparison.Ordinal);
            if (type.Equals("Json", System.StringComparison.OrdinalIgnoreCase))
                return code is "colour_data" or "colour_data_v2";
            if (type.Equals("Enum", System.StringComparison.OrdinalIgnoreCase))
                return code == "work_mode";
            return false;
        }

        public static Dictionary<string, TuyaFunction> FilterAllowedFunctions(IDictionary<string, TuyaFunction> functions)
        {
            var filtered = new Dictionary<string, TuyaFunction>();
            foreach (var (code, fn) in functions)
            {
                if (IsAllowedFunction(code, fn))
                    filtered[code] = fn;
            }
            return filtered;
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
