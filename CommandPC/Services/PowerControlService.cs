using System;
using System.Collections.Generic;
using System.Globalization;
using System.IO;
using System.Linq;
using System.Net;
using System.Net.NetworkInformation;
using System.Net.Sockets;
using System.Runtime.InteropServices;
using System.Text.Json;
using Command.Actions.Providers;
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

    public class PowerControlService : IPowerControlService
    {
        private readonly IJobHistoryService? _jobHistory;
        private readonly Func<bool>? _lockWorkstationInvoker;
        private readonly Func<bool>? _suspendStateInvoker;
        private readonly Func<bool, bool>? _exitWindowsInvoker;
        private readonly Func<IEnumerable<WakeInterfaceSnapshot>>? _networkInterfaceProvider;
        private readonly IDisplayPowerAdapter? _displayPowerAdapter;
        private readonly ILidPowerAdapter? _lidPowerAdapter;
        private readonly string _lidStateFilePath;
        private readonly object _lidPolicyLock = new();
        private readonly ILogger<PowerControlService>? _logger;

        private static readonly HashSet<string> AllowedActions = new(StringComparer.Ordinal)
        {
            "lock", "sleep", "shutdown", "restart", "display_off"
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
            Func<IEnumerable<WakeInterfaceSnapshot>>? networkInterfaceProvider = null,
            IDisplayPowerAdapter? displayPowerAdapter = null,
            ILidPowerAdapter? lidPowerAdapter = null,
            string? lidStateFilePath = null)
        {
            _jobHistory = jobHistory;
            _lockWorkstationInvoker = lockWorkstationInvoker;
            _suspendStateInvoker = suspendStateInvoker;
            _logger = logger;
            _exitWindowsInvoker = exitWindowsInvoker;
            _networkInterfaceProvider = networkInterfaceProvider;
            _displayPowerAdapter = displayPowerAdapter;
            _lidPowerAdapter = lidPowerAdapter;
            _lidStateFilePath = string.IsNullOrWhiteSpace(lidStateFilePath)
                ? Path.Combine(AppPaths.LocalDir, "lid-policy-state.json")
                : lidStateFilePath;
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
                    ErrorMessage = "Ação não permitida. Use lock, sleep, shutdown, restart ou display_off.",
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
                "display_off" => "system.display_off",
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
            string? errorCode = null;
            string? errorMessage = null;
            string? successMessage = null;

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
                else if (action == "display_off")
                {
                    executionResult = PerformDisplayOff(out errorCode, out errorMessage, out successMessage);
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
                    Message = successMessage,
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
                    ErrorCode = errorCode ?? "EXECUTION_FAILED",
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

        private bool PerformDisplayOff(
            out string? errorCode,
            out string? errorMessage,
            out string? successMessage)
        {
            errorCode = null;
            errorMessage = null;
            successMessage = null;

            var adapter = _displayPowerAdapter;
            if (adapter == null)
            {
                if (!AllowNativeExecution)
                {
                    _logger?.LogInformation("[Simulação Segura] SC_MONITORPOWER (AllowNativeExecution=false)");
                    successMessage = "Comando para desligar a tela enviado (simulação segura).";
                    return true;
                }

                if (!OperatingSystem.IsWindows())
                {
                    errorCode = "UNSUPPORTED_OS";
                    errorMessage = "Desligamento de tela suportado apenas no Windows.";
                    return false;
                }

                adapter = new WindowsDisplayPowerAdapter();
            }

            if (!adapter.HasValidInteractiveSession())
            {
                errorCode = "NO_INTERACTIVE_SESSION";
                errorMessage = "Nenhuma sessão interativa válida disponível para desligar a tela.";
                return false;
            }

            if (!adapter.TryTurnOffDisplays(out var adapterError))
            {
                errorCode = "EXECUTION_FAILED";
                errorMessage = adapterError ?? "Falha ao enviar comando para desligar a tela.";
                return false;
            }

            successMessage = "Comando para desligar a tela enviado. Entrada do usuário pode reativar a tela; nem todos os monitores confirmam o estado físico.";
            return true;
        }

        public LidPowerPolicyStatusDto GetLidPolicyStatus()
        {
            lock (_lidPolicyLock)
            {
                return BuildCurrentLidPolicyStatus();
            }
        }

        public LidPowerPolicyStatusDto SetLidPolicy(LidPowerPolicyUpdateRequest request, string? deviceId = null)
        {
            var now = DateTime.UtcNow;
            if (request == null || !request.Confirmed)
            {
                var current = GetLidPolicyStatus();
                current.ErrorCode = "CONFIRMATION_REQUIRED";
                current.ErrorMessage = "Confirmação explícita obrigatória para alterar a política da tampa.";
                current.TimestampUtc = now;
                return current;
            }

            lock (_lidPolicyLock)
            {
                string reqId = string.IsNullOrWhiteSpace(request.RequestId)
                    ? Guid.NewGuid().ToString("N")
                    : request.RequestId;
                string actionType = request.KeepAwakeOnAc
                    ? "system.lid_policy_enable"
                    : "system.lid_policy_restore";
                CommandJob? job = null;

                if (_jobHistory != null)
                {
                    try
                    {
                        job = _jobHistory.GetOrCreateJob(reqId, actionType, Environment.MachineName, deviceId, out _);
                    }
                    catch { }
                }

                var result = ExecuteLidPolicyUpdateLocked(request.KeepAwakeOnAc);
                result.JobId = job?.Id;
                result.TimestampUtc = DateTime.UtcNow;

                if (job != null)
                {
                    if (string.IsNullOrEmpty(result.ErrorCode))
                    {
                        _jobHistory?.UpdateJob(job.Id, "succeeded");
                    }
                    else
                    {
                        _jobHistory?.UpdateJob(job.Id, "failed", result.ErrorMessage ?? result.ErrorCode);
                    }
                }

                return result;
            }
        }

        private ILidPowerAdapter? ResolveLidAdapter()
        {
            if (_lidPowerAdapter != null)
            {
                return _lidPowerAdapter;
            }

            if (AllowNativeExecution && OperatingSystem.IsWindows())
            {
                return new WindowsLidPowerAdapter();
            }

            return null;
        }

        private LidPowerPolicyStatusDto BuildCurrentLidPolicyStatus()
        {
            var now = DateTime.UtcNow;
            var adapter = ResolveLidAdapter();
            if (adapter == null)
            {
                return new LidPowerPolicyStatusDto
                {
                    LidPresent = false,
                    CanModify = false,
                    State = "unsupported_no_lid",
                    ErrorMessage = "Simulação segura ativa sem adaptador de tampa configurado.",
                    TimestampUtc = now
                };
            }

            var caps = adapter.GetCapabilities();
            if (caps.IsBlockedByPolicy)
            {
                return new LidPowerPolicyStatusDto
                {
                    LidPresent = caps.LidPresent,
                    CanModify = false,
                    State = "blocked_by_policy",
                    ErrorCode = "BLOCKED_BY_POLICY",
                    ErrorMessage = caps.ErrorMessage ?? "Alteração bloqueada por política corporativa (GPO).",
                    TimestampUtc = now
                };
            }

            if (caps.IsPermissionDenied)
            {
                return new LidPowerPolicyStatusDto
                {
                    LidPresent = caps.LidPresent,
                    CanModify = false,
                    State = "permission_denied",
                    ErrorCode = "PERMISSION_DENIED",
                    ErrorMessage = caps.ErrorMessage ?? "Sem permissão nativa para consultar ou alterar a política da tampa.",
                    TimestampUtc = now
                };
            }

            if (!caps.LidPresent)
            {
                return new LidPowerPolicyStatusDto
                {
                    LidPresent = false,
                    CanModify = false,
                    State = "unsupported_no_lid",
                    ErrorMessage = caps.ErrorMessage ?? "Este computador não possui tampa (desktop ou hardware incompatível).",
                    TimestampUtc = now
                };
            }

            if (!adapter.TryReadActiveScheme(out var scheme, out bool readPermDenied, out bool readBlocked, out var readErr) || scheme == null)
            {
                string state = readBlocked ? "blocked_by_policy" : readPermDenied ? "permission_denied" : "error";
                string errCode = readBlocked ? "BLOCKED_BY_POLICY" : readPermDenied ? "PERMISSION_DENIED" : "EXECUTION_FAILED";
                return new LidPowerPolicyStatusDto
                {
                    LidPresent = true,
                    CanModify = false,
                    State = state,
                    ErrorCode = errCode,
                    ErrorMessage = readErr ?? "Falha ao ler a política de fechamento da tampa.",
                    TimestampUtc = now
                };
            }

            var saved = LoadLidPersistedState();
            return EvaluateLidState(scheme, saved, now);
        }

        private LidPowerPolicyStatusDto ExecuteLidPolicyUpdateLocked(bool keepAwakeOnAc)
        {
            var now = DateTime.UtcNow;
            var adapter = ResolveLidAdapter();
            if (adapter == null)
            {
                return new LidPowerPolicyStatusDto
                {
                    LidPresent = false,
                    CanModify = false,
                    State = "unsupported_no_lid",
                    ErrorCode = "UNSUPPORTED_NO_LID",
                    ErrorMessage = "Recurso indisponível sem adaptador de energia de tampa.",
                    TimestampUtc = now
                };
            }

            var caps = adapter.GetCapabilities();
            if (caps.IsBlockedByPolicy)
            {
                return new LidPowerPolicyStatusDto
                {
                    LidPresent = caps.LidPresent,
                    CanModify = false,
                    State = "blocked_by_policy",
                    ErrorCode = "BLOCKED_BY_POLICY",
                    ErrorMessage = caps.ErrorMessage ?? "Alteração bloqueada por política corporativa (GPO).",
                    TimestampUtc = now
                };
            }

            if (caps.IsPermissionDenied)
            {
                return new LidPowerPolicyStatusDto
                {
                    LidPresent = caps.LidPresent,
                    CanModify = false,
                    State = "permission_denied",
                    ErrorCode = "PERMISSION_DENIED",
                    ErrorMessage = caps.ErrorMessage ?? "Sem permissão nativa para alterar a política da tampa.",
                    TimestampUtc = now
                };
            }

            if (!caps.LidPresent)
            {
                return new LidPowerPolicyStatusDto
                {
                    LidPresent = false,
                    CanModify = false,
                    State = "unsupported_no_lid",
                    ErrorCode = "UNSUPPORTED_NO_LID",
                    ErrorMessage = caps.ErrorMessage ?? "Este computador não possui tampa.",
                    TimestampUtc = now
                };
            }

            if (!adapter.TryReadActiveScheme(out var scheme, out bool readPermDenied, out bool readBlocked, out var readErr) || scheme == null)
            {
                string state = readBlocked ? "blocked_by_policy" : readPermDenied ? "permission_denied" : "error";
                string errCode = readBlocked ? "BLOCKED_BY_POLICY" : readPermDenied ? "PERMISSION_DENIED" : "EXECUTION_FAILED";
                return new LidPowerPolicyStatusDto
                {
                    LidPresent = true,
                    CanModify = false,
                    State = state,
                    ErrorCode = errCode,
                    ErrorMessage = readErr ?? "Falha ao ler a política de fechamento da tampa.",
                    TimestampUtc = now
                };
            }

            var saved = LoadLidPersistedState();

            if (keepAwakeOnAc)
            {
                // Idempotente se já estiver ativo pelo Command no plano atual
                if (saved != null &&
                    saved.AppliedByCommand &&
                    saved.SchemeGuid == scheme.SchemeGuid &&
                    scheme.AcLidActionIndex == 0)
                {
                    if (saved.PendingVerification)
                    {
                        saved.PendingVerification = false;
                        SaveLidPersistedState(saved);
                    }
                    return EvaluateLidState(scheme, saved, now);
                }

                // Se já estava "Não fazer nada" externamente, nunca inventar restauração
                if (scheme.AcLidActionIndex == 0 && (saved == null || !saved.AppliedByCommand || saved.SchemeGuid != scheme.SchemeGuid))
                {
                    if (saved != null && saved.SchemeGuid != scheme.SchemeGuid)
                    {
                        // Não sobrescreve nem cria restauração falsa para o plano atual
                    }
                    var dto = EvaluateLidState(scheme, null, now);
                    dto.State = "configured_externally";
                    dto.WarningMessage = "A política 'Não fazer nada' na tomada já estava configurada externamente no Windows.";
                    return dto;
                }

                uint previousAc = scheme.AcLidActionIndex;
                var pendingState = new LidPolicyPersistedState
                {
                    SchemeGuid = scheme.SchemeGuid,
                    PreviousAcIndex = previousAc,
                    AppliedByCommand = true,
                    PendingVerification = true,
                    AppliedAtUtc = now
                };
                SaveLidPersistedState(pendingState);

                if (!adapter.TryWriteAcLidAction(scheme.SchemeGuid, 0, out bool wPerm, out bool wBlock, out var wErr))
                {
                    // Falha antes/na gravação: limpa estado pendente se nada foi gravado
                    if (saved == null)
                    {
                        DeleteLidPersistedState();
                    }
                    else
                    {
                        SaveLidPersistedState(saved);
                    }

                    string state = wBlock ? "blocked_by_policy" : wPerm ? "permission_denied" : "error";
                    string errCode = wBlock ? "BLOCKED_BY_POLICY" : wPerm ? "PERMISSION_DENIED" : "EXECUTION_FAILED";
                    return new LidPowerPolicyStatusDto
                    {
                        LidPresent = true,
                        CanModify = !wBlock && !wPerm,
                        State = state,
                        ActiveSchemeGuid = scheme.SchemeGuid.ToString("D"),
                        ActiveSchemeName = scheme.SchemeName,
                        AcActionIndex = (int)scheme.AcLidActionIndex,
                        DcActionIndex = (int)scheme.DcLidActionIndex,
                        AcActionLabel = FormatLidActionLabel((int)scheme.AcLidActionIndex),
                        DcActionLabel = FormatLidActionLabel((int)scheme.DcLidActionIndex),
                        ErrorCode = errCode,
                        ErrorMessage = wErr ?? "Falha ao gravar política da tampa.",
                        TimestampUtc = now
                    };
                }

                LidSchemeSnapshot? readback = null;
                bool applied = adapter.TryApplyScheme(scheme.SchemeGuid, out bool aPerm, out bool aBlock, out var aErr);
                bool verified = applied &&
                    adapter.TryReadActiveScheme(out readback, out _, out _, out _) &&
                    readback != null &&
                    readback.SchemeGuid == scheme.SchemeGuid &&
                    readback.AcLidActionIndex == 0;

                if (!verified)
                {
                    // Falha pós-gravação: tentar restaurar AC anterior e reler
                    LidSchemeSnapshot? rollbackReadback = null;
                    bool rollbackWritten = adapter.TryWriteAcLidAction(scheme.SchemeGuid, previousAc, out _, out _, out _);
                    bool rollbackApplied = rollbackWritten && adapter.TryApplyScheme(scheme.SchemeGuid, out _, out _, out _);
                    bool rollbackVerified = rollbackApplied &&
                        adapter.TryReadActiveScheme(out rollbackReadback, out _, out _, out _) &&
                        rollbackReadback != null &&
                        rollbackReadback.SchemeGuid == scheme.SchemeGuid &&
                        rollbackReadback.AcLidActionIndex == previousAc;

                    if (rollbackVerified)
                    {
                        DeleteLidPersistedState();
                        var restoredDto = EvaluateLidState(rollbackReadback!, null, now);
                        restoredDto.ErrorCode = "EXECUTION_FAILED";
                        restoredDto.ErrorMessage = aErr ?? "Falha ao aplicar ou verificar a política da tampa; a política anterior foi restaurada.";
                        return restoredDto;
                    }

                    return new LidPowerPolicyStatusDto
                    {
                        LidPresent = true,
                        CanModify = !aBlock && !aPerm,
                        State = "error",
                        ActiveSchemeGuid = scheme.SchemeGuid.ToString("D"),
                        ActiveSchemeName = scheme.SchemeName,
                        RequiresLocalIntervention = true,
                        ErrorCode = "RESTORE_FAILED_LOCAL_INTERVENTION",
                        ErrorMessage = "Falha ao verificar a política da tampa e não foi possível confirmar a restauração automática. Verifique as Opções de Energia no Windows.",
                        TimestampUtc = now
                    };
                }

                pendingState.PendingVerification = false;
                SaveLidPersistedState(pendingState);
                return EvaluateLidState(readback!, pendingState, now);
            }
            else
            {
                // Desfazer / restaurar política AC anterior
                if (saved == null || !saved.AppliedByCommand)
                {
                    if (scheme.AcLidActionIndex == 0)
                    {
                        var dto = EvaluateLidState(scheme, null, now);
                        dto.ErrorCode = "NOT_MANAGED_BY_COMMAND";
                        dto.ErrorMessage = "A política 'Não fazer nada' foi configurada externamente e não será sobrescrita pelo Command.";
                        return dto;
                    }

                    return EvaluateLidState(scheme, null, now);
                }

                if (saved.SchemeGuid != scheme.SchemeGuid)
                {
                    var dto = EvaluateLidState(scheme, saved, now);
                    dto.ErrorCode = "SCHEME_CHANGED";
                    dto.ErrorMessage = "O plano de energia ativo mudou; o Command não restaurará sobre o plano atual.";
                    return dto;
                }

                if (scheme.AcLidActionIndex != 0)
                {
                    // Alteração externa após aplicação pelo Command
                    DeleteLidPersistedState();
                    var dto = EvaluateLidState(scheme, null, now);
                    dto.State = "modified_externally";
                    dto.WarningMessage = "A política da tampa foi alterada externamente no Windows; nenhuma restauração automática foi aplicada.";
                    dto.ErrorCode = "MODIFIED_EXTERNALLY";
                    dto.ErrorMessage = dto.WarningMessage;
                    return dto;
                }

                uint targetAc = saved.PreviousAcIndex;
                if (!adapter.TryWriteAcLidAction(saved.SchemeGuid, targetAc, out bool wPerm, out bool wBlock, out var wErr))
                {
                    string state = wBlock ? "blocked_by_policy" : wPerm ? "permission_denied" : "error";
                    string errCode = wBlock ? "BLOCKED_BY_POLICY" : wPerm ? "PERMISSION_DENIED" : "EXECUTION_FAILED";
                    return new LidPowerPolicyStatusDto
                    {
                        LidPresent = true,
                        CanModify = !wBlock && !wPerm,
                        State = state,
                        ActiveSchemeGuid = scheme.SchemeGuid.ToString("D"),
                        ActiveSchemeName = scheme.SchemeName,
                        AcActionIndex = (int)scheme.AcLidActionIndex,
                        DcActionIndex = (int)scheme.DcLidActionIndex,
                        AcActionLabel = FormatLidActionLabel((int)scheme.AcLidActionIndex),
                        DcActionLabel = FormatLidActionLabel((int)scheme.DcLidActionIndex),
                        KeepAwakeOnAc = true,
                        ManagedByCommand = true,
                        CanUndo = true,
                        PreviousAcActionIndex = (int)targetAc,
                        PreviousAcActionLabel = FormatLidActionLabel((int)targetAc),
                        ErrorCode = errCode,
                        ErrorMessage = wErr ?? "Falha ao restaurar política anterior da tampa.",
                        TimestampUtc = now
                    };
                }

                LidSchemeSnapshot? readback = null;
                bool applied = adapter.TryApplyScheme(saved.SchemeGuid, out _, out _, out _);
                bool verified = applied &&
                    adapter.TryReadActiveScheme(out readback, out _, out _, out _) &&
                    readback != null &&
                    readback.SchemeGuid == saved.SchemeGuid &&
                    readback.AcLidActionIndex == targetAc;

                if (!verified)
                {
                    return new LidPowerPolicyStatusDto
                    {
                        LidPresent = true,
                        CanModify = true,
                        State = "error",
                        ActiveSchemeGuid = scheme.SchemeGuid.ToString("D"),
                        ActiveSchemeName = scheme.SchemeName,
                        RequiresLocalIntervention = true,
                        ErrorCode = "RESTORE_FAILED_LOCAL_INTERVENTION",
                        ErrorMessage = "Não foi possível confirmar a restauração da política da tampa. Verifique as Opções de Energia no Windows.",
                        TimestampUtc = now
                    };
                }

                DeleteLidPersistedState();
                return EvaluateLidState(readback!, null, now);
            }
        }

        private static LidPowerPolicyStatusDto EvaluateLidState(
            LidSchemeSnapshot scheme,
            LidPolicyPersistedState? saved,
            DateTime now)
        {
            int acIndex = (int)scheme.AcLidActionIndex;
            int dcIndex = (int)scheme.DcLidActionIndex;
            string acLabel = FormatLidActionLabel(acIndex);
            string dcLabel = FormatLidActionLabel(dcIndex);

            if (saved != null && saved.AppliedByCommand)
            {
                if (saved.SchemeGuid != scheme.SchemeGuid)
                {
                    return new LidPowerPolicyStatusDto
                    {
                        LidPresent = true,
                        CanModify = true,
                        State = "scheme_changed",
                        ActiveSchemeGuid = scheme.SchemeGuid.ToString("D"),
                        ActiveSchemeName = scheme.SchemeName,
                        AcActionIndex = acIndex,
                        DcActionIndex = dcIndex,
                        AcActionLabel = acLabel,
                        DcActionLabel = dcLabel,
                        KeepAwakeOnAc = acIndex == 0,
                        ManagedByCommand = false,
                        CanUndo = false,
                        PreviousAcActionIndex = (int)saved.PreviousAcIndex,
                        PreviousAcActionLabel = FormatLidActionLabel((int)saved.PreviousAcIndex),
                        WarningMessage = "O plano de energia ativo mudou desde a última alteração do Command. Nenhuma alteração foi aplicada automaticamente ao novo plano.",
                        TimestampUtc = now
                    };
                }

                if (scheme.AcLidActionIndex != 0)
                {
                    if (saved.PendingVerification && scheme.AcLidActionIndex == saved.PreviousAcIndex)
                    {
                        return new LidPowerPolicyStatusDto
                        {
                            LidPresent = true,
                            CanModify = true,
                            State = "inactive",
                            ActiveSchemeGuid = scheme.SchemeGuid.ToString("D"),
                            ActiveSchemeName = scheme.SchemeName,
                            AcActionIndex = acIndex,
                            DcActionIndex = dcIndex,
                            AcActionLabel = acLabel,
                            DcActionLabel = dcLabel,
                            KeepAwakeOnAc = false,
                            ManagedByCommand = false,
                            CanUndo = false,
                            TimestampUtc = now
                        };
                    }

                    return new LidPowerPolicyStatusDto
                    {
                        LidPresent = true,
                        CanModify = true,
                        State = "modified_externally",
                        ActiveSchemeGuid = scheme.SchemeGuid.ToString("D"),
                        ActiveSchemeName = scheme.SchemeName,
                        AcActionIndex = acIndex,
                        DcActionIndex = dcIndex,
                        AcActionLabel = acLabel,
                        DcActionLabel = dcLabel,
                        KeepAwakeOnAc = false,
                        ManagedByCommand = false,
                        CanUndo = false,
                        PreviousAcActionIndex = (int)saved.PreviousAcIndex,
                        PreviousAcActionLabel = FormatLidActionLabel((int)saved.PreviousAcIndex),
                        WarningMessage = "A política de fechamento da tampa na tomada foi alterada externamente no Windows. Confirme uma nova ação se desejar reativar.",
                        TimestampUtc = now
                    };
                }

                return new LidPowerPolicyStatusDto
                {
                    LidPresent = true,
                    CanModify = true,
                    State = "active_by_command",
                    ActiveSchemeGuid = scheme.SchemeGuid.ToString("D"),
                    ActiveSchemeName = scheme.SchemeName,
                    AcActionIndex = acIndex,
                    DcActionIndex = dcIndex,
                    AcActionLabel = acLabel,
                    DcActionLabel = dcLabel,
                    KeepAwakeOnAc = true,
                    ManagedByCommand = true,
                    CanUndo = true,
                    PreviousAcActionIndex = (int)saved.PreviousAcIndex,
                    PreviousAcActionLabel = FormatLidActionLabel((int)saved.PreviousAcIndex),
                    TimestampUtc = now
                };
            }

            if (scheme.AcLidActionIndex == 0)
            {
                return new LidPowerPolicyStatusDto
                {
                    LidPresent = true,
                    CanModify = true,
                    State = "configured_externally",
                    ActiveSchemeGuid = scheme.SchemeGuid.ToString("D"),
                    ActiveSchemeName = scheme.SchemeName,
                    AcActionIndex = acIndex,
                    DcActionIndex = dcIndex,
                    AcActionLabel = acLabel,
                    DcActionLabel = dcLabel,
                    KeepAwakeOnAc = true,
                    ManagedByCommand = false,
                    CanUndo = false,
                    TimestampUtc = now
                };
            }

            return new LidPowerPolicyStatusDto
            {
                LidPresent = true,
                CanModify = true,
                State = "inactive",
                ActiveSchemeGuid = scheme.SchemeGuid.ToString("D"),
                ActiveSchemeName = scheme.SchemeName,
                AcActionIndex = acIndex,
                DcActionIndex = dcIndex,
                AcActionLabel = acLabel,
                DcActionLabel = dcLabel,
                KeepAwakeOnAc = false,
                ManagedByCommand = false,
                CanUndo = false,
                TimestampUtc = now
            };
        }

        private static string FormatLidActionLabel(int index) => index switch
        {
            0 => "Não fazer nada",
            1 => "Suspender",
            2 => "Hibernar",
            3 => "Desligar",
            _ => $"Personalizado ({index})"
        };

        private LidPolicyPersistedState? LoadLidPersistedState()
        {
            try
            {
                if (!File.Exists(_lidStateFilePath))
                {
                    return null;
                }

                string json = File.ReadAllText(_lidStateFilePath);
                if (string.IsNullOrWhiteSpace(json))
                {
                    return null;
                }

                return JsonSerializer.Deserialize<LidPolicyPersistedState>(json);
            }
            catch (Exception ex)
            {
                _logger?.LogWarning(ex, "Falha ao ler estado persistido da política da tampa.");
                return null;
            }
        }

        private void SaveLidPersistedState(LidPolicyPersistedState state)
        {
            string? dir = Path.GetDirectoryName(_lidStateFilePath);
            if (!string.IsNullOrWhiteSpace(dir))
            {
                Directory.CreateDirectory(dir);
            }

            string tempPath = _lidStateFilePath + ".tmp";
            string json = JsonSerializer.Serialize(state);
            File.WriteAllText(tempPath, json);
            File.Move(tempPath, _lidStateFilePath, overwrite: true);
        }

        private void DeleteLidPersistedState()
        {
            try
            {
                if (File.Exists(_lidStateFilePath))
                {
                    File.Delete(_lidStateFilePath);
                }
            }
            catch (Exception ex)
            {
                _logger?.LogWarning(ex, "Falha ao remover estado persistido da política da tampa.");
            }
        }

        private sealed class LidPolicyPersistedState
        {
            public Guid SchemeGuid { get; set; }
            public uint PreviousAcIndex { get; set; }
            public bool AppliedByCommand { get; set; }
            public bool PendingVerification { get; set; }
            public DateTime AppliedAtUtc { get; set; }
        }

        [DllImport("user32.dll", EntryPoint = "LockWorkStation", SetLastError = true)]
        private static extern bool LockWorkStationNative();

        [DllImport("Powrprof.dll", EntryPoint = "SetSuspendState", SetLastError = true)]
        private static extern bool SetSuspendStateNative(bool hibernate, bool forceCritical, bool disableWakeEvent);
    }
}
