using System;
using System.Collections.Generic;
using System.Linq;
using System.Net;
using System.Text.Json;
using Command.Lib;
using Command.Lib.Input;
using Command.Models;
using Microsoft.AspNetCore.Http;

namespace Command.Services
{
    /// <summary>
    /// Quem pode criar e disparar acoes que executam codigo no PC.
    ///
    /// Abrir programa, atalho de teclado e ativar janela dao execucao de codigo a quem os
    /// controla -- um atalho basta: Ctrl+Esc, digita "powershell", Enter. Antes, qualquer
    /// cliente com a chave mandava uma DeckAction arbitraria para /execute, ou gravava um
    /// perfil com um botao desses e depois o apertava. A chave trafega em HTTP pela LAN,
    /// entao vaza-la equivalia a entregar o PC.
    ///
    /// Requisicao HTTP entra na mesma regra: ela sai do PC com o acesso de rede dele, inclusive
    /// a servicos que so aceitam localhost.
    ///
    /// Regra: acao privilegiada so nasce ou muda pelo proprio PC (configurador em
    /// localhost). Clientes remotos (o celular) continuam apertando esses botoes -- pelo id,
    /// e o servidor le a acao do perfil salvo -- e editando os demais tipos livremente.
    /// </summary>
    public static class ActionPolicy
    {
        private static readonly HashSet<string> PrivilegedTypes =
            new(StringComparer.OrdinalIgnoreCase) { "launchapp", "launch_app", "activatewindow", "hotkey", "type_text", "http", "script" };

        private static readonly JsonSerializerOptions JsonOpts = new() { PropertyNameCaseInsensitive = true };

        /// <summary>
        /// True se a requisicao chegou pela porta dedicada da ponte USB (adb reverse em 127.0.0.1:4789).
        /// Trafego USB chega por loopback mas pertence a um dispositivo remoto pareado.
        /// </summary>
        public static bool IsUsbBridgeRequest(HttpContext? context)
        {
            if (context == null) return false;
            return context.Connection?.LocalPort == PairingInfo.UsbControlPort
                || context.Request?.Host.Port == PairingInfo.UsbControlPort;
        }

        /// <summary>Requisicao vinda da propria maquina (loopback).</summary>
        public static bool IsLocal(IPAddress? ip)
        {
            if (ip == null) return false;
            if (ip.IsIPv4MappedToIPv6) ip = ip.MapToIPv4();
            return IPAddress.IsLoopback(ip);
        }

        /// <summary>
        /// True somente para o configurador local no proprio PC.
        /// Rejeita sempre requisicoes vindas da porta USB (4789) ou autenticadas como
        /// dispositivo pareado (claim <c>device_id</c>), mesmo quando chegam em loopback.
        /// </summary>
        public static bool IsLocal(HttpContext? context)
        {
            if (context == null) return false;
            if (IsUsbBridgeRequest(context)) return false;
            if (context.User?.FindFirst("device_id") != null) return false;
            return IsLocal(context.Connection?.RemoteIpAddress);
        }

        /// <summary>A acao executa codigo no PC? Multi-acao herda dos passos.</summary>
        /// <summary>
        /// Atalho no formato da allowlist (Ctrl+C, Win+D, F5). Sequência SendKeys livre
        /// continua privilegiada e só nasce no configurador do PC.
        /// </summary>
        public static bool IsAllowlistedHotkey(DeckAction? action)
        {
            if (action == null || !string.Equals(action.Type, "hotkey", StringComparison.OrdinalIgnoreCase))
                return false;
            action.Parameters.TryGetValue("keys", out var keys);
            return KeyAllowlist.TryNormalizeAndValidate(keys, out _, out _);
        }

