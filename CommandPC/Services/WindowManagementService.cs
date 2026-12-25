using System;
using System.Collections.Generic;
using System.Diagnostics;
using System.Linq;
using System.Runtime.InteropServices;
using Command.Models;
using Microsoft.Extensions.Logging;
using Microsoft.Extensions.Logging.Abstractions;

namespace Command.Services
{
    public interface IWin32WindowBackend
    {
        IReadOnlyList<IntPtr> EnumerateTopLevelWindows();
        bool IsWindow(IntPtr hWnd);
        bool IsWindowVisible(IntPtr hWnd);
        bool IsIconic(IntPtr hWnd);
        IntPtr GetForegroundWindow();
        string GetWindowText(IntPtr hWnd);
        uint GetWindowProcessId(IntPtr hWnd);
        string? GetProcessName(uint processId);
        bool ShowWindow(IntPtr hWnd, int cmdShow);
        bool SetForegroundWindow(IntPtr hWnd);
        bool PostCloseMessage(IntPtr hWnd);
        uint GetCurrentProcessId();
    }

    public sealed partial class Win32WindowBackend : IWin32WindowBackend
    {
        private const uint WmClose = 0x0010;

        public IReadOnlyList<IntPtr> EnumerateTopLevelWindows()
        {
            var handles = new List<IntPtr>();
            EnumWindowsProc callback = (hWnd, _) =>
            {
                handles.Add(hWnd);
                return true;
            };
            EnumWindows(Marshal.GetFunctionPointerForDelegate(callback), IntPtr.Zero);
            GC.KeepAlive(callback);
            return handles;
        }

        public bool IsWindow(IntPtr hWnd) => NativeIsWindow(hWnd);

        public bool IsWindowVisible(IntPtr hWnd) => NativeIsWindowVisible(hWnd);

        public bool IsIconic(IntPtr hWnd) => NativeIsIconic(hWnd);

        public IntPtr GetForegroundWindow() => NativeGetForegroundWindow();

        public string GetWindowText(IntPtr hWnd)
        {
            var length = NativeGetWindowTextLength(hWnd);
            if (length <= 0)
            {
                return string.Empty;
            }

            var buffer = new char[length + 1];
            var copied = NativeGetWindowText(hWnd, buffer, buffer.Length);
            return copied > 0 ? new string(buffer, 0, copied) : string.Empty;
        }

        public uint GetWindowProcessId(IntPtr hWnd)
        {
            NativeGetWindowThreadProcessId(hWnd, out var pid);
            return pid;
        }

        public string? GetProcessName(uint processId)
        {
            if (processId == 0)
            {
                return null;
            }

            try
            {
                using var process = Process.GetProcessById((int)processId);
                return process.ProcessName;
            }
#pragma warning disable CA1031 // Process may exit or deny access under UAC
            catch (Exception ex)
            {
                Lib.Log.Debug(ex, "WindowManagementService: falha ao ler nome do processo {Pid}", processId);
                return null;
            }
#pragma warning restore CA1031
        }

        public bool ShowWindow(IntPtr hWnd, int cmdShow) => NativeShowWindow(hWnd, cmdShow);

        public bool SetForegroundWindow(IntPtr hWnd) => NativeSetForegroundWindow(hWnd);

        public bool PostCloseMessage(IntPtr hWnd) => NativePostMessage(hWnd, WmClose, IntPtr.Zero, IntPtr.Zero);

        public uint GetCurrentProcessId() => (uint)Environment.ProcessId;

        [UnmanagedFunctionPointer(CallingConvention.StdCall)]
        [return: MarshalAs(UnmanagedType.Bool)]
        private delegate bool EnumWindowsProc(IntPtr hWnd, IntPtr lParam);

        [LibraryImport("user32.dll")]
        [return: MarshalAs(UnmanagedType.Bool)]
        private static partial bool EnumWindows(IntPtr callback, IntPtr lParam);

        [LibraryImport("user32.dll", EntryPoint = "IsWindow")]
        [return: MarshalAs(UnmanagedType.Bool)]
        private static partial bool NativeIsWindow(IntPtr hWnd);

