using System;
using System.Runtime.InteropServices;
using System.Threading;

namespace Command.Services
{
    /// <summary>
    /// Modo privacidade do host: oculta a saída física via Windows Magnification API
    /// (curtain preta que não bloqueia a captura Desktop Duplication) e bloqueia entrada
    /// física local via hooks WH_KEYBOARD_LL / WH_MOUSE_LL permitindo entrada injetada
    /// remotamente (LLKHF_INJECTED / LLMHF_INJECTED).
    /// </summary>
    public sealed class HostPrivacyModeService : IHostPrivacyModeService
    {
        private readonly IRemoteControlSessionService _sessionService;
        private readonly IDesktopCaptureProvider _desktopCapture;
        private readonly IHostPrivacyModeNativeBackend _nativeBackend;
        private readonly TimeProvider _timeProvider;
        private readonly object _lock = new();

        private bool _enabled;
        private string? _activeDeviceId;
        private DateTimeOffset? _enabledAtUtc;
        private bool _curtainActive;
        private bool _inputLocked;
        private string? _lastError;
        private bool _disposed;

        public HostPrivacyModeService(
            IRemoteControlSessionService sessionService,
            IDesktopCaptureProvider desktopCapture,
            IHostPrivacyModeNativeBackend? nativeBackend = null,
            TimeProvider? timeProvider = null)
        {
            _sessionService = sessionService ?? throw new ArgumentNullException(nameof(sessionService));
            _desktopCapture = desktopCapture ?? throw new ArgumentNullException(nameof(desktopCapture));
            _nativeBackend = nativeBackend ?? new WindowsHostPrivacyModeNativeBackend();
            _timeProvider = timeProvider ?? TimeProvider.System;

            _sessionService.SessionChanged += OnSessionChanged;
            AppDomain.CurrentDomain.ProcessExit += OnProcessExit;
        }

        public HostPrivacyModeState GetState()
        {
            lock (_lock)
            {
                return BuildStateLocked();
            }
        }

        public HostPrivacyModeResult TrySetEnabled(bool enabled, string deviceId, string deviceRole)
        {
            if (string.IsNullOrWhiteSpace(deviceId))
            {
                return new HostPrivacyModeResult(
                    false,
                    GetState(),
                    "DEVICE_ID_REQUIRED",
                    "Identificador do dispositivo é obrigatório.");
            }

            if (string.Equals(deviceRole, "ViewerOnly", StringComparison.OrdinalIgnoreCase))
            {
                return new HostPrivacyModeResult(
                    false,
                    GetState(),
                    "INSUFFICIENT_DEVICE_ROLE",
                    "Dispositivos ViewerOnly não podem alterar o modo privacidade.");
            }

            if (!enabled)
            {
                lock (_lock)
                {
                    if (_enabled &&
                        !string.IsNullOrEmpty(_activeDeviceId) &&
                        !string.Equals(_activeDeviceId, deviceId, StringComparison.OrdinalIgnoreCase) &&
                        !string.Equals(deviceId, "local_admin", StringComparison.OrdinalIgnoreCase))
                    {
                        return new HostPrivacyModeResult(
                            false,
                            BuildStateLocked(),
                            "SESSION_OWNED_BY_ANOTHER_DEVICE",
                            "Apenas o dispositivo dono da sessão pode desativar o modo privacidade.");
                    }

                    DisableLocked();
                    return new HostPrivacyModeResult(true, BuildStateLocked());
                }
            }

            var sessionState = _desktopCapture.CheckSessionState();
            if (sessionState == DesktopSessionState.SessionLocked ||
                sessionState == DesktopSessionState.SecureDesktop ||
                sessionState == DesktopSessionState.NotInteractive)
            {
                return new HostPrivacyModeResult(
                    false,
                    GetState(),
                    "SESSION_LOCKED",
                    "Sessão do Windows bloqueada ou em área de trabalho segura.");
            }

            var activeSession = _sessionService.ActiveSession;
            if (activeSession == null)
            {
                return new HostPrivacyModeResult(
                    false,
                    GetState(),
                    "NO_ACTIVE_SESSION",
                    "Inicie uma sessão de controle remoto ativa antes de ativar o modo privacidade.");
            }

            if (!string.Equals(activeSession.DeviceId, deviceId, StringComparison.OrdinalIgnoreCase) &&
                !string.Equals(deviceId, "local_admin", StringComparison.OrdinalIgnoreCase))
            {
                return new HostPrivacyModeResult(
                    false,
                    GetState(),
                    "SESSION_OWNED_BY_ANOTHER_DEVICE",
                    "A sessão de controle remoto pertence a outro dispositivo.");
            }

            lock (_lock)
            {
                if (_disposed)
                {
                    return new HostPrivacyModeResult(
                        false,
                        BuildStateLocked(),
                        "PRIVACY_MODE_UNAVAILABLE",
                        "Serviço de modo privacidade encerrado.");
                }

                if (_enabled)
                {
                    _activeDeviceId = deviceId;
                    return new HostPrivacyModeResult(true, BuildStateLocked());
                }

                if (!_nativeBackend.IsSupported)
                {
                    _lastError = "Modo privacidade requer Windows com suporte à Magnification API.";
                    return new HostPrivacyModeResult(
                        false,
                        BuildStateLocked(),
                        "PRIVACY_MODE_UNAVAILABLE",
                        _lastError);
                }

                if (!_nativeBackend.TryEnableCurtainAndInputLock(out var errorMessage))
                {
                    _lastError = errorMessage ?? "Falha ao ativar cortina de privacidade e bloqueio de entrada.";
                    return new HostPrivacyModeResult(
                        false,
                        BuildStateLocked(),
                        "PRIVACY_MODE_UNAVAILABLE",
                        _lastError);
                }

                _enabled = true;
                _activeDeviceId = deviceId;
                _enabledAtUtc = _timeProvider.GetUtcNow();
                _curtainActive = true;
                _inputLocked = true;
                _lastError = null;
                return new HostPrivacyModeResult(true, BuildStateLocked());
            }
        }

