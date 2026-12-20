using System;
using System.Collections.Generic;
using System.Globalization;
using System.Linq;
using System.Net;
using System.Net.NetworkInformation;
using System.Net.Sockets;
using Command.Lib;
using Command.Models;
using Microsoft.Extensions.Logging;

namespace Command.Services
{
    public sealed record WakeInterfaceSnapshot(
        string Name,
        string Description,
        NetworkInterfaceType InterfaceType,
        OperationalStatus OperationalStatus,
        byte[] PhysicalAddressBytes,
        string? Ipv4Address,
        string? SubnetMask);

    public class WakeOnLanDiscoveryService
    {
        private readonly Func<IEnumerable<WakeInterfaceSnapshot>>? _networkInterfaceProvider;
        private readonly ILogger? _logger;

        private static readonly string[] VpnOrTailscaleHints =
        {
            "tailscale", "wireguard", "zerotier", "wintun", "tap-windows", "openvpn", "vpn"
        };

        private static readonly string[] VirtualAdapterHints =
        {
            "hyper-v", "vethernet", "virtualbox", "vmware", "wsl", "docker", "bluetooth", "loopback", "teredo", "isatap"
        };

        public WakeOnLanDiscoveryService(
            Func<IEnumerable<WakeInterfaceSnapshot>>? networkInterfaceProvider = null,
            ILogger? logger = null)
        {
            _networkInterfaceProvider = networkInterfaceProvider;
            _logger = logger;
        }

        public string FormatMacAddress(byte[]? physicalBytes)
        {
            if (physicalBytes == null || physicalBytes.Length == 0)
            {
                return string.Empty;
            }

            return string.Join(":", physicalBytes.Select(b => b.ToString("X2")));
        }

        public bool IsValidMacAddress(string? macAddress)
        {
            return !string.IsNullOrEmpty(NormalizeMacAddress(macAddress));
        }

        public string NormalizeMacAddress(string? macAddress)
        {
            if (string.IsNullOrWhiteSpace(macAddress))
            {
                return string.Empty;
            }

            var trimmed = macAddress.Trim();
            char separator;
            if (trimmed.Contains(':'))
            {
                separator = ':';
            }
            else if (trimmed.Contains('-'))
            {
                separator = '-';
            }
            else
            {
                return string.Empty;
            }

            var parts = trimmed.Split(separator);
            if (parts.Length != 6)
            {
                return string.Empty;
            }

            var bytes = new byte[6];
            for (int i = 0; i < 6; i++)
            {
                if (parts[i].Length is < 1 or > 2 ||
                    !byte.TryParse(parts[i], NumberStyles.HexNumber, CultureInfo.InvariantCulture, out bytes[i]))
                {
                    return string.Empty;
                }
            }

            // Rejeita MAC zerado (00:00:00:00:00:00) e broadcast (FF:FF:FF:FF:FF:FF)
            if (bytes.All(b => b == 0x00) || bytes.All(b => b == 0xFF))
            {
                return string.Empty;
            }

            return FormatMacAddress(bytes);
        }

        public static string CalculateBroadcastIp(string? ipv4Address, string? subnetMask)
        {
            if (string.IsNullOrWhiteSpace(ipv4Address) ||
                string.IsNullOrWhiteSpace(subnetMask) ||
                !IPAddress.TryParse(ipv4Address, out var ip) ||
                !IPAddress.TryParse(subnetMask, out var mask) ||
                ip.AddressFamily != AddressFamily.InterNetwork ||
                mask.AddressFamily != AddressFamily.InterNetwork)
            {
                return "255.255.255.255";
            }

            var ipBytes = ip.GetAddressBytes();
            var maskBytes = mask.GetAddressBytes();
            var broadcastBytes = new byte[4];
            for (int i = 0; i < 4; i++)
            {
                broadcastBytes[i] = (byte)(ipBytes[i] | ~maskBytes[i]);
            }

            return new IPAddress(broadcastBytes).ToString();
        }