        [LibraryImport("user32.dll", EntryPoint = "IsWindowVisible")]
        [return: MarshalAs(UnmanagedType.Bool)]
        private static partial bool NativeIsWindowVisible(IntPtr hWnd);

        [LibraryImport("user32.dll", EntryPoint = "IsIconic")]
        [return: MarshalAs(UnmanagedType.Bool)]
        private static partial bool NativeIsIconic(IntPtr hWnd);

        [LibraryImport("user32.dll", EntryPoint = "GetForegroundWindow")]
        private static partial IntPtr NativeGetForegroundWindow();

        [LibraryImport("user32.dll", EntryPoint = "GetWindowThreadProcessId")]
        private static partial uint NativeGetWindowThreadProcessId(IntPtr hWnd, out uint processId);

        [LibraryImport("user32.dll", EntryPoint = "GetWindowTextW", StringMarshalling = StringMarshalling.Utf16)]
        private static partial int NativeGetWindowText(IntPtr hWnd, Span<char> text, int count);

        [LibraryImport("user32.dll", EntryPoint = "GetWindowTextLengthW")]
        private static partial int NativeGetWindowTextLength(IntPtr hWnd);

        [LibraryImport("user32.dll", EntryPoint = "ShowWindow")]
        [return: MarshalAs(UnmanagedType.Bool)]
        private static partial bool NativeShowWindow(IntPtr hWnd, int nCmdShow);

        [LibraryImport("user32.dll", EntryPoint = "SetForegroundWindow")]
        [return: MarshalAs(UnmanagedType.Bool)]
        private static partial bool NativeSetForegroundWindow(IntPtr hWnd);

        [LibraryImport("user32.dll", EntryPoint = "PostMessageW")]
        [return: MarshalAs(UnmanagedType.Bool)]
        private static partial bool NativePostMessage(IntPtr hWnd, uint msg, IntPtr wParam, IntPtr lParam);
    }

    public sealed class WindowManagementService : IWindowManagementService
    {
        public const string ActionFocus = "focus";
        public const string ActionMinimize = "minimize";
        public const string ActionMaximize = "maximize";
        public const string ActionClose = "close";

        public const string ErrorInvalidAction = "INVALID_ACTION";
        public const string ErrorConfirmationRequired = "CONFIRMATION_REQUIRED";
        public const string ErrorWindowNotFound = "WINDOW_NOT_FOUND";
        public const string ErrorWindowActionFailed = "WINDOW_ACTION_FAILED";

        private const int SwMaximize = 3;
        private const int SwMinimize = 6;
        private const int SwRestore = 9;

        private static readonly HashSet<string> AllowedActions = new(StringComparer.OrdinalIgnoreCase)
        {
            ActionFocus,
            ActionMinimize,
            ActionMaximize,
            ActionClose
        };

        private static readonly HashSet<string> IgnoredProcessNames = new(StringComparer.OrdinalIgnoreCase)
        {
            "TextInputHost"
        };

        private static readonly HashSet<string> IgnoredWindowTitles = new(StringComparer.OrdinalIgnoreCase)
        {
            "Program Manager"
        };

        private readonly IWin32WindowBackend _backend;
        private readonly ILogger<WindowManagementService> _logger;

        public WindowManagementService(ILogger<WindowManagementService>? logger = null)
            : this(new Win32WindowBackend(), logger)
        {
        }

        public WindowManagementService(
            IWin32WindowBackend backend,
            ILogger<WindowManagementService>? logger = null)
        {
            _backend = backend ?? throw new ArgumentNullException(nameof(backend));
            _logger = logger ?? NullLogger<WindowManagementService>.Instance;
        }