        public void ForceDisable(string reason)
        {
            lock (_lock)
            {
                if (!_enabled && !_curtainActive && !_inputLocked)
                {
                    return;
                }

                Lib.Log.Info($"HostPrivacyMode: desativando automaticamente ({reason})");
                DisableLocked();
            }
        }

        private void OnSessionChanged(RemoteControlSession? session)
        {
            if (session == null)
            {
                ForceDisable("RemoteControlSessionEnded");
            }
        }

        private void OnProcessExit(object? sender, EventArgs e)
        {
            ForceDisable("ProcessExit");
        }

        private void DisableLocked()
        {
            try
            {
                _nativeBackend.DisableCurtainAndInputLock();
            }
#pragma warning disable CA1031 // Fail-safe teardown must never throw
            catch (Exception ex)
            {
                Lib.Log.Debug(ex, "HostPrivacyMode: erro durante teardown nativo");
            }
#pragma warning restore CA1031

            _enabled = false;
            _activeDeviceId = null;
            _enabledAtUtc = null;
            _curtainActive = false;
            _inputLocked = false;
        }

        private HostPrivacyModeState BuildStateLocked() => new(
            Enabled: _enabled,
            ActiveDeviceId: _activeDeviceId,
            EnabledAtUtc: _enabledAtUtc,
            CurtainActive: _curtainActive,
            InputLocked: _inputLocked,
            LastError: _lastError);

        public void Dispose()
        {
            lock (_lock)
            {
                if (_disposed)
                {
                    return;
                }
                _disposed = true;
                DisableLocked();
            }

            _sessionService.SessionChanged -= OnSessionChanged;
            AppDomain.CurrentDomain.ProcessExit -= OnProcessExit;
            _nativeBackend.Dispose();
        }
    }

