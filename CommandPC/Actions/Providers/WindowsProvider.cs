using System;
using System.Collections.Generic;
using System.Globalization;
using System.Linq;
using System.Runtime.InteropServices;
using System.Threading;
using System.Threading.Tasks;
using Command.Audio;
using Command.Hubs;
using Command.Interop;
using Command.Lib;
using Command.Models;
using Command.Services;
using Microsoft.AspNetCore.SignalR;
using Microsoft.Extensions.Logging;
using NAudio.CoreAudioApi;
using NAudio.CoreAudioApi.Interfaces;

namespace Command.Actions.Providers
{
    /// <summary>
    /// Acoes do proprio Windows: trocar o dispositivo de audio padrao, travar, suspender e
    /// desligar a tela. Nenhuma executa codigo arbitrario, entao valem tambem pelo celular.
    ///
    /// O estado (dispositivos padrao atuais) acompanha trocas feitas fora do deck: o
    /// Windows avisa pelo IMMNotificationClient.
    /// </summary>
    public sealed partial class WindowsProvider : IStatefulActionProvider, IMMNotificationClient, IDisposable
    {
        public const string None = "none";

        private readonly IHubContext<DeckHub> _hub;
        private readonly ILogger<WindowsProvider> _logger;
        private readonly IDisplayControlService? _displayService;
        private readonly MMDeviceEnumerator? _enumerator;
        private System.Threading.Timer? _debounce;

        public WindowsProvider(
            IHubContext<DeckHub> hub,
            ILogger<WindowsProvider> logger,
            IDisplayControlService? displayService = null)
        {
            _hub = hub;
            _logger = logger;
            _displayService = displayService;
            try
            {
                _enumerator = new MMDeviceEnumerator();
                _enumerator.RegisterEndpointNotificationCallback(this);
            }
#pragma warning disable CA1031 // COM endpoint notification registration is best-effort
            catch (Exception ex)
            {
                _logger.LogWarning(ex, "Windows: sem aviso de troca de dispositivo padrao");
            }
#pragma warning restore CA1031
        }

        public string Type => "windows";

        /// <summary>Desligar, reiniciar, hibernar e sair da sessao nao disparam sem confirmacao explicita no pedido.</summary>
        public static bool NeedsConfirmation(DeckAction? action)
        {
            if (action == null || !string.Equals(action.Type, "windows", StringComparison.OrdinalIgnoreCase))
                return false;
            var op = action.Parameters.TryGetValue("operation", out var v) ? v : "";
            return op.Equals("shutdown", StringComparison.OrdinalIgnoreCase)
                || op.Equals("restart", StringComparison.OrdinalIgnoreCase)
                || op.Equals("hibernate", StringComparison.OrdinalIgnoreCase)
                || op.Equals("logoff", StringComparison.OrdinalIgnoreCase);
        }

        public static bool TryOverlay(string mode, out Guid guid)
        {
            switch ((mode ?? "").Trim().ToLowerInvariant())
            {
                case "efficiency":
                    guid = new Guid("961cc777-2547-4f9d-8174-7d86181b8a7a");
                    return true;
                case "balanced":
                    guid = Guid.Empty;
                    return true;
                case "performance":
                    guid = new Guid("ded574b5-45a0-4f42-8737-46345c09c238");
                    return true;
                default:
                    guid = Guid.Empty;
                    return false;
            }
        }
        public string StateEvent => "ReceiveWindowsState";

        public object GetState() => new
        {
            defaultOutput = DefaultAudioEndpoint.GetDefault(input: false),
            defaultInput = DefaultAudioEndpoint.GetDefault(input: true),
            displayMode = _displayService?.GetState().ProjectionMode ?? DisplayProjectionModes.Unknown,
        };

