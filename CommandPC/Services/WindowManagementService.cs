using System;
using System.Collections.Generic;
using System.Diagnostics;
using System.Runtime.InteropServices;
using System.Text;

namespace Command.Services
{
    public sealed record DesktopWindowInfo(
        long Handle,
        string Title,
        string ProcessName,
        int ProcessId,
        bool IsMinimized,
        bool IsForeground);

    public interface IWindowManagementService
    {
        IReadOnlyList<DesktopWindowInfo> ListWindows();
        bool FocusWindow(long handle);
        bool MinimizeWindow(long handle);
        bool MaximizeWindow(long handle);
        bool CloseWindow(long handle);
    }

    /// <summary>
    /// Lista e controla janelas visíveis da área de trabalho do Windows via Win32
    /// (`EnumWindows`, `IsWindowVisible`, `GetWindowText`, `GetWindowThreadProcessId`,
    /// `IsIconic`, `GetForegroundWindow`, `ShowWindow`, `SetForegroundWindow`, `WM_CLOSE`).
    /// </summary>
    public sealed class WindowManagementService : IWindowManagementService
    {
        private const int SwMinimize = 6;
        private const int SwMaximize = 3;
        private const int SwRestore = 9;
        private const uint WmClose = 0x0010;

        public IReadOnlyList<DesktopWindowInfo> ListWindows()
        {
            if (!OperatingSystem.IsWindows())
                return Array.Empty<DesktopWindowInfo>();

            var foreground = GetForegroundWindow();
            var ownPid = Environment.ProcessId;
            var results = new List<DesktopWindowInfo>();

            EnumWindows((hWnd, lParam) =>
            {
                if (!IsWindowVisible(hWnd)) return true;

                var length = GetWindowTextLength(hWnd);
                if (length <= 0) return true;

                var sb = new StringBuilder(length + 1);
                _ = GetWindowText(hWnd, sb, sb.Capacity);
                var title = sb.ToString().Trim();
                if (string.IsNullOrEmpty(title)) return true;

                _ = GetWindowThreadProcessId(hWnd, out var pid);
                if (pid == 0 || (int)pid == ownPid) return true;

                var procName = ResolveProcessName((int)pid);
                results.Add(new DesktopWindowInfo(
                    Handle: hWnd.ToInt64(),
                    Title: title,
                    ProcessName: procName,
                    ProcessId: (int)pid,
                    IsMinimized: IsIconic(hWnd),
                    IsForeground: hWnd == foreground));
                return true;
            }, IntPtr.Zero);

            return results;
        }

        public bool FocusWindow(long handle)
        {
            if (!OperatingSystem.IsWindows() || handle == 0) return false;
            var hWnd = new IntPtr(handle);
            if (!IsWindow(hWnd)) return false;
            if (IsIconic(hWnd))
            {
                _ = ShowWindow(hWnd, SwRestore);
            }
            return SetForegroundWindow(hWnd);
        }

        public bool MinimizeWindow(long handle)
        {
            if (!OperatingSystem.IsWindows() || handle == 0) return false;
            var hWnd = new IntPtr(handle);
            if (!IsWindow(hWnd)) return false;
            return ShowWindow(hWnd, SwMinimize);
        }

        public bool MaximizeWindow(long handle)
        {
            if (!OperatingSystem.IsWindows() || handle == 0) return false;
            var hWnd = new IntPtr(handle);
            if (!IsWindow(hWnd)) return false;
            return ShowWindow(hWnd, SwMaximize);
        }

        public bool CloseWindow(long handle)
        {
            if (!OperatingSystem.IsWindows() || handle == 0) return false;
            var hWnd = new IntPtr(handle);
            if (!IsWindow(hWnd)) return false;
            return PostMessage(hWnd, WmClose, IntPtr.Zero, IntPtr.Zero);
        }

        private static string ResolveProcessName(int pid)
        {
            try
            {
                using var proc = Process.GetProcessById(pid);
                return proc.ProcessName;
            }
#pragma warning disable CA1031 // Process may exit or deny access under UAC
            catch (Exception)
            {
                return string.Empty;
            }
#pragma warning restore CA1031
        }

        private delegate bool EnumWindowsProc(IntPtr hWnd, IntPtr lParam);

        [DllImport("user32.dll")]
        private static extern bool EnumWindows(EnumWindowsProc lpEnumFunc, IntPtr lParam);

        [DllImport("user32.dll")]
        private static extern bool IsWindow(IntPtr hWnd);

        [DllImport("user32.dll")]
        private static extern bool IsWindowVisible(IntPtr hWnd);

        [DllImport("user32.dll", CharSet = CharSet.Unicode)]
        private static extern int GetWindowText(IntPtr hWnd, StringBuilder lpString, int nMaxCount);

        [DllImport("user32.dll", CharSet = CharSet.Unicode)]
        private static extern int GetWindowTextLength(IntPtr hWnd);

        [DllImport("user32.dll")]
        private static extern uint GetWindowThreadProcessId(IntPtr hWnd, out uint lpdwProcessId);

        [DllImport("user32.dll")]
        private static extern bool IsIconic(IntPtr hWnd);

        [DllImport("user32.dll")]
        private static extern IntPtr GetForegroundWindow();

        [DllImport("user32.dll")]
        private static extern bool ShowWindow(IntPtr hWnd, int nCmdShow);

        [DllImport("user32.dll")]
        private static extern bool SetForegroundWindow(IntPtr hWnd);

        [DllImport("user32.dll", SetLastError = true)]
        private static extern bool PostMessage(IntPtr hWnd, uint msg, IntPtr wParam, IntPtr lParam);
    }
}
