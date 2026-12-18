using System;
using System.Collections.Generic;
using System.Diagnostics;
using System.Linq;
using Command.Lib.Mdns;

namespace Command.Lib
{
    public sealed record FirewallRuleStatus(string Name, string Protocol, int Port, bool Present);

    /// <summary>
    /// Regras de entrada no Firewall do Windows para a API (TCP) e o discovery (UDP / mDNS).
    ///
    /// Sem elas o aviso do Windows aparece no primeiro uso e, se o usuario fechar ou a rede
    /// estiver marcada como Publica, o celular recebe timeout -- a causa mais comum de "nao
    /// conecta". As regras valem so para a sub-rede local (remoteip=localsubnet), em qualquer
    /// perfil de rede: redes de casa marcadas como Publica continuam funcionando, sem abrir
    /// as portas para fora da LAN.
    /// </summary>
    public static class FirewallSetup
    {
        public const int DiscoveryPort = 7573;
        public const int MdnsPort = MdnsDiscoveryServer.MdnsPort;

        internal static string TcpRule => $"Command (TCP {PairingInfo.Port})";
        internal static string HttpsRule => $"Command control (TCP {PairingInfo.ControlPort})";
        internal static string UdpRule => $"Command discovery (UDP {DiscoveryPort})";
        internal static string MdnsRule => $"Command mDNS (UDP {MdnsPort})";

        /// <summary>Todas as 4 regras ja existem? Consultar nao exige administrador.</summary>
        public static bool RulesExist() => GetRuleStatuses().All(r => r.Present);

        /// <summary>Verifica individualmente cada uma das 4 regras exigidas (nao exige administrador).</summary>
        public static IReadOnlyList<FirewallRuleStatus> GetRuleStatuses(Func<string, bool>? ruleExistsOverride = null)
        {
            var check = ruleExistsOverride ?? RuleExists;
            return new[]
            {
                new FirewallRuleStatus(TcpRule, "TCP", PairingInfo.Port, check(TcpRule)),
                new FirewallRuleStatus(HttpsRule, "TCP", PairingInfo.ControlPort, check(HttpsRule)),
                new FirewallRuleStatus(UdpRule, "UDP", DiscoveryPort, check(UdpRule)),
                new FirewallRuleStatus(MdnsRule, "UDP", MdnsPort, check(MdnsRule)),
            };
        }

        private static bool RuleExists(string name)
        {
            try
            {
                using var p = Process.Start(new ProcessStartInfo("netsh",
                    $"advfirewall firewall show rule name=\"{name}\"")
                {
                    CreateNoWindow = true,
                    UseShellExecute = false,
                    RedirectStandardOutput = true,
                });
                if (p == null) return false;
                p.StandardOutput.ReadToEnd();
                p.WaitForExit(5000);
                return p.ExitCode == 0;
            }
#pragma warning disable CA1031 // Best-effort netsh firewall rule probe
            catch (Exception ex)
            {
                Log.Debug(ex, "Firewall: falha ao verificar regra {RuleName}", name);
                return false;
            }
#pragma warning restore CA1031
        }

        internal static string BuildAddCommands() =>
            string.Join(" & ",
                Delete(TcpRule), Delete(HttpsRule), Delete(UdpRule), Delete(MdnsRule),
                Add(TcpRule, "TCP", PairingInfo.Port),
                Add(HttpsRule, "TCP", PairingInfo.ControlPort),
                Add(UdpRule, "UDP", DiscoveryPort),
                Add(MdnsRule, "UDP", MdnsPort));

        internal static string BuildRemoveCommands() =>
            string.Join(" & ", Delete(TcpRule), Delete(HttpsRule), Delete(UdpRule), Delete(MdnsRule));

        /// <summary>
        /// Cria (ou recria) as regras. Pede elevacao (UAC); devolve false se o usuario
        /// recusar ou algo falhar.
        /// </summary>
        public static bool AddRules() => RunElevated(BuildAddCommands());

        /// <summary>Remove as regras (desinstalacao). Tambem pede elevacao.</summary>
        public static bool RemoveRules() => RunElevated(BuildRemoveCommands());

        private static string Delete(string name) =>
            $"netsh advfirewall firewall delete rule name=\"{name}\" >nul 2>&1";

        private static string Add(string name, string protocol, int port) =>
            $"netsh advfirewall firewall add rule name=\"{name}\" dir=in action=allow " +
            $"protocol={protocol} localport={port} remoteip=localsubnet profile=any";

        private static bool RunElevated(string commands)
        {
            try
            {
                using var p = Process.Start(new ProcessStartInfo("cmd.exe", $"/c {commands}")
                {
                    UseShellExecute = true,
                    Verb = "runas",
                    WindowStyle = ProcessWindowStyle.Hidden,
                });
                if (p == null) return false;
                p.WaitForExit(30000);
                return RulesExistAfter(commands);
            }
#pragma warning disable CA1031 // Elevated firewall command boundary handles UAC cancellation and process failures
            catch (Exception ex)
            {
                // ERROR_CANCELLED (1223): o usuario recusou o UAC.
                Log.Info($"Firewall: elevacao recusada ou falhou ({ex.Message})");
                return false;
            }
#pragma warning restore CA1031
        }

        private static bool RulesExistAfter(string commands) =>
            commands.Contains(" add rule", StringComparison.Ordinal)
                ? RulesExist()
                : GetRuleStatuses().All(r => !r.Present);
    }
}