        public ActionSchema Describe() => new()
        {
            Type = Type,
            Title = "Windows",
            Icon = "computer",
            Category = "Sistema",
            Stateful = true,
            Fields =
            {
                ActionField.Select("operation", "Ação",
                    ("setDefaultAudio", "Trocar o dispositivo de áudio padrão"),
                    ("lock", "Travar o computador"),
                    ("sleep", "Suspender"),
                    ("hibernate", "Hibernar o PC"),
                    ("logoff", "Sair da sessão (Logoff)"),
                    ("displayOff", "Desligar a tela"),
                    ("shutdown", "Desligar o PC"),
                    ("restart", "Reiniciar o PC"),
                    ("setPowerMode", "Modo de energia"),
                    ("setDisplayMode", "Modo de projeção de tela"),
                    ("setBrightness", "Definir brilho da tela")),
                ActionField.Select("mode", "Modo",
                    ("efficiency", "Economia de bateria"),
                    ("balanced", "Equilibrado"),
                    ("performance", "Desempenho"))
                    .When("operation", "setPowerMode"),
                ActionField.Select("displayMode", "Modo de projeção",
                    (DisplayProjectionModes.Internal, "Somente tela do PC"),
                    (DisplayProjectionModes.Clone, "Duplicar"),
                    (DisplayProjectionModes.Extend, "Estender"),
                    (DisplayProjectionModes.External, "Somente segunda tela"))
                    .When("operation", "setDisplayMode"),
                new ActionField
                {
                    Key = "monitorId",
                    Label = "Monitor",
                    Kind = FieldKind.Select,
                    Default = "all",
                    OptionsSource = "/api/actions/windows/displays",
                }.When("operation", "setBrightness"),
                ActionField.Number("brightness", "Brilho", 70, min: 0, max: 100, unit: "%")
                    .When("operation", "setBrightness"),
                ActionField.Select("deviceKind", "Tipo",
                    ("output", "Saída (fone, caixa de som)"),
                    ("input", "Entrada (microfone)"))
                    .When("operation", "setDefaultAudio"),
                ActionField.Dynamic("deviceId", "Dispositivo", "/api/actions/windows/audio-devices?kind={deviceKind}")
                    .When("operation", "setDefaultAudio"),
                new ActionField
                {
                    Key = "altDeviceId",
                    Label = "Alternar com (opcional)",
                    Kind = FieldKind.Select,
                    Default = None,
                    OptionsSource = "/api/actions/windows/audio-devices?kind={deviceKind}&optional=true",
                    Help = "Com um segundo dispositivo, cada toque alterna entre os dois (fone ↔ caixa de som).",
                }.When("operation", "setDefaultAudio"),
            },
        };

        public async Task ExecuteAsync(ActionContext c)
        {
            switch (c.Operation("setdefaultaudio"))
            {
                case "lock":
                    User32NativeMethods.LockWorkStation();
                    break;
                case "sleep":
                    // Suspende (nao hiberna). Assincrono: o Windows dorme depois de responder.
                    _ = Task.Run(() => PowrprofNativeMethods.SetSuspendState(false, false, false));
                    break;
                case "hibernate":
                    if (!c.Confirmed)
                    {
                        _logger.LogWarning("Windows: hibernate sem confirmacao");
                        return;
                    }
                    _ = Task.Run(() =>
                    {
                        if (!PowrprofNativeMethods.SetSuspendState(true, false, false))
                            _logger.LogWarning("Windows: hibernate recusado pelo sistema");
                    });
                    break;
                case "logoff":
                    if (!c.Confirmed)
                    {
                        _logger.LogWarning("Windows: logoff sem confirmacao");
                        return;
                    }
                    if (!TryLogoff())
                        _logger.LogWarning("Windows: logoff recusado pelo sistema");
                    break;
                case "displayoff":
                    // SC_MONITORPOWER 2 = desligar. SendMessageTimeout: um app travado no
                    // broadcast nao pode prender o deck.
                    User32NativeMethods.SendMessageTimeout(HwndBroadcast, WmSysCommand, ScMonitorPower, (IntPtr)2, 0x0002, 1000, out _);
                    break;
                case "shutdown":
                case "restart":
                    // O controlador recusa antes; aqui e a segunda trava, para /execute e chamadas diretas.
                    if (!c.Confirmed)
                    {
                        _logger.LogWarning("Windows: {Op} sem confirmacao", c.Operation(""));
                        return;
                    }
                    if (!ExitWindows(c.Operation("") == "restart"))
                        _logger.LogWarning("Windows: {Op} recusado pelo sistema", c.Operation(""));
                    break;
                case "setpowermode":
                    if (!TryOverlay(c.Get("mode"), out var overlay) || PowerSetActiveOverlayScheme(ref overlay) != 0)
                        _logger.LogWarning("Windows: modo de energia '{Mode}' nao aplicado", c.Get("mode"));
                    break;
                case "setdisplaymode":
                    await SetDisplayModeAsync(c);
                    break;
                case "setbrightness":
                    await SetBrightnessAsync(c);
                    break;
                default:
                    await SetDefaultAudioAsync(c);
                    break;
            }
        }

        private async Task SetDisplayModeAsync(ActionContext c)
        {
            if (_displayService == null)
            {
                _logger.LogWarning("Windows: serviço de display indisponível para setDisplayMode");
                return;
            }

            var mode = c.Get("displayMode");
            var result = await _displayService.SetDisplayModeAsync(new SetDisplayModeRequest
            {
                Mode = mode
            }).ConfigureAwait(false);

            if (!result.Success)
            {
                _logger.LogWarning("Windows: modo de projeção '{Mode}' recusado ({Code})", mode, result.ErrorCode);
                return;
            }

            await BroadcastAsync().ConfigureAwait(false);
        }

