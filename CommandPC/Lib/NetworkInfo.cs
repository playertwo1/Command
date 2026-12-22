using System;
using System.Collections.Generic;
using System.Linq;
using System.Net;
using System.Net.NetworkInformation;
using System.Net.Sockets;

namespace Command.Lib
{
    public enum NetworkAdapterCategory
    {
        PhysicalLan,
        Vpn,
        Virtual,
    }

    public sealed record NetworkAdapterInfo(
        string Name,
        string Description,
        NetworkAdapterCategory Category,
        bool HasGateway,
        string MaskedIp,
        bool IsPrivate);

    public static class NetworkInfo
    {
        /// <summary>
        /// IP deste PC na interface que alcança <paramref name="remote"/>. "Conectar" um
        /// socket UDP só consulta a tabela de rotas, não envia nada. Responder o discovery com
        /// isto acerta a placa certa em PC com várias interfaces (VPN, WSL, Hyper-V), não
        /// depende de rota para a internet e acompanha troca de IP pelo DHCP.
        /// </summary>
        public static string GetLocalIpFor(IPAddress remote)
        {
            try
            {
                if (remote.IsIPv4MappedToIPv6) remote = remote.MapToIPv4();
                using var socket = new Socket(remote.AddressFamily, SocketType.Dgram, ProtocolType.Udp);
                socket.Connect(remote, 9);
                if (socket.LocalEndPoint is IPEndPoint ep && !ep.Address.Equals(IPAddress.Any))
                    return ep.Address.ToString();
            }
            catch (SocketException ex)
            {
                // sem rota para o remetente: cai no IP genérico da LAN
                Log.Debug(ex, "NetworkInfo: sem rota UDP para {Remote}; usando IP generico da LAN", remote);
            }
            return GetLanIp();
        }

        /// <summary>
        /// IP da LAN para o QR de pareamento: a interface da rota padrão; sem internet (sem
        /// rota padrão), a melhor interface ativa com IPv4 privado.
        /// </summary>
        public static string GetLanIp()
        {
            try
            {
                using var socket = new Socket(AddressFamily.InterNetwork, SocketType.Dgram, 0);
                socket.Connect("8.8.8.8", 65530);
                if (socket.LocalEndPoint is IPEndPoint ep && !ep.Address.Equals(IPAddress.Any))
                    return ep.Address.ToString();
            }
            catch (SocketException ex)
            {
                // sem rota padrão (PC offline): procura nas interfaces
                Log.Debug(ex, "NetworkInfo: sem rota padrao UDP; procurando nas interfaces");
            }
            return FindLanIpFromInterfaces() ?? "127.0.0.1";
        }

        /// <summary>
        /// Identifica se o endereço IPv4 pertence à faixa Tailscale/CGNAT (100.64.0.0/10).
        /// </summary>
        public static bool IsTailscaleIp(IPAddress? ip)
        {
            if (ip is null) return false;
            if (ip.IsIPv4MappedToIPv6) ip = ip.MapToIPv4();
            if (ip.AddressFamily != AddressFamily.InterNetwork) return false;

            var bytes = ip.GetAddressBytes();
            return bytes[0] == 100 && bytes[1] >= 64 && bytes[1] <= 127;
        }

        /// <summary>
        /// Identifica se a string representa um endereço IPv4 na faixa Tailscale/CGNAT (100.64.0.0/10).
        /// </summary>
        public static bool IsTailscaleIp(string? ipv4Address)
        {
            if (string.IsNullOrWhiteSpace(ipv4Address) ||
                !IPAddress.TryParse(ipv4Address.Trim(), out var ip))
            {
                return false;
            }

            return IsTailscaleIp(ip);
        }

