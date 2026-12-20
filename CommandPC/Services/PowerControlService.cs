using System;
using System.Collections.Generic;
using Command.Models;
using Microsoft.Extensions.Logging;

namespace Command.Services
{
    public class PowerControlService : IPowerControlService
    {
        private readonly WakeOnLanDiscoveryService _wakeDiscovery;
        private readonly PowerActionExecutor _powerActionExecutor;
        private readonly LidPolicyService _lidPolicyService;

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
            _wakeDiscovery = new WakeOnLanDiscoveryService(networkInterfaceProvider, logger);
            _powerActionExecutor = new PowerActionExecutor(
                jobHistory: jobHistory,
                lockWorkstationInvoker: lockWorkstationInvoker,
                suspendStateInvoker: suspendStateInvoker,
                exitWindowsInvoker: exitWindowsInvoker,
                displayPowerAdapter: displayPowerAdapter,
                allowNativeExecutionProvider: () => AllowNativeExecution,
                logger: logger);
            _lidPolicyService = new LidPolicyService(
                jobHistory: jobHistory,
                lidPowerAdapter: lidPowerAdapter,
                lidStateFilePath: lidStateFilePath,
                allowNativeExecutionProvider: () => AllowNativeExecution,
                logger: logger);
        }

        internal PowerControlService(
            WakeOnLanDiscoveryService wakeDiscovery,
            PowerActionExecutor powerActionExecutor,
            LidPolicyService lidPolicyService)
        {
            ArgumentNullException.ThrowIfNull(wakeDiscovery);
            ArgumentNullException.ThrowIfNull(powerActionExecutor);
            ArgumentNullException.ThrowIfNull(lidPolicyService);

            _wakeDiscovery = wakeDiscovery;
            _powerActionExecutor = powerActionExecutor;
            _lidPolicyService = lidPolicyService;
        }

        public string FormatMacAddress(byte[]? physicalBytes) =>
            _wakeDiscovery.FormatMacAddress(physicalBytes);

        public bool IsValidMacAddress(string? macAddress) =>
            _wakeDiscovery.IsValidMacAddress(macAddress);

        public string NormalizeMacAddress(string? macAddress) =>
            _wakeDiscovery.NormalizeMacAddress(macAddress);

        public static string CalculateBroadcastIp(string? ipv4Address, string? subnetMask) =>
            WakeOnLanDiscoveryService.CalculateBroadcastIp(ipv4Address, subnetMask);

        public static bool IsTailscaleOrCgnatIp(string? ipv4Address) =>
            WakeOnLanDiscoveryService.IsTailscaleOrCgnatIp(ipv4Address);

        public NetworkWakeInfoDto GetWakeInfo() =>
            _wakeDiscovery.GetWakeInfo();

        public PowerActionResultDto ExecutePowerAction(PowerActionRequest request, string? deviceId = null) =>
            _powerActionExecutor.ExecutePowerAction(request, deviceId);

        public LidPowerPolicyStatusDto GetLidPolicyStatus() =>
            _lidPolicyService.GetLidPolicyStatus();

        public LidPowerPolicyStatusDto SetLidPolicy(LidPowerPolicyUpdateRequest request, string? deviceId = null) =>
            _lidPolicyService.SetLidPolicy(request, deviceId);
    }
}