        private async Task SetBrightnessAsync(ActionContext c)
        {
            if (_displayService == null)
            {
                _logger.LogWarning("Windows: serviço de display indisponível para setBrightness");
                return;
            }

            var monitorId = c.Get("monitorId", "all");
            if (!int.TryParse(c.Get("brightness", "70"), NumberStyles.Integer, CultureInfo.InvariantCulture, out var brightness))
            {
                _logger.LogWarning("Windows: brilho inválido '{Brightness}'", c.Get("brightness"));
                return;
            }

            var result = await _displayService.SetBrightnessAsync(new SetDisplayBrightnessRequest
            {
                MonitorId = monitorId,
                Brightness = brightness
            }).ConfigureAwait(false);

            if (!result.Success)
            {
                _logger.LogWarning("Windows: brilho '{Brightness}' em '{MonitorId}' recusado ({Code})", brightness, monitorId, result.ErrorCode);
            }
        }

        /// <summary>Opcoes do campo de monitor (acao windows/setBrightness).</summary>
        public static List<Actions.FieldOption> DisplayTargets(IDisplayControlService? displayService)
        {
            var list = new List<Actions.FieldOption>
            {
                new("all", L.T("Todos os monitores"))
            };
            if (displayService == null)
            {
                return list;
            }

            foreach (var display in displayService.GetState().Displays)
            {
                var suffix = display.SupportsBrightness ? "" : $" ({L.T("sem suporte a brilho")})";
                list.Add(new Actions.FieldOption(display.MonitorId, display.FriendlyName + suffix));
            }

            return list;
        }

        private async Task SetDefaultAudioAsync(ActionContext c)
        {
            var deviceId = c.Get("deviceId");
            if (deviceId.Length == 0)
            {
                _logger.LogWarning("Windows: trocar audio sem dispositivo");
                return;
            }

            var input = c.Get("deviceKind") == "input";
            var alt = c.Get("altDeviceId", None);
            var target = deviceId;
            // Alterna: se o principal ja e o padrao, vai para o outro.
            if (alt != None && alt.Length > 0 && DefaultAudioEndpoint.GetDefault(input) == deviceId)
                target = alt;

            try
            {
                DefaultAudioEndpoint.Set(target);
                _logger.LogInformation("Windows: dispositivo padrao de {Kind} trocado", input ? "entrada" : "saida");
            }
#pragma warning disable CA1031 // COM default device switch may fail if device was unplugged
            catch (Exception ex)
            {
                // Id de um dispositivo desconectado cai aqui.
                _logger.LogWarning(ex, "Windows: nao foi possivel trocar o dispositivo padrao");
            }
#pragma warning restore CA1031
            await BroadcastAsync();
        }

        /// <summary>Opcoes do campo de dispositivo.</summary>
        public static List<Actions.FieldOption> AudioDevices(bool input, bool optional)
        {
            var list = DefaultAudioEndpoint.List(input)
                .Select(d => new Actions.FieldOption(d.Id, d.Name))
                .ToList();
            if (optional) list.Insert(0, new Actions.FieldOption(None, L.T("Nenhum (só define o de cima)")));
            return list;
        }

        private async Task BroadcastAsync()
        {
            try { await _hub.Clients.All.SendAsync(StateEvent, GetState()); }
#pragma warning disable CA1031 // Best-effort SignalR broadcast
            catch (Exception ex)
            {
                Lib.Log.Debug(ex, "WindowsProvider: falha ao transmitir estado ({StateEvent})", StateEvent);
            }
#pragma warning restore CA1031
        }

        // ---- IMMNotificationClient: troca feita fora do deck (bandeja do Windows, outro app) ----

        public void OnDefaultDeviceChanged(DataFlow flow, Role role, string defaultDeviceId)
        {
            // O Windows avisa uma vez por papel; agrupa num envio so.
            _debounce?.Dispose();
            _debounce = new System.Threading.Timer(_ => _ = BroadcastAsync(), null, 300, Timeout.Infinite);
        }

        public void OnDeviceStateChanged(string deviceId, DeviceState newState) { }
        public void OnDeviceAdded(string pwstrDeviceId) { }
        public void OnDeviceRemoved(string deviceId) { }
        public void OnPropertyValueChanged(string pwstrDeviceId, PropertyKey key) { }