        public IReadOnlyList<DesktopWindowDto> ListWindows()
        {
            var ownPid = _backend.GetCurrentProcessId();
            var foregroundHwnd = _backend.GetForegroundWindow();
            var results = new List<DesktopWindowDto>();

            foreach (var hWnd in _backend.EnumerateTopLevelWindows())
            {
                if (hWnd == IntPtr.Zero || !_backend.IsWindowVisible(hWnd))
                {
                    continue;
                }

                var title = _backend.GetWindowText(hWnd)?.Trim();
                if (string.IsNullOrWhiteSpace(title) || IgnoredWindowTitles.Contains(title))
                {
                    continue;
                }

                var pid = _backend.GetWindowProcessId(hWnd);
                if (pid == 0 || pid == ownPid)
                {
                    continue;
                }

                var processName = _backend.GetProcessName(pid);
                if (string.IsNullOrWhiteSpace(processName) || IgnoredProcessNames.Contains(processName))
                {
                    continue;
                }

                results.Add(new DesktopWindowDto
                {
                    Handle = hWnd.ToInt64(),
                    Title = title,
                    ProcessName = processName,
                    ProcessId = unchecked((int)pid),
                    IsFocused = hWnd == foregroundHwnd,
                    IsMinimized = _backend.IsIconic(hWnd)
                });
            }

            return results
                .OrderByDescending(w => w.IsFocused)
                .ThenBy(w => w.IsMinimized)
                .ThenBy(w => w.Title, StringComparer.OrdinalIgnoreCase)
                .ToList();
        }

        public WindowActionResultDto ExecuteAction(long handle, WindowActionRequest request)
        {
            var rawAction = request?.Action?.Trim() ?? string.Empty;
            var normalizedAction = rawAction.ToLowerInvariant();

            if (string.IsNullOrEmpty(normalizedAction) || !AllowedActions.Contains(normalizedAction))
            {
                return new WindowActionResultDto
                {
                    Success = false,
                    Handle = handle,
                    Action = rawAction,
                    ErrorCode = ErrorInvalidAction,
                    ErrorMessage = $"Ação de janela inválida: '{rawAction}'. Ações permitidas: focus, minimize, maximize, close."
                };
            }

            if (normalizedAction == ActionClose && !request!.Confirmed)
            {
                return new WindowActionResultDto
                {
                    Success = false,
                    Handle = handle,
                    Action = normalizedAction,
                    ErrorCode = ErrorConfirmationRequired,
                    ErrorMessage = "Confirmação explícita (confirmed=true) é obrigatória para fechar uma janela."
                };
            }

            if (handle <= 0)
            {
                return NotFoundResult(handle, normalizedAction);
            }

            var hWnd = new IntPtr(handle);
            if (!_backend.IsWindow(hWnd) || !_backend.IsWindowVisible(hWnd))
            {
                return NotFoundResult(handle, normalizedAction);
            }

            var ownPid = _backend.GetCurrentProcessId();
            var pid = _backend.GetWindowProcessId(hWnd);
            if (pid == 0 || pid == ownPid)
            {
                return NotFoundResult(handle, normalizedAction);
            }

            bool executed;
            switch (normalizedAction)
            {
                case ActionFocus:
                    if (_backend.IsIconic(hWnd))
                    {
                        _backend.ShowWindow(hWnd, SwRestore);
                    }
                    executed = _backend.SetForegroundWindow(hWnd);
                    break;
                case ActionMinimize:
                    executed = _backend.ShowWindow(hWnd, SwMinimize);
                    break;
                case ActionMaximize:
                    executed = _backend.ShowWindow(hWnd, SwMaximize);
                    break;
                case ActionClose:
                    executed = _backend.PostCloseMessage(hWnd);
                    break;
                default:
                    executed = false;
                    break;
            }

            if (!executed)
            {
                _logger.LogWarning(
                    "Falha ao executar ação '{Action}' na janela {Handle} (possível janela elevada UAC ou sessão bloqueada).",
                    normalizedAction,
                    handle);
                return new WindowActionResultDto
                {
                    Success = false,
                    Handle = handle,
                    Action = normalizedAction,
                    ErrorCode = ErrorWindowActionFailed,
                    ErrorMessage = "O Windows recusou a ação nesta janela (ela pode estar elevada por UAC ou a sessão pode estar bloqueada)."
                };
            }

            return new WindowActionResultDto
            {
                Success = true,
                Handle = handle,
                Action = normalizedAction
            };
        }

        private static WindowActionResultDto NotFoundResult(long handle, string action)
        {
            return new WindowActionResultDto
            {
                Success = false,
                Handle = handle,
                Action = action,
                ErrorCode = ErrorWindowNotFound,
                ErrorMessage = $"Janela '{handle}' não encontrada ou já encerrada."
            };
        }
    }
}