    internal sealed partial class WindowsHostPrivacyModeNativeBackend : IHostPrivacyModeNativeBackend
    {
        private const int WH_KEYBOARD_LL = 13;
        private const int WH_MOUSE_LL = 14;
        private const uint LLKHF_INJECTED = 0x00000010;
        private const uint LLMHF_INJECTED = 0x00000001;
        private const uint WM_QUIT = 0x0012;
        private const uint WS_POPUP = 0x80000000;
        private const uint WS_CHILD = 0x40000000;
        private const uint WS_VISIBLE = 0x10000000;
        private const uint WS_EX_TOPMOST = 0x00000008;
        private const uint WS_EX_TRANSPARENT = 0x00000020;
        private const uint WS_EX_TOOLWINDOW = 0x00000080;
        private const uint WS_EX_LAYERED = 0x00080000;
        private const uint LWA_ALPHA = 0x00000002;
        private const int SM_XVIRTUALSCREEN = 76;
        private const int SM_YVIRTUALSCREEN = 77;
        private const int SM_CXVIRTUALSCREEN = 78;
        private const int SM_CYVIRTUALSCREEN = 79;

        [UnmanagedFunctionPointer(CallingConvention.StdCall)]
        private delegate IntPtr LowLevelHookProc(int nCode, IntPtr wParam, IntPtr lParam);

        private readonly object _sync = new();
        private Thread? _hookThread;
        private uint _hookThreadId;
        private IntPtr _keyboardHook;
        private IntPtr _mouseHook;
        private IntPtr _hostHwnd;
        private IntPtr _magHwnd;
        private LowLevelHookProc? _keyboardProc;
        private LowLevelHookProc? _mouseProc;
        private bool _active;

        public bool IsSupported => OperatingSystem.IsWindows();

        public bool TryEnableCurtainAndInputLock(out string? errorMessage)
        {
            errorMessage = null;
            if (!OperatingSystem.IsWindows())
            {
                errorMessage = "Modo privacidade suportado apenas no Windows.";
                return false;
            }

            lock (_sync)
            {
                if (_active)
                {
                    return true;
                }

                using var ready = new ManualResetEventSlim(false);
                bool initSuccess = false;
                string? initError = null;

                _hookThread = new Thread(() =>
                {
                    _hookThreadId = GetCurrentThreadId();
                    bool magInitialized = false;
                    try
                    {
                        magInitialized = MagInitialize();
                        if (!magInitialized)
                        {
                            initError = "Falha ao inicializar Windows Magnification API.";
                            ready.Set();
                            return;
                        }

                        int vx = GetSystemMetrics(SM_XVIRTUALSCREEN);
                        int vy = GetSystemMetrics(SM_YVIRTUALSCREEN);
                        int vw = Math.Max(1, GetSystemMetrics(SM_CXVIRTUALSCREEN));
                        int vh = Math.Max(1, GetSystemMetrics(SM_CYVIRTUALSCREEN));

                        _hostHwnd = CreateWindowExW(
                            WS_EX_TOPMOST | WS_EX_LAYERED | WS_EX_TRANSPARENT | WS_EX_TOOLWINDOW,
                            "Static",
                            "CommandPrivacyCurtain",
                            WS_POPUP | WS_VISIBLE,
                            vx,
                            vy,
                            vw,
                            vh,
                            IntPtr.Zero,
                            IntPtr.Zero,
                            IntPtr.Zero,
                            IntPtr.Zero);

                        if (_hostHwnd == IntPtr.Zero)
                        {
                            initError = "Falha ao criar janela da cortina de privacidade.";
                            ready.Set();
                            return;
                        }

                        SetLayeredWindowAttributes(_hostHwnd, 0, 255, LWA_ALPHA);

                        _magHwnd = CreateWindowExW(
                            0,
                            "Magnifier",
                            "CommandPrivacyMagnifier",
                            WS_CHILD | WS_VISIBLE,
                            0,
                            0,
                            vw,
                            vh,
                            _hostHwnd,
                            IntPtr.Zero,
                            IntPtr.Zero,
                            IntPtr.Zero);

                        if (_magHwnd != IntPtr.Zero)
                        {
                            var zeroColorEffect = new MAGCOLOREFFECT();
                            unsafe
                            {
                                zeroColorEffect.transform[24] = 1.0f;
                            }
                            MagSetColorEffect(_magHwnd, ref zeroColorEffect);
                        }

                        _keyboardProc = KeyboardHookCallback;
                        _mouseProc = MouseHookCallback;

                        IntPtr hMod = GetModuleHandleW(null);
                        _keyboardHook = SetWindowsHookExW(WH_KEYBOARD_LL, Marshal.GetFunctionPointerForDelegate(_keyboardProc), hMod, 0);
                        _mouseHook = SetWindowsHookExW(WH_MOUSE_LL, Marshal.GetFunctionPointerForDelegate(_mouseProc), hMod, 0);

                        if (_keyboardHook == IntPtr.Zero || _mouseHook == IntPtr.Zero)
                        {
                            initError = "Falha ao instalar bloqueio de entrada local (WH_KEYBOARD_LL/WH_MOUSE_LL).";
                            ready.Set();
                            return;
                        }

                        initSuccess = true;
                        ready.Set();

                        while (GetMessageW(out var msg, IntPtr.Zero, 0, 0) > 0)
                        {
                            TranslateMessage(ref msg);
                            DispatchMessageW(ref msg);
                        }
                    }
#pragma warning disable CA1031 // Guard Win32 message thread against unexpected exceptions
                    catch (Exception ex)
                    {
                        initError = ex.Message;
                        if (!ready.IsSet)
                        {
                            ready.Set();
                        }
                    }
#pragma warning restore CA1031
                    finally
                    {
                        if (_keyboardHook != IntPtr.Zero)
                        {
                            UnhookWindowsHookEx(_keyboardHook);
                            _keyboardHook = IntPtr.Zero;
                        }
                        if (_mouseHook != IntPtr.Zero)
                        {
                            UnhookWindowsHookEx(_mouseHook);
                            _mouseHook = IntPtr.Zero;
                        }
                        if (_magHwnd != IntPtr.Zero)
                        {
                            DestroyWindow(_magHwnd);
                            _magHwnd = IntPtr.Zero;
                        }
                        if (_hostHwnd != IntPtr.Zero)
                        {
                            DestroyWindow(_hostHwnd);
                            _hostHwnd = IntPtr.Zero;
                        }
                        if (magInitialized)
                        {
                            MagUninitialize();
                        }
                    }
                })
                {
                    IsBackground = true,
                    Name = "CommandHostPrivacyCurtain"
                };

                _hookThread.Start();
                if (!ready.Wait(TimeSpan.FromSeconds(3)) || !initSuccess)
                {
                    errorMessage = initError ?? "Tempo limite ao iniciar cortina de privacidade.";
                    StopThreadLocked();
                    return false;
                }

                _active = true;
                return true;
            }
        }

