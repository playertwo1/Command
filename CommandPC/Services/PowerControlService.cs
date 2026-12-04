using System;
using System.Collections.Generic;
using System.Globalization;
using System.Linq;
using System.Net;
using System.Net.NetworkInformation;
using System.Net.Sockets;
using System.Runtime.InteropServices;
using Command.Actions.Providers;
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

    public class PowerControlService : IPowerControlService
    {
        private readonly IJobHistoryService? _jobHistory;
        private readonly Func<bool>? _lockWorkstationInvoker;
        private readonly Func<bool>? _suspendStateInvoker;
        private readonly Func<bool, bool>? _exitWindowsInvoker;
        private readonly Func<IEnumerable<WakeInterfaceSnapshot>>? _networkInterfaceProvider;
        private readonly ILogger<PowerControlService>? _logger;

        private static readonly HashSet<string> AllowedActions = new(StringComparer.Ordinal)
        {
            "lock", "sleep", "shutdown", "restart"
        };

        private static readonly string[] VpnOrTailscaleHints =
        {
            "tailscale", "wireguard", "zerotier", "wintun", "tap-windows", "openvpn", "vpn"
        };

        private static readonly string[] VirtualAdapterHints =
        {
            "hyper-v", "vethernet", "virtualbox", "vmware", "wsl", "docker", "bluetooth", "loopback", "teredo", "isatap"
        };

        /// <summary>
        /// Quando falso (padrão em dev/testes), ações nativas são simuladas com sucesso seguro
        /// para não bloquear ou suspender acidentalmente a máquina do desenvolvedor ou ambiente de CI.
        /// </summary>
        public bool AllowNativeExecution { get; set; } = false;

        public PowerControlService(
            IJobHistoryService? jobHistory = null,
            Func<bool>? lockWorkstationInvoker = null,
            Func<bool>? suspendStateInvoker = null,
            ILogger<PowerControlService>? logger = null,
            Func<bool, bool>? exitWindowsInvoker = null,
            Func<IEnumerable<WakeInterfaceSnapshot>>? networkInterfaceProvider = null)
        {
            _jobHistory = jobHistory;
            _lockWorkstationInvoker = lockWorkstationInvoker;
            _suspendStateInvoker = suspendStateInvoker;
            _logger = logger;
            _exitWindowsInvoker = exitWindowsInvoker;
            _networkInterfaceProvider = networkInterfaceProvider;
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
                catch
                {
                    // Ignora falha ao ler IP de uma interface específica
                }

                byte[] macBytes;
                try
                {
                    macBytes = nic.GetPhysicalAddress().GetAddressBytes();
                }
                catch
                {
                    macBytes = Array.Empty<byte>();
                }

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
            catch (Exception ex)
            {
                _logger?.LogWarning(ex, "Erro ao inspecionar interfaces de rede para Wake-on-LAN");
            }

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

        public PowerActionResultDto ExecutePowerAction(PowerActionRequest request, string? deviceId = null)
        {
            var now = DateTime.UtcNow;

            // Regra de Segurança: Confirmação Explícita Obrigatória
            if (request == null || !request.Confirmed)
            {
                _logger?.LogWarning("Ação de energia abortada: falta de confirmação explícita.");
                return new PowerActionResultDto
                {
                    Success = false,
                    Action = request?.Action ?? string.Empty,
                    Status = "aborted",
                    ErrorCode = "CONFIRMATION_REQUIRED",
                    ErrorMessage = "Confirmação explícita obrigatória para ações de energia/sessão.",
                    TimestampUtc = now
                };
            }

            string action = request.Action?.Trim().ToLowerInvariant() ?? string.Empty;

            // Allowlist fechada. Nada de shell, hibernação ou nome de processo.
            if (!AllowedActions.Contains(action))
            {
                _logger?.LogWarning("Ação de energia rejeitada por violar a allowlist estrita.");
                return new PowerActionResultDto
                {
                    Success = false,
                    Action = request.Action ?? string.Empty,
                    Status = "failed",
                    ErrorCode = "ACTION_NOT_ALLOWED",
                    ErrorMessage = "Ação não permitida. Use lock, sleep, shutdown ou restart.",
                    TimestampUtc = now
                };
            }

            // Registro e auditoria via JobHistoryService. Só o tipo da ação, nunca um comando.
            string reqId = string.IsNullOrWhiteSpace(request.RequestId) ? Guid.NewGuid().ToString("N") : request.RequestId;
            string actionType = action switch
            {
                "lock" => "system.lock_workstation",
                "sleep" => "system.sleep",
                "shutdown" => "system.shutdown",
                _ => "system.restart"
            };
            CommandJob? job = null;

            if (_jobHistory != null)
            {
                try
                {
                    job = _jobHistory.GetOrCreateJob(reqId, actionType, Environment.MachineName, deviceId, out _);
                }
                catch { }
            }

            bool executionResult = false;
            string? errorMessage = null;

            try
            {
                if (action == "lock")
                {
                    executionResult = PerformLockWorkstation();
                }
                else if (action == "sleep")
                {
                    executionResult = PerformSuspendState();
                }
                else
                {
                    executionResult = PerformExitWindows(action == "restart");
                }
            }
            catch (Exception ex)
            {
                _logger?.LogError(ex, "Falha ao executar ação de energia '{Action}'", action);
                executionResult = false;
                errorMessage = ex.Message;
            }

            if (executionResult)
            {
                if (job != null)
                {
                    _jobHistory?.UpdateJob(job.Id, "succeeded");
                }

                _logger?.LogInformation("Ação de energia '{Action}' executada com sucesso.", action);
                return new PowerActionResultDto
                {
                    Success = true,
                    Action = action,
                    Status = "succeeded",
                    JobId = job?.Id,
                    TimestampUtc = DateTime.UtcNow
                };
            }
            else
            {
                string err = errorMessage ?? $"Falha ao executar comando de '{action}'.";
                if (job != null)
                {
                    _jobHistory?.UpdateJob(job.Id, "failed", err);
                }

                return new PowerActionResultDto
                {
                    Success = false,
                    Action = action,
                    Status = "failed",
                    ErrorCode = "EXECUTION_FAILED",
                    ErrorMessage = err,
                    JobId = job?.Id,
                    TimestampUtc = DateTime.UtcNow
                };
            }
        }

        private bool PerformLockWorkstation()
        {
            if (_lockWorkstationInvoker != null)
            {
                return _lockWorkstationInvoker();
            }

            if (AllowNativeExecution && OperatingSystem.IsWindows())
            {
                return LockWorkStationNative();
            }

            // Simulação segura quando AllowNativeExecution for falso
            _logger?.LogInformation("[Simulação Segura] LockWorkStation invocado com sucesso (AllowNativeExecution=false)");
            return true;
        }

        private bool PerformSuspendState()
        {
            if (_suspendStateInvoker != null)
            {
                return _suspendStateInvoker();
            }

            if (AllowNativeExecution && OperatingSystem.IsWindows())
            {
                return SetSuspendStateNative(false, false, false);
            }

            // Simulação segura quando AllowNativeExecution for falso
            _logger?.LogInformation("[Simulação Segura] SetSuspendState invocado com sucesso (AllowNativeExecution=false)");
            return true;
        }

        private bool PerformExitWindows(bool restart)
        {
            if (_exitWindowsInvoker != null)
            {
                return _exitWindowsInvoker(restart);
            }

            if (AllowNativeExecution && OperatingSystem.IsWindows())
            {
                return WindowsProvider.TryExitWindows(restart);
            }

            // Simulação segura quando AllowNativeExecution for falso. Não chama ExitWindowsEx.
            _logger?.LogInformation(
                "[Simulação Segura] ExitWindowsEx {Mode} (AllowNativeExecution=false)",
                restart ? "restart" : "shutdown");
            return true;
        }

        [DllImport("user32.dll", EntryPoint = "LockWorkStation", SetLastError = true)]
        private static extern bool LockWorkStationNative();

        [DllImport("Powrprof.dll", EntryPoint = "SetSuspendState", SetLastError = true)]
        private static extern bool SetSuspendStateNative(bool hibernate, bool forceCritical, bool disableWakeEvent);
    }
}