        public static bool IsPrivileged(DeckAction? action)
        {
            if (action == null) return false;
            if (IsAllowlistedHotkey(action)) return false;
            if (string.Equals(action.Type, "catalog_app", StringComparison.OrdinalIgnoreCase) &&
                action.Parameters.TryGetValue("appId", out var appId) && InstalledAppIds.TryParse(appId, out _)) return true;
            if (PrivilegedTypes.Contains(action.Type ?? "")) return true;
            if (!string.Equals(action.Type, "multi", StringComparison.OrdinalIgnoreCase)) return false;

            if (!action.Parameters.TryGetValue("steps", out var stepsJson) || string.IsNullOrWhiteSpace(stepsJson))
                return false;
            try
            {
                var steps = JsonSerializer.Deserialize<List<MultiStep>>(stepsJson, JsonOpts);
                return steps != null && steps.Any(s => IsPrivileged(new DeckAction
                {
                    Type = s.Type ?? "",
                    Parameters = s.Parameters ?? new Dictionary<string, string>(),
                }));
            }
            catch (JsonException)
            {
                // Nao da para saber o que tem dentro: na duvida, trata como privilegiada.
                return true;
            }
        }

        /// <summary>Mesmo tipo e mesmos parametros.</summary>
        public static bool SameAction(DeckAction? a, DeckAction? b)
        {
            if (a == null || b == null) return a == null && b == null;
            if (!string.Equals(a.Type, b.Type, StringComparison.OrdinalIgnoreCase)) return false;
            if (a.Parameters.Count != b.Parameters.Count) return false;
            foreach (var (key, value) in a.Parameters)
            {
                if (!b.Parameters.TryGetValue(key, out var other) || !string.Equals(value, other, StringComparison.Ordinal))
                    return false;
            }
            return true;
        }

        /// <summary>Tipos de botao de informacao que executam algo no PC.</summary>
        private static readonly HashSet<string> PrivilegedInfoTypes =
            new(StringComparer.OrdinalIgnoreCase) { "command", "url" };

        public static bool IsPrivilegedInfo(DeckButton button) =>
            PrivilegedInfoTypes.Contains(button.DynamicType ?? "");

        private static bool SameInfo(DeckButton a, DeckButton b) =>
            string.Equals(a.DynamicType, b.DynamicType, StringComparison.OrdinalIgnoreCase) &&
            SameAction(new DeckAction { Parameters = a.DynamicParameters ?? new() },
                       new DeckAction { Parameters = b.DynamicParameters ?? new() });

        /// <summary>
        /// Para gravacoes vindas de fora do PC: devolve o primeiro botao que cria ou altera
        /// uma acao privilegiada (comparando com o mesmo botao, pelo id, no perfil salvo),
        /// ou null se a gravacao so mexe no que e permitido. Mover, renomear, recolorir ou
        /// apagar um botao privilegiado continua liberado.
        /// </summary>
        public static DeckButton? FindRemoteViolation(DeckProfile incoming, DeckProfile? saved,
            Func<DeckAction, bool>? allowedRemote = null)
        {
            var savedById = saved?.AllButtons()
                .Where(b => !string.IsNullOrEmpty(b.Id))
                .GroupBy(b => b.Id)
                .ToDictionary(g => g.Key, g => g.First(), StringComparer.Ordinal);

            foreach (var button in incoming.AllButtons())
            {
                DeckButton? before = null;
                if (savedById != null && !string.IsNullOrEmpty(button.Id))
                    savedById.TryGetValue(button.Id, out before);
                // Toque, toque longo, toque duplo e a acao do estado ligado.
                foreach (var slot in DeckButton.ActionSlots)
                {
                    var action = button.ActionFor(slot);
                    if (!IsPrivileged(action) || allowedRemote?.Invoke(action!) == true) continue;
                    if (before == null || !SameAction(before.ActionFor(slot), action))
                        return button;
                }
                // Botoes de informacao que rodam um comando ou leem uma URL no PC.
                if (IsPrivilegedInfo(button) &&
                    (before == null || !SameInfo(before, button)))
                    return button;
            }
            return null;
        }
    }
}