        public static bool IsTailscaleOrCgnatIp(string? ipv4Address)
        {
            if (string.IsNullOrWhiteSpace(ipv4Address) ||
                !IPAddress.TryParse(ipv4Address, out var ip) ||
                ip.AddressFamily != AddressFamily.InterNetwork)
            {
                return false;
            }

            var bytes = ip.GetAddressBytes();
            // 100.64.0.0/10 (Tailscale / CGNAT)
            return bytes[0] == 100 && bytes[1] >= 64 && bytes[1] <= 127;
        }

        private static bool ContainsAnyHint(string text, string[] hints)
        {
            if (string.IsNullOrWhiteSpace(text))
            {
                return false;
            }

            foreach (var hint in hints)
            {
                if (text.Contains(hint, StringComparison.OrdinalIgnoreCase))
                {
                    return true;
                }
            }

            return false;
        }

        private static IEnumerable<WakeInterfaceSnapshot> ReadSystemNetworkInterfaces()
        {
            var result = new List<WakeInterfaceSnapshot>();
            foreach (var nic in NetworkInterface.GetAllNetworkInterfaces())
            {
                string? ipv4 = null;
                string? subnetMask = null;
                try
                {
                    var unicast = nic.GetIPProperties().UnicastAddresses.FirstOrDefault(u =>
                        u.Address.AddressFamily == AddressFamily.InterNetwork &&
                        !u.Address.ToString().StartsWith("127.", StringComparison.Ordinal));
                    if (unicast != null)
                    {
                        ipv4 = unicast.Address.ToString();
                        subnetMask = unicast.IPv4Mask?.ToString();
                    }
                }
#pragma warning disable CA1031 // Best-effort per-interface IP inspection
                catch (Exception ex)
                {
                    Lib.Log.Debug(ex, "Power: falha ao ler IP da interface {Interface}", nic.Name);
                }
#pragma warning restore CA1031

                byte[] macBytes;
                try
                {
                    macBytes = nic.GetPhysicalAddress().GetAddressBytes();
                }
#pragma warning disable CA1031 // Best-effort per-interface MAC inspection
                catch (Exception ex)
                {
                    Lib.Log.Debug(ex, "Power: falha ao ler MAC da interface {Interface}", nic.Name);
                    macBytes = Array.Empty<byte>();
                }
#pragma warning restore CA1031

                result.Add(new WakeInterfaceSnapshot(
                    Name: nic.Name ?? string.Empty,
                    Description: nic.Description ?? string.Empty,
                    InterfaceType: nic.NetworkInterfaceType,
                    OperationalStatus: nic.OperationalStatus,
                    PhysicalAddressBytes: macBytes,
                    Ipv4Address: ipv4,
                    SubnetMask: subnetMask));
            }

            return result;
        }

        private static List<string> BuildDefaultDiagnosticSteps(bool isEthernet, bool isTailscaleOrVpn, bool hasValidMac)
        {
            var steps = new List<string>();
            if (!hasValidMac)
            {
                steps.Add("Conecte o PC à rede local (de preferência via cabo Ethernet) para detectar um endereço MAC válido.");
            }
            if (isTailscaleOrVpn)
            {
                steps.Add("Tailscale/VPN não transporta broadcast Wake-on-LAN do segmento local. Use o celular na mesma LAN conhecida do PC.");
            }
            if (!isEthernet)
            {
                steps.Add("Confira se o PC está conectado via cabo Ethernet. Wake-on-LAN por Wi-Fi depende do hardware e nem sempre é suportado.");
            }

            steps.Add("Na BIOS/UEFI do PC, confira se Wake-on-LAN / PME está habilitado (e se modos como ErP não bloqueiam energia da placa de rede).");
            steps.Add("No Windows (Gerenciador de Dispositivos > Adaptador de Rede > Gerenciamento de Energia), confira se o Magic Packet pode acordar o computador.");
            steps.Add("Teste primeiro com o PC em repouso (S3) conectado à tomada; despertar de hibernação, desligado ou notebook na bateria depende do hardware.");
            return steps;
        }