        /// <summary>
        /// Retorna o endereço IPv4 Tailscale (100.64.0.0/10) de uma interface VPN ativa, se disponível.
        /// </summary>
        public static string? GetTailscaleIp()
        {
            var snapshots = new List<NetworkInterfaceAddressSnapshot>();
            try
            {
                foreach (var nic in NetworkInterface.GetAllNetworkInterfaces())
                {
                    if (nic.OperationalStatus != OperationalStatus.Up) continue;
                    if (nic.NetworkInterfaceType == NetworkInterfaceType.Loopback) continue;

                    IPInterfaceProperties props;
                    try { props = nic.GetIPProperties(); }
                    catch (NetworkInformationException ex)
                    {
                        Log.Debug(ex, $"NetworkInfo: falha ao ler propriedades IP de {nic.Name}");
                        continue;
                    }
                    catch (PlatformNotSupportedException ex)
                    {
                        Log.Debug(ex, $"NetworkInfo: propriedades IP nao suportadas em {nic.Name}");
                        continue;
                    }

                    foreach (var addr in props.UnicastAddresses)
                    {
                        if (addr.Address.AddressFamily != AddressFamily.InterNetwork) continue;
                        snapshots.Add(new NetworkInterfaceAddressSnapshot(
                            nic.Name,
                            nic.Description,
                            nic.NetworkInterfaceType,
                            nic.OperationalStatus,
                            addr.Address.ToString()));
                    }
                }
            }
            catch (NetworkInformationException ex)
            {
                Log.Debug(ex, "NetworkInfo: falha ao enumerar interfaces de rede para Tailscale");
            }
            catch (PlatformNotSupportedException ex)
            {
                Log.Debug(ex, "NetworkInfo: enumeracao de interfaces nao suportada para Tailscale");
            }

            return FindTailscaleIp(snapshots);
        }

        internal sealed record NetworkInterfaceAddressSnapshot(
            string Name,
            string Description,
            NetworkInterfaceType InterfaceType,
            OperationalStatus OperationalStatus,
            string Ipv4Address);

        internal static string? FindTailscaleIp(IEnumerable<NetworkInterfaceAddressSnapshot> interfaces)
        {
            var candidates =
                from nic in interfaces
                where nic.OperationalStatus == OperationalStatus.Up
                      && nic.InterfaceType != NetworkInterfaceType.Loopback
                      && ClassifyAdapter(nic.Name, nic.Description, nic.InterfaceType) == NetworkAdapterCategory.Vpn
                      && IsTailscaleIp(nic.Ipv4Address)
                let combined = $"{nic.Description} {nic.Name}"
                let isExplicitTailscale = combined.Contains("tailscale", StringComparison.OrdinalIgnoreCase)
                orderby isExplicitTailscale descending,
                        nic.Name ascending
                select nic.Ipv4Address.Trim();

            return candidates.FirstOrDefault();
        }

        /// <summary>
        /// Enumera interfaces IPv4 ativas classificadas como LAN fisica, VPN ou virtual,
        /// sempre com o endereco IP mascarado para exibicao segura em diagnosticos.
        /// </summary>
        public static IReadOnlyList<NetworkAdapterInfo> GetActiveAdapters()
        {
            var result = new List<NetworkAdapterInfo>();
            try
            {
                foreach (var nic in NetworkInterface.GetAllNetworkInterfaces())
                {
                    if (nic.OperationalStatus != OperationalStatus.Up) continue;
                    if (nic.NetworkInterfaceType == NetworkInterfaceType.Loopback) continue;

                    IPInterfaceProperties props;
                    try { props = nic.GetIPProperties(); }
                    catch (NetworkInformationException ex)
                    {
                        Log.Debug(ex, $"NetworkInfo: falha ao ler propriedades IP de {nic.Name}");
                        continue;
                    }
                    catch (PlatformNotSupportedException ex)
                    {
                        Log.Debug(ex, $"NetworkInfo: propriedades IP nao suportadas em {nic.Name}");
                        continue;
                    }

                    var hasGateway = props.GatewayAddresses.Count > 0;
                    var category = ClassifyAdapter(nic.Name, nic.Description, nic.NetworkInterfaceType);

                    foreach (var addr in props.UnicastAddresses)
                    {
                        if (addr.Address.AddressFamily != AddressFamily.InterNetwork) continue;
                        var ipStr = addr.Address.ToString();
                        result.Add(new NetworkAdapterInfo(
                            Name: nic.Name,
                            Description: nic.Description,
                            Category: category,
                            HasGateway: hasGateway,
                            MaskedIp: MaskIp(ipStr),
                            IsPrivate: IsPrivate(addr.Address)));
                    }
                }
            }
            catch (NetworkInformationException ex)
            {
                // Melhor esforco: nao quebra diagnosticos se a enumeracao falhar.
                Log.Debug(ex, "NetworkInfo: falha ao enumerar interfaces de rede");
            }
            catch (PlatformNotSupportedException ex)
            {
                Log.Debug(ex, "NetworkInfo: enumeracao de interfaces nao suportada");
            }

            return result
                .OrderBy(a => a.Category)
                .ThenByDescending(a => a.HasGateway)
                .ThenBy(a => a.Name, StringComparer.OrdinalIgnoreCase)
                .ToList();
        }