        public void DisableCurtainAndInputLock()
        {
            lock (_sync)
            {
                StopThreadLocked();
                _active = false;
            }
        }

        public void Dispose()
        {
            DisableCurtainAndInputLock();
        }

        private void StopThreadLocked()
        {
            if (_hookThreadId != 0 && OperatingSystem.IsWindows())
            {
                PostThreadMessageW(_hookThreadId, WM_QUIT, IntPtr.Zero, IntPtr.Zero);
            }

            if (_hookThread != null && _hookThread.IsAlive)
            {
                _hookThread.Join(TimeSpan.FromSeconds(2));
            }

            _hookThread = null;
            _hookThreadId = 0;
            _keyboardProc = null;
            _mouseProc = null;
        }

        private IntPtr KeyboardHookCallback(int nCode, IntPtr wParam, IntPtr lParam)
        {
            if (nCode >= 0 && lParam != IntPtr.Zero)
            {
                var info = Marshal.PtrToStructure<KBDLLHOOKSTRUCT>(lParam);
                if ((info.flags & LLKHF_INJECTED) == 0)
                {
                    return (IntPtr)1;
                }
            }

            return CallNextHookEx(_keyboardHook, nCode, wParam, lParam);
        }

        private IntPtr MouseHookCallback(int nCode, IntPtr wParam, IntPtr lParam)
        {
            if (nCode >= 0 && lParam != IntPtr.Zero)
            {
                var info = Marshal.PtrToStructure<MSLLHOOKSTRUCT>(lParam);
                if ((info.flags & LLMHF_INJECTED) == 0)
                {
                    return (IntPtr)1;
                }
            }

            return CallNextHookEx(_mouseHook, nCode, wParam, lParam);
        }

        [StructLayout(LayoutKind.Sequential)]
        private struct POINT
        {
            public int x;
            public int y;
        }

