using System;
using System.Collections.Generic;
using System.Linq;
using System.Net;
using System.Net.NetworkInformation;
using System.Net.Sockets;
using System.Text;
using System.Threading;
using System.Threading.Tasks;
using Command.Lib;
using Command.Lib.Mdns;

namespace Command.Services
{
    public enum DiagnosticCheckStatus
    {
        Pass,
        Warning,
        Fail,
    }

    public sealed record NetworkDiagnosticCheck(
        string Id,
        string Title,
        string Status,
        string Summary,
        string? Remediation = null);

    public sealed record ListenerDiagnosticStatus(
        string Id,
        string Protocol,
        int Port,
        bool Listening,
        string Detail);

    public sealed record AdapterDiagnosticItem(
        string Name,
        string Category,
        bool HasGateway,
        string MaskedIp,
        bool IsPrivate);

    public sealed record FirewallDiagnosticSummary(
        bool AllRulesPresent,
        IReadOnlyList<FirewallRuleStatus> Rules);

    public sealed record NetworkDiagnosticsReport(
        DateTime GeneratedAtUtc,
        string HostName,
        string OverallStatus,
        IReadOnlyList<ListenerDiagnosticStatus> Listeners,
        IReadOnlyList<AdapterDiagnosticItem> Adapters,
        FirewallDiagnosticSummary Firewall,
        IReadOnlyList<NetworkDiagnosticCheck> Checks);

    public interface INetworkDiagnosticsService
    {
        Task<NetworkDiagnosticsReport> RunAsync(CancellationToken cancellationToken = default);
        string FormatSanitizedSupportSummary(NetworkDiagnosticsReport report);
    }

    /// <summary>
    /// Executa diagnosticos locais da Bridge (listeners HTTP/HTTPS/mDNS, adaptadores ativos
    /// e regras do Firewall do Windows) sem exigir privilegios de administrador.
    /// </summary>
    public sealed class NetworkDiagnosticsService : INetworkDiagnosticsService
    {
        private static readonly TimeSpan CheckTimeout = TimeSpan.FromSeconds(4);

        private readonly Func<int, CancellationToken, Task<bool>> _tcpListenerCheck;
        private readonly Func<(bool Bound, string? Error)> _mdnsStatusProvider;
        private readonly Func<IReadOnlyList<NetworkAdapterInfo>> _adaptersProvider;
        private readonly Func<IReadOnlyList<FirewallRuleStatus>> _firewallRulesProvider;
        private readonly IServerLogDiagnosticsService _serverLogDiagnostics;

        public NetworkDiagnosticsService(IServerLogDiagnosticsService? serverLogDiagnostics = null)
            : this(
                CheckTcpPortListeningAsync,
                GetDefaultMdnsStatus,
                NetworkInfo.GetActiveAdapters,
                () => FirewallSetup.GetRuleStatuses(),
                serverLogDiagnostics)
        {
        }

        internal NetworkDiagnosticsService(
            Func<int, CancellationToken, Task<bool>> tcpListenerCheck,
            Func<(bool Bound, string? Error)> mdnsStatusProvider,
            Func<IReadOnlyList<NetworkAdapterInfo>> adaptersProvider,
            Func<IReadOnlyList<FirewallRuleStatus>> firewallRulesProvider,
            IServerLogDiagnosticsService? serverLogDiagnostics = null)
        {
            _tcpListenerCheck = tcpListenerCheck;
            _mdnsStatusProvider = mdnsStatusProvider;
            _adaptersProvider = adaptersProvider;
            _firewallRulesProvider = firewallRulesProvider;
            _serverLogDiagnostics = serverLogDiagnostics ?? new ServerLogDiagnosticsService();
        }

