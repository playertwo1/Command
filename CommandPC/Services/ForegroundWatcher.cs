using System;
using System.Collections.Generic;
using System.Diagnostics;
using System.Linq;
using System.Runtime.InteropServices;
using System.Threading;
using System.Threading.Tasks;
using Command.Hubs;
using Microsoft.AspNetCore.SignalR;
using Microsoft.Extensions.Hosting;
using Microsoft.Extensions.Logging;

namespace Command.Services
{
    /// <summary>
    /// Troca de perfil pelo app em foco: observa a janela em primeiro plano e, quando o
    /// processo dela esta na lista AutoSwitchApps de um perfil, avisa os celulares
    /// (ReceiveAutoProfile). Quando o foco vai para um app sem perfil, avisa com profileId
    /// nulo e o celular volta para onde estava.
    ///
    /// Le o foco a cada 500 ms em vez de usar SetWinEventHook: o hook exige uma thread com
    /// laco de mensagens so para isso, e meio segundo de atraso nao se nota numa troca de
    /// perfil. Sem celular conectado, nao faz nada.
    /// </summary>
    public partial class ForegroundWatcher : BackgroundService
    {
        public const string Event = "ReceiveAutoProfile";

        private readonly IHubContext<DeckHub> _hub;
        private readonly StreamDeckConfigService _config;
        private readonly ILogger<ForegroundWatcher> _logger;

        private uint _lastPid;
        private string? _lastProcess;
        private string? _currentProfileId;

        public ForegroundWatcher(IHubContext<DeckHub> hub, StreamDeckConfigService config, ILogger<ForegroundWatcher> logger)
        {
            _hub = hub;
            _config = config;
            _logger = logger;
        }

        /// <summary>Estado atual, enviado a quem conecta.</summary>
        public string? CurrentProcess => _lastProcess;

        public object GetState() => new { profileId = _currentProfileId, app = _lastProcess };

        protected override async Task ExecuteAsync(CancellationToken stoppingToken)
        {
            var ownPid = (uint)Environment.ProcessId;
            while (!stoppingToken.IsCancellationRequested)
            {
                try
                {
                    if (DeckHub.ConnectedCount > 0)
                    {
                        var pid = ForegroundPid();
                        // A propria janela do Command (QR, avisos) nao conta como troca.
                        if (pid != 0 && pid != _lastPid && pid != ownPid)
                        {
                            _lastPid = pid;
                            _lastProcess = ProcessName(pid);
                            var profileId = Match(_config.GetProfilesSnapshot(), _lastProcess);
                            if (profileId != _currentProfileId)
                            {
                                _currentProfileId = profileId;
                                _logger.LogInformation("Perfil automatico: {App} -> {Profile}", _lastProcess, profileId ?? "(nenhum)");
                                await _hub.Clients.All.SendAsync(Event, GetState(), stoppingToken);
                            }
                        }
                    }
                }
                catch (Exception ex) when (ex is not OperationCanceledException)
                {
                    _logger.LogDebug(ex, "ForegroundWatcher");
                }

                try { await Task.Delay(500, stoppingToken); } catch (OperationCanceledException) { }
            }
        }

        /// <summary>Primeiro perfil cuja lista contem o processo (sem diferenciar maiusculas, com ou sem .exe).</summary>
        public static string? Match(IEnumerable<Models.DeckProfile> profiles, string? process)
        {
            if (string.IsNullOrEmpty(process)) return null;
            var name = Normalize(process);
            return profiles.FirstOrDefault(p => p.AutoSwitchApps?.Any(a => Normalize(a) == name) == true)?.Id;
        }

        private static string Normalize(string app)
        {
            var s = app.Trim();
            if (s.EndsWith(".exe", StringComparison.OrdinalIgnoreCase)) s = s[..^4];
            return s.ToLowerInvariant();
        }

        private static string? ProcessName(uint pid)
        {
            try
            {
                using var p = Process.GetProcessById((int)pid);
                return p.ProcessName;
            }
#pragma warning disable CA1031 // Foreground process may exit or deny access under UAC
            catch (Exception ex)
            {
                Lib.Log.Debug(ex, "ForegroundWatcher: falha ao ler processo em primeiro plano");
                return null;
            }
#pragma warning restore CA1031
        }

        private static uint ForegroundPid()
        {
            var hwnd = GetForegroundWindow();
            if (hwnd == IntPtr.Zero) return 0;
            GetWindowThreadProcessId(hwnd, out var pid);
            return pid;
        }

        /// <summary>Apps com janela visivel agora, para o editor sugerir.</summary>
        public static List<Actions.FieldOption> RunningApps()
        {
            var titles = new Dictionary<uint, string>();
            EnumWindowsProc callback = (hwnd, _) =>
            {
                if (!IsWindowVisible(hwnd)) return true;
                var length = GetWindowTextLength(hwnd);
                if (length == 0) return true;
                var buffer = new char[length + 1];
                var copied = GetWindowText(hwnd, buffer, buffer.Length);
                GetWindowThreadProcessId(hwnd, out var pid);
                titles.TryAdd(pid, copied > 0 ? new string(buffer, 0, copied) : string.Empty);
                return true;
            };
            EnumWindows(Marshal.GetFunctionPointerForDelegate(callback), IntPtr.Zero);
            GC.KeepAlive(callback);

            var ownPid = (uint)Environment.ProcessId;
            return titles
                .Where(t => t.Key != ownPid)
                .Select(t => (name: ProcessName(t.Key), title: t.Value))
                .Where(t => t.name != null && t.name != "explorer" && t.name != "TextInputHost" && t.name != "ApplicationFrameHost")
                .GroupBy(t => t.name!, StringComparer.OrdinalIgnoreCase)
                .Select(g => new Actions.FieldOption(g.Key, $"{g.Key} — {g.First().title}"))
                .OrderBy(o => o.Value, StringComparer.OrdinalIgnoreCase)
                .ToList();
        }

        [UnmanagedFunctionPointer(CallingConvention.StdCall)]
        [return: MarshalAs(UnmanagedType.Bool)]
        private delegate bool EnumWindowsProc(IntPtr hwnd, IntPtr lParam);

        [LibraryImport("user32.dll")]
        private static partial IntPtr GetForegroundWindow();

        [LibraryImport("user32.dll")]
        private static partial uint GetWindowThreadProcessId(IntPtr hWnd, out uint processId);

        [LibraryImport("user32.dll")]
        [return: MarshalAs(UnmanagedType.Bool)]
        private static partial bool EnumWindows(IntPtr callback, IntPtr lParam);

        [LibraryImport("user32.dll")]
        [return: MarshalAs(UnmanagedType.Bool)]
        private static partial bool IsWindowVisible(IntPtr hWnd);

        [LibraryImport("user32.dll", EntryPoint = "GetWindowTextW", StringMarshalling = StringMarshalling.Utf16)]
        private static partial int GetWindowText(IntPtr hWnd, Span<char> text, int count);

        [LibraryImport("user32.dll", EntryPoint = "GetWindowTextLengthW")]
        private static partial int GetWindowTextLength(IntPtr hWnd);
    }
}