        [StructLayout(LayoutKind.Sequential)]
        private struct MSG
        {
            public IntPtr hwnd;
            public uint message;
            public IntPtr wParam;
            public IntPtr lParam;
            public uint time;
            public POINT pt;
        }

        [StructLayout(LayoutKind.Sequential)]
        private struct KBDLLHOOKSTRUCT
        {
            public uint vkCode;
            public uint scanCode;
            public uint flags;
            public uint time;
            public IntPtr dwExtraInfo;
        }

        [StructLayout(LayoutKind.Sequential)]
        private struct MSLLHOOKSTRUCT
        {
            public POINT pt;
            public uint mouseData;
            public uint flags;
            public uint time;
            public IntPtr dwExtraInfo;
        }

        [StructLayout(LayoutKind.Sequential)]
        private unsafe struct MAGCOLOREFFECT
        {
            public fixed float transform[25];
        }

        [LibraryImport("Magnification.dll", SetLastError = true)]
        [return: MarshalAs(UnmanagedType.Bool)]
        private static partial bool MagInitialize();

        [LibraryImport("Magnification.dll", SetLastError = true)]
        [return: MarshalAs(UnmanagedType.Bool)]
        private static partial bool MagUninitialize();

        [LibraryImport("Magnification.dll", SetLastError = true)]
        [return: MarshalAs(UnmanagedType.Bool)]
        private static partial bool MagSetColorEffect(IntPtr hwnd, ref MAGCOLOREFFECT pEffect);

        [LibraryImport("user32.dll", StringMarshalling = StringMarshalling.Utf16, SetLastError = true)]
        private static partial IntPtr CreateWindowExW(
            uint dwExStyle,
            string lpClassName,
            string lpWindowName,
            uint dwStyle,
            int x,
            int y,
            int nWidth,
            int nHeight,
            IntPtr hWndParent,
            IntPtr hMenu,
            IntPtr hInstance,
            IntPtr lpParam);

        [LibraryImport("user32.dll", SetLastError = true)]
        [return: MarshalAs(UnmanagedType.Bool)]
        private static partial bool SetLayeredWindowAttributes(IntPtr hwnd, uint crKey, byte bAlpha, uint dwFlags);

        [LibraryImport("user32.dll", SetLastError = true)]
        [return: MarshalAs(UnmanagedType.Bool)]
        private static partial bool DestroyWindow(IntPtr hWnd);

        [LibraryImport("user32.dll")]
        private static partial int GetSystemMetrics(int nIndex);

        [LibraryImport("user32.dll", SetLastError = true)]
        private static partial IntPtr SetWindowsHookExW(int idHook, IntPtr lpfn, IntPtr hMod, uint dwThreadId);

        [LibraryImport("user32.dll", SetLastError = true)]
        [return: MarshalAs(UnmanagedType.Bool)]
        private static partial bool UnhookWindowsHookEx(IntPtr hhk);

        [LibraryImport("user32.dll")]
        private static partial IntPtr CallNextHookEx(IntPtr hhk, int nCode, IntPtr wParam, IntPtr lParam);

        [LibraryImport("user32.dll")]
        private static partial int GetMessageW(out MSG lpMsg, IntPtr hWnd, uint wMsgFilterMin, uint wMsgFilterMax);

        [LibraryImport("user32.dll")]
        [return: MarshalAs(UnmanagedType.Bool)]
        private static partial bool TranslateMessage(ref MSG lpMsg);

        [LibraryImport("user32.dll")]
        private static partial IntPtr DispatchMessageW(ref MSG lpMsg);

        [LibraryImport("user32.dll", SetLastError = true)]
        [return: MarshalAs(UnmanagedType.Bool)]
        private static partial bool PostThreadMessageW(uint idThread, uint msg, IntPtr wParam, IntPtr lParam);

        [LibraryImport("kernel32.dll")]
        private static partial uint GetCurrentThreadId();

        [LibraryImport("kernel32.dll", StringMarshalling = StringMarshalling.Utf16, SetLastError = true)]
        private static partial IntPtr GetModuleHandleW(string? lpModuleName);
    }
}