        public async Task<NetworkDiagnosticsReport> RunAsync(CancellationToken cancellationToken = default)
        {
            using var timeoutCts = CancellationTokenSource.CreateLinkedTokenSource(cancellationToken);
            timeoutCts.CancelAfter(CheckTimeout);
            var ct = timeoutCts.Token;

            var httpListening = await SafeCheckAsync(() => _tcpListenerCheck(PairingInfo.Port, ct));
            var httpsListening = await SafeCheckAsync(() => _tcpListenerCheck(PairingInfo.ControlPort, ct));
            var (mdnsBound, mdnsError) = _mdnsStatusProvider();

            var listeners = new List<ListenerDiagnosticStatus>
            {
                new(
                    "http",
                    "TCP",
                    PairingInfo.Port,
                    httpListening,
                    httpListening
                        ? L.Ui("Escutando na porta {port}", ("port", PairingInfo.Port))
                        : L.Ui("Porta {port} não está respondendo localmente", ("port", PairingInfo.Port))),
                new(
                    "https",
                    "TCP",
                    PairingInfo.ControlPort,
                    httpsListening,
                    httpsListening
                        ? L.Ui("Escutando na porta {port}", ("port", PairingInfo.ControlPort))
                        : L.Ui("Porta {port} não está respondendo localmente", ("port", PairingInfo.ControlPort))),
                new(
                    "mdns",
                    "UDP",
                    MdnsDiscoveryServer.MdnsPort,
                    mdnsBound,
                    mdnsBound
                        ? L.Ui("mDNS ativo na porta UDP {port}", ("port", MdnsDiscoveryServer.MdnsPort))
                        : string.IsNullOrWhiteSpace(mdnsError)
                            ? L.Ui("mDNS não vinculado na porta UDP {port}", ("port", MdnsDiscoveryServer.MdnsPort))
                            : L.Ui("mDNS indisponível na porta UDP {port}: {error}", ("port", MdnsDiscoveryServer.MdnsPort), ("error", mdnsError))),
            };

            var rawAdapters = _adaptersProvider();
            var adapters = rawAdapters
                .Select(a => new AdapterDiagnosticItem(
                    Name: a.Name,
                    Category: CategoryToWire(a.Category),
                    HasGateway: a.HasGateway,
                    MaskedIp: a.MaskedIp,
                    IsPrivate: a.IsPrivate))
                .ToList();

            var firewallRules = await Task.Run(() => _firewallRulesProvider(), ct);
            var firewall = new FirewallDiagnosticSummary(
                AllRulesPresent: firewallRules.All(r => r.Present),
                Rules: firewallRules);

            var checks = BuildChecks(httpListening, httpsListening, mdnsBound, mdnsError, rawAdapters, firewall);
            var overall = ComputeOverallStatus(checks);

            return new NetworkDiagnosticsReport(
                GeneratedAtUtc: DateTime.UtcNow,
                HostName: Environment.MachineName,
                OverallStatus: overall,
                Listeners: listeners,
                Adapters: adapters,
                Firewall: firewall,
                Checks: checks);
        }

        public string FormatSanitizedSupportSummary(NetworkDiagnosticsReport report)
        {
            var sb = new StringBufferBuilder();
            sb.AppendLine("Command Bridge — Network Diagnostics (Sanitized)");
            sb.AppendLine($"GeneratedAtUtc: {report.GeneratedAtUtc:O}");
            sb.AppendLine($"Host: {report.HostName}");
            sb.AppendLine($"Overall: {report.OverallStatus.ToUpperInvariant()}");
            sb.AppendLine();

            sb.AppendLine("Listeners:");
            foreach (var l in report.Listeners)
                sb.AppendLine($"- [{(l.Listening ? "PASS" : "FAIL")}] {l.Protocol} {l.Port} ({l.Id}): {l.Detail}");

            sb.AppendLine();
            sb.AppendLine("Adapters:");
            if (report.Adapters.Count == 0)
            {
                sb.AppendLine("- (none detected)");
            }
            else
            {
                foreach (var a in report.Adapters)
                    sb.AppendLine($"- {a.Name} [{a.Category}] ip={a.MaskedIp} gateway={(a.HasGateway ? "yes" : "no")}");
            }

            sb.AppendLine();
            sb.AppendLine($"Firewall (allPresent={report.Firewall.AllRulesPresent}):");
            foreach (var r in report.Firewall.Rules)
                sb.AppendLine($"- [{(r.Present ? "PASS" : "MISSING")}] {r.Name} ({r.Protocol} {r.Port})");

            sb.AppendLine();
            sb.AppendLine("Checks:");
            foreach (var c in report.Checks)
            {
                sb.AppendLine($"- [{c.Status.ToUpperInvariant()}] {c.Title}: {c.Summary}");
                if (!string.IsNullOrWhiteSpace(c.Remediation))
                    sb.AppendLine($"  Fix: {c.Remediation}");
            }

            sb.AppendLine();
            sb.AppendLine("Recent Server Logs (Sanitized):");
            sb.AppendLine(_serverLogDiagnostics.FormatSanitizedSupportLogTail());

            return sb.ToString();
        }