        public static NetworkAdapterCategory ClassifyAdapter(
            string name,
            string description,
            NetworkInterfaceType interfaceType)
        {
            var combined = $"{description} {name}".ToLowerInvariant();
            if (interfaceType == NetworkInterfaceType.Tunnel
                || combined.Contains("vpn", StringComparison.Ordinal)
                || combined.Contains("tailscale", StringComparison.Ordinal)
                || combined.Contains("wireguard", StringComparison.Ordinal)
                || combined.Contains("wintun", StringComparison.Ordinal)
                || combined.Contains("zerotier", StringComparison.Ordinal)
                || combined.Contains("hamachi", StringComparison.Ordinal)
                || combined.Contains("radmin", StringComparison.Ordinal)
                || combined.Contains("tap-", StringComparison.Ordinal)
                || combined.Contains("openvpn", StringComparison.Ordinal))
            {
                return NetworkAdapterCategory.Vpn;
            }

            if (combined.Contains("virtual", StringComparison.Ordinal)
                || combined.Contains("hyper-v", StringComparison.Ordinal)
                || combined.Contains("vethernet", StringComparison.Ordinal)
                || combined.Contains("vmware", StringComparison.Ordinal)
                || combined.Contains("virtualbox", StringComparison.Ordinal)
                || combined.Contains("wsl", StringComparison.Ordinal)
                || combined.Contains("docker", StringComparison.Ordinal)
                || combined.Contains("loopback", StringComparison.Ordinal))
            {
                return NetworkAdapterCategory.Virtual;
            }

            return NetworkAdapterCategory.PhysicalLan;
        }

        public static string MaskIp(string? ip)
        {
            if (string.IsNullOrWhiteSpace(ip)) return "N/A";
            var parts = ip.Trim().Split('.');
            if (parts.Length == 4)
                return $"{parts[0]}.{parts[1]}.*.***";
            return "***.***.***.***";
        }

        private static string? FindLanIpFromInterfaces()
        {
            var candidates =
                from nic in NetworkInterface.GetAllNetworkInterfaces()
                where nic.OperationalStatus == OperationalStatus.Up
                      && nic.NetworkInterfaceType is not (NetworkInterfaceType.Loopback or NetworkInterfaceType.Tunnel)
                let props = nic.GetIPProperties()
                from addr in props.UnicastAddresses
                where addr.Address.AddressFamily == AddressFamily.InterNetwork && IsPrivate(addr.Address)
                orderby IsVirtual(nic) ascending,                      // placa física primeiro
                        props.GatewayAddresses.Count > 0 descending    // depois a que tem gateway
                select addr.Address.ToString();
            return candidates.FirstOrDefault();
        }

        private static bool IsVirtual(NetworkInterface nic) =>
            ClassifyAdapter(nic.Name, nic.Description, nic.NetworkInterfaceType) != NetworkAdapterCategory.PhysicalLan;

        private static bool IsPrivate(IPAddress ip)
        {
            var b = ip.GetAddressBytes();
            return b[0] == 10
                || (b[0] == 172 && b[1] >= 16 && b[1] <= 31)
                || (b[0] == 192 && b[1] == 168);
        }
    }
}