        public void Dispose()
        {
#pragma warning disable CA1031 // COM teardown unregister must remain non-throwing
            try { _enumerator?.UnregisterEndpointNotificationCallback(this); } catch { }
#pragma warning restore CA1031
            _enumerator?.Dispose();
            _debounce?.Dispose();
        }

        // ---- Win32 ----

        private static readonly IntPtr HwndBroadcast = new(0xffff);
        private const uint WmSysCommand = 0x0112;
        private static readonly UIntPtr ScMonitorPower = new(0xF170);

        // ExitWindowsEx precisa do privilegio de desligar para shutdown/reboot. Nao usa shutdown.exe.
        private const uint EwxLogoff = 0x00000000;
        private const uint EwxShutdown = 0x00000001;
        private const uint EwxReboot = 0x00000002;
        private const uint EwxForceIfHung = 0x00000010;
        private const uint EwxPowerOff = 0x00000008;
        private const uint ShutdownReasonPlanned = 0x80000000;
        private const uint TokenAdjustPrivileges = 0x0020;
        private const uint TokenQuery = 0x0008;
        private const uint SePrivilegeEnabled = 0x00000002;

        [StructLayout(LayoutKind.Sequential)]
        private struct LuidAndAttributes
        {
            public Luid Luid;
            public uint Attributes;
        }

        [StructLayout(LayoutKind.Sequential)]
        private struct TokenPrivileges
        {
            public uint PrivilegeCount;
            public LuidAndAttributes Privileges;
        }

        [LibraryImport("user32.dll", SetLastError = true)]
        [return: MarshalAs(UnmanagedType.Bool)]
        private static partial bool ExitWindowsEx(uint flags, uint reason);

        [LibraryImport("kernel32.dll")]
        private static partial IntPtr GetCurrentProcess();

        [LibraryImport("advapi32.dll", SetLastError = true)]
        [return: MarshalAs(UnmanagedType.Bool)]
        private static partial bool OpenProcessToken(IntPtr process, uint access, out IntPtr token);

        [LibraryImport("advapi32.dll", EntryPoint = "LookupPrivilegeValueW", SetLastError = true, StringMarshalling = StringMarshalling.Utf16)]
        [return: MarshalAs(UnmanagedType.Bool)]
        private static partial bool LookupPrivilegeValue(string? system, string name, out Luid luid);

        [LibraryImport("advapi32.dll", SetLastError = true)]
        [return: MarshalAs(UnmanagedType.Bool)]
        private static partial bool AdjustTokenPrivileges(
            IntPtr token,
            [MarshalAs(UnmanagedType.Bool)] bool disableAll,
            ref TokenPrivileges state,
            uint length,
            IntPtr previous,
            IntPtr returnLength);

        [LibraryImport("kernel32.dll", SetLastError = true)]
        [return: MarshalAs(UnmanagedType.Bool)]
        private static partial bool CloseHandle(IntPtr handle);

        [LibraryImport("powrprof.dll", SetLastError = true)]
        private static partial uint PowerSetActiveOverlayScheme(ref Guid overlay);

        /// <summary>
        /// Desliga ou reinicia pela API nativa. O chamador precisa ter confirmado a ação.
        /// </summary>
        internal static bool TryExitWindows(bool restart) => ExitWindows(restart);

        /// <summary>
        /// Encerra a sessão interativa atual (logoff) pela API nativa. Não exige SeShutdownPrivilege.
        /// </summary>
        internal static bool TryLogoff() => ExitWindowsEx(EwxLogoff | EwxForceIfHung, ShutdownReasonPlanned);

        private static bool ExitWindows(bool restart)
        {
            if (!EnableShutdownPrivilege()) return false;
            var flags = restart ? EwxReboot | EwxForceIfHung : EwxShutdown | EwxPowerOff | EwxForceIfHung;
            return ExitWindowsEx(flags, ShutdownReasonPlanned);
        }

        private static bool EnableShutdownPrivilege()
        {
            if (!OpenProcessToken(GetCurrentProcess(), TokenAdjustPrivileges | TokenQuery, out var token))
                return false;
            try
            {
                if (!LookupPrivilegeValue(null, "SeShutdownPrivilege", out var luid)) return false;
                var state = new TokenPrivileges
                {
                    PrivilegeCount = 1,
                    Privileges = new LuidAndAttributes { Luid = luid, Attributes = SePrivilegeEnabled },
                };
                return AdjustTokenPrivileges(token, false, ref state, 0, IntPtr.Zero, IntPtr.Zero);
            }
            finally
            {
                CloseHandle(token);
            }
        }
    }
}