        private static List<NetworkDiagnosticCheck> BuildChecks(
            bool httpListening,
            bool httpsListening,
            bool mdnsBound,
            string? mdnsError,
            IReadOnlyList<NetworkAdapterInfo> adapters,
            FirewallDiagnosticSummary firewall)
        {
            var checks = new List<NetworkDiagnosticCheck>
            {
                new(
                    Id: "http_listener",
                    Title: L.Ui("Servidor HTTP (TCP {port})", ("port", PairingInfo.Port)),
                    Status: httpListening ? "pass" : "fail",
                    Summary: httpListening
                        ? L.Ui("Escutando na porta {port}.", ("port", PairingInfo.Port))
                        : L.Ui("A porta HTTP {port} não está acessível localmente.", ("port", PairingInfo.Port)),
                    Remediation: httpListening
                        ? null
                        : L.Ui("Reinicie o Command Bridge e verifique se outro aplicativo não está usando a porta {port}.", ("port", PairingInfo.Port))),
                new(
                    Id: "https_listener",
                    Title: L.Ui("Controle HTTPS (TCP {port})", ("port", PairingInfo.ControlPort)),
                    Status: httpsListening ? "pass" : "fail",
                    Summary: httpsListening
                        ? L.Ui("Escutando na porta {port}.", ("port", PairingInfo.ControlPort))
                        : L.Ui("A porta HTTPS {port} não está acessível localmente.", ("port", PairingInfo.ControlPort)),
                    Remediation: httpsListening
                        ? null
                        : L.Ui("Reinicie o Command Bridge e verifique o certificado local e a porta {port}.", ("port", PairingInfo.ControlPort))),
                new(
                    Id: "mdns_listener",
                    Title: L.Ui("Descoberta mDNS (UDP {port})", ("port", MdnsDiscoveryServer.MdnsPort)),
                    Status: mdnsBound ? "pass" : "warning",
                    Summary: mdnsBound
                        ? L.Ui("Serviço mDNS vinculado na porta UDP {port}.", ("port", MdnsDiscoveryServer.MdnsPort))
                        : string.IsNullOrWhiteSpace(mdnsError)
                            ? L.Ui("mDNS não vinculado na porta UDP {port}. A descoberta automática pode falhar.", ("port", MdnsDiscoveryServer.MdnsPort))
                            : L.Ui("mDNS não vinculado na porta UDP {port}: {error}", ("port", MdnsDiscoveryServer.MdnsPort), ("error", mdnsError)),
                    Remediation: mdnsBound
                        ? null
                        : L.Ui("Verifique se outro serviço ocupa a porta UDP 5353 ou conecte usando o QR Code / IP manual.")),
            };

            var physicalCount = adapters.Count(a => a.Category == NetworkAdapterCategory.PhysicalLan && a.IsPrivate);
            var vpnCount = adapters.Count(a => a.Category == NetworkAdapterCategory.Vpn);
            var virtualCount = adapters.Count(a => a.Category == NetworkAdapterCategory.Virtual);

            if (physicalCount > 0 && vpnCount == 0)
            {
                checks.Add(new NetworkDiagnosticCheck(
                    Id: "adapters",
                    Title: L.Ui("Adaptadores de rede"),
                    Status: "pass",
                    Summary: L.Ui("{physical} adaptador(es) de LAN física ativo(s) ({virtual} virtual(is)).",
                        ("physical", physicalCount), ("virtual", virtualCount))));
            }
            else if (physicalCount > 0 && vpnCount > 0)
            {
                checks.Add(new NetworkDiagnosticCheck(
                    Id: "adapters",
                    Title: L.Ui("Adaptadores de rede"),
                    Status: "warning",
                    Summary: L.Ui("{physical} LAN física e {vpn} VPN ativa(s). VPNs podem alterar a rota local.",
                        ("physical", physicalCount), ("vpn", vpnCount)),
                    Remediation: L.Ui("Se o celular não encontrar o PC na LAN, verifique a sub-rede ou pause a VPN temporariamente.")));
            }
            else if (vpnCount > 0 || virtualCount > 0)
            {
                checks.Add(new NetworkDiagnosticCheck(
                    Id: "adapters",
                    Title: L.Ui("Adaptadores de rede"),
                    Status: "warning",
                    Summary: L.Ui("Nenhuma LAN física privada detectada (apenas {vpn} VPN / {virtual} virtual).",
                        ("vpn", vpnCount), ("virtual", virtualCount)),
                    Remediation: L.Ui("Conecte o PC ao Wi-Fi ou cabo Ethernet na mesma rede do celular.")));
            }
            else
            {
                checks.Add(new NetworkDiagnosticCheck(
                    Id: "adapters",
                    Title: L.Ui("Adaptadores de rede"),
                    Status: "fail",
                    Summary: L.Ui("Nenhum adaptador de rede IPv4 ativo encontrado."),
                    Remediation: L.Ui("Verifique a conexão de rede (Wi-Fi ou Ethernet) do computador.")));
            }

            if (firewall.AllRulesPresent)
            {
                checks.Add(new NetworkDiagnosticCheck(
                    Id: "firewall",
                    Title: L.Ui("Regras do Firewall do Windows"),
                    Status: "pass",
                    Summary: L.Ui("Todas as 4 regras de entrada estão presentes (TCP 4787, TCP 4788, UDP 7573 e UDP 5353).")));
            }
            else
            {
                var missing = string.Join(", ", firewall.Rules.Where(r => !r.Present).Select(r => $"{r.Protocol} {r.Port}"));
                checks.Add(new NetworkDiagnosticCheck(
                    Id: "firewall",
                    Title: L.Ui("Regras do Firewall do Windows"),
                    Status: "fail",
                    Summary: L.Ui("Regras ausentes no Firewall: {ports}.", ("ports", missing)),
                    Remediation: L.Ui("Clique em \"Corrigir regras do firewall\" para liberar todas as portas na rede local.")));
            }

            return checks;
        }