        public NetworkWakeInfoDto GetWakeInfo()
        {
            string hostName = Environment.MachineName;
            var candidates = new List<WakeNetworkInterfaceDto>();
            string fallbackIp = string.Empty;
            bool sawTailscaleOrVpn = false;

            try
            {
                var interfaces = (_networkInterfaceProvider?.Invoke() ?? ReadSystemNetworkInterfaces()).ToList();

                foreach (var nic in interfaces)
                {
                    if (nic.OperationalStatus != OperationalStatus.Up ||
                        nic.InterfaceType == NetworkInterfaceType.Loopback)
                    {
                        continue;
                    }

                    string localIp = nic.Ipv4Address ?? string.Empty;
                    if (string.IsNullOrWhiteSpace(fallbackIp) && !string.IsNullOrWhiteSpace(localIp) && !localIp.StartsWith("127.", StringComparison.Ordinal))
                    {
                        fallbackIp = localIp;
                    }

                    string combinedName = $"{nic.Name} {nic.Description}";
                    bool isVpnOrTailscale = IsTailscaleOrCgnatIp(localIp) ||
                                            nic.InterfaceType == NetworkInterfaceType.Tunnel ||
                                            ContainsAnyHint(combinedName, VpnOrTailscaleHints);
                    bool isVirtual = isVpnOrTailscale || ContainsAnyHint(combinedName, VirtualAdapterHints);

                    if (isVpnOrTailscale)
                    {
                        sawTailscaleOrVpn = true;
                    }

                    string formattedMac = nic.PhysicalAddressBytes.Length == 6
                        ? NormalizeMacAddress(FormatMacAddress(nic.PhysicalAddressBytes))
                        : string.Empty;

                    if (string.IsNullOrWhiteSpace(formattedMac))
                    {
                        continue;
                    }

                    bool isEthernet = !isVirtual && nic.InterfaceType == NetworkInterfaceType.Ethernet;
                    bool isWifi = !isVirtual && nic.InterfaceType == NetworkInterfaceType.Wireless80211;
                    string typeLabel = isVirtual
                        ? "virtual"
                        : isEthernet
                            ? "ethernet"
                            : isWifi
                                ? "wifi"
                                : "unknown";

                    string broadcastIp = isVpnOrTailscale
                        ? "255.255.255.255"
                        : CalculateBroadcastIp(localIp, nic.SubnetMask);

                    string? warning = null;
                    if (isVpnOrTailscale)
                    {
                        warning = "Interface VPN/Tailscale não transporta broadcast Wake-on-LAN da rede local.";
                    }
                    else if (isVirtual)
                    {
                        warning = "Adaptador virtual não desperta o hardware físico.";
                    }
                    else if (isWifi)
                    {
                        warning = "Interface Wi-Fi: Wake-on-LAN sem fio depende do hardware e driver, sem garantia de despertar.";
                    }
                    else if (string.IsNullOrWhiteSpace(localIp))
                    {
                        warning = "Interface sem IPv4 local ativo no momento.";
                    }

                    candidates.Add(new WakeNetworkInterfaceDto
                    {
                        Name = nic.Name,
                        Description = nic.Description,
                        InterfaceType = typeLabel,
                        MacAddress = formattedMac,
                        LocalIp = localIp,
                        SubnetMask = nic.SubnetMask ?? string.Empty,
                        BroadcastIp = broadcastIp,
                        IsEthernet = isEthernet,
                        IsTailscaleOrVpn = isVpnOrTailscale,
                        Recommended = isEthernet && !string.IsNullOrWhiteSpace(localIp),
                        Warning = warning
                    });
                }
            }
#pragma warning disable CA1031 // Best-effort WoL network interface inspection
            catch (Exception ex)
            {
                _logger?.LogWarning(ex, "Erro ao inspecionar interfaces de rede para Wake-on-LAN");
            }
#pragma warning restore CA1031

            // Prioridade: Ethernet com IPv4 > Ethernet sem IP > Wi-Fi com IPv4 > Wi-Fi sem IP > Outra física
            var orderedCandidates = candidates
                .OrderByDescending(c => c.IsEthernet && !string.IsNullOrWhiteSpace(c.LocalIp))
                .ThenByDescending(c => c.IsEthernet)
                .ThenByDescending(c => c.InterfaceType == "wifi" && !string.IsNullOrWhiteSpace(c.LocalIp))
                .ThenByDescending(c => c.InterfaceType == "wifi")
                .ThenBy(c => c.IsTailscaleOrVpn || c.InterfaceType == "virtual")
                .ToList();

            var selected = orderedCandidates.FirstOrDefault(c => !c.IsTailscaleOrVpn && c.InterfaceType != "virtual");
            if (selected == null && orderedCandidates.Count > 0)
            {
                selected = orderedCandidates[0];
            }

            bool hasUsablePhysical = selected != null && !selected.IsTailscaleOrVpn && selected.InterfaceType != "virtual" && IsValidMacAddress(selected.MacAddress);
            bool isEthernetSelected = selected?.IsEthernet == true;
            bool isTailscaleSelected = selected?.IsTailscaleOrVpn == true || (!hasUsablePhysical && sawTailscaleOrVpn);

            string readiness;
            string diagnosticMessage;
            if (hasUsablePhysical && isEthernetSelected && !string.IsNullOrWhiteSpace(selected!.LocalIp))
            {
                readiness = "ready";
                diagnosticMessage = $"Interface Ethernet '{selected.Name}' validada na LAN ({selected.LocalIp}). Confirme o MAC para salvar neste PC.";
            }
            else if (hasUsablePhysical && selected!.InterfaceType == "wifi")
            {
                readiness = "warning";
                diagnosticMessage = $"Somente interface Wi-Fi ('{selected.Name}') encontrada. Despertar por Wi-Fi depende do hardware/driver; prefira Ethernet quando disponível.";
            }
            else if (hasUsablePhysical)
            {
                readiness = "warning";
                diagnosticMessage = $"Interface '{selected!.Name}' detectada sem confirmação de Ethernet/IPv4 local. Confira o cabo e o endereço antes de salvar.";
            }
            else if (isTailscaleSelected)
            {
                readiness = "unsupported";
                diagnosticMessage = "Apenas interface VPN/Tailscale encontrada. Tailscale não transporta broadcast Wake-on-LAN do segmento LAN.";
            }
            else
            {
                readiness = "unsupported";
                diagnosticMessage = "Nenhuma interface física de rede com MAC válido foi encontrada para Wake-on-LAN.";
            }

            return new NetworkWakeInfoDto
            {
                HostName = hostName,
                MacAddress = hasUsablePhysical ? selected!.MacAddress : string.Empty,
                LocalIp = !string.IsNullOrWhiteSpace(selected?.LocalIp) ? selected!.LocalIp : fallbackIp,
                SubnetMask = selected?.SubnetMask ?? string.Empty,
                BroadcastIp = hasUsablePhysical ? selected!.BroadcastIp : "255.255.255.255",
                WolPort = 9,
                SupportsWakeOnLan = hasUsablePhysical,
                InterfaceName = selected?.Name ?? string.Empty,
                InterfaceDescription = selected?.Description ?? string.Empty,
                InterfaceType = selected?.InterfaceType ?? "unknown",
                IsEthernet = isEthernetSelected,
                IsTailscaleOrVpn = isTailscaleSelected,
                Readiness = readiness,
                DiagnosticMessage = diagnosticMessage,
                DiagnosticSteps = BuildDefaultDiagnosticSteps(isEthernetSelected, isTailscaleSelected, hasUsablePhysical),
                CandidateInterfaces = orderedCandidates
            };
        }
    }
}