        private static string ComputeOverallStatus(IReadOnlyList<NetworkDiagnosticCheck> checks)
        {
            if (checks.Any(c => c.Status == "fail")) return "fail";
            if (checks.Any(c => c.Status == "warning")) return "warning";
            return "pass";
        }

        private static string CategoryToWire(NetworkAdapterCategory category) => category switch
        {
            NetworkAdapterCategory.PhysicalLan => "physical_lan",
            NetworkAdapterCategory.Vpn => "vpn",
            _ => "virtual",
        };

        private static (bool Bound, string? Error) GetDefaultMdnsStatus()
        {
            if (MdnsDiscoveryServer.IsCurrentlyBound)
                return (true, null);

            try
            {
                var udpListeners = IPGlobalProperties.GetIPGlobalProperties().GetActiveUdpListeners();
                if (udpListeners.Any(ep => ep.Port == MdnsDiscoveryServer.MdnsPort))
                    return (true, null);
            }
            catch (NetworkInformationException ex)
            {
                // Ignora se o SO restringir enumeracao de listeners UDP.
                Log.Debug(ex, "NetworkDiagnostics: falha ao enumerar listeners UDP");
            }
            catch (PlatformNotSupportedException ex)
            {
                Log.Debug(ex, "NetworkDiagnostics: enumeracao de listeners UDP nao suportada");
            }

            return (false, MdnsDiscoveryServer.LastBindError);
        }

        private static async Task<bool> CheckTcpPortListeningAsync(int port, CancellationToken ct)
        {
            try
            {
                var tcpListeners = IPGlobalProperties.GetIPGlobalProperties().GetActiveTcpListeners();
                if (tcpListeners.Any(ep => ep.Port == port))
                    return true;
            }
            catch (NetworkInformationException ex)
            {
                // Fallback para tentativa de conexao loopback abaixo.
                Log.Debug(ex, $"NetworkDiagnostics: falha ao enumerar listeners TCP para porta {port}");
            }
            catch (PlatformNotSupportedException ex)
            {
                Log.Debug(ex, $"NetworkDiagnostics: enumeracao de listeners TCP nao suportada para porta {port}");
            }

            try
            {
                using var client = new TcpClient();
                using var probeCts = CancellationTokenSource.CreateLinkedTokenSource(ct);
                probeCts.CancelAfter(TimeSpan.FromMilliseconds(1500));
                await client.ConnectAsync(IPAddress.Loopback, port, probeCts.Token);
                return client.Connected;
            }
            catch (SocketException ex)
            {
                Log.Debug(ex, $"NetworkDiagnostics: falha no probe TCP loopback porta {port}");
                return false;
            }
            catch (OperationCanceledException)
            {
                return false;
            }
            catch (ObjectDisposedException)
            {
                return false;
            }
        }

        private static async Task<bool> SafeCheckAsync(Func<Task<bool>> probe)
        {
            try { return await probe(); }
#pragma warning disable CA1031 // Diagnostic probe boundary
            catch (Exception ex)
            {
                Log.Debug(ex, "NetworkDiagnostics: falha ao executar probe de diagnostico");
                return false;
            }
#pragma warning restore CA1031
        }

        private sealed class StringBufferBuilder
        {
            private readonly StringBuilder _sb = new();
            public void AppendLine(string line = "") => _sb.AppendLine(line);
            public override string ToString() => _sb.ToString().TrimEnd();
        }
    }
}
