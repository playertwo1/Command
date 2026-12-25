using System.Runtime.InteropServices;

namespace Command.Interop
{
    internal static class Kernel32NativeMethods
    {
        [DllImport("kernel32.dll", SetLastError = false)]
        internal static extern uint GetCurrentThreadId();

        [DllImport("kernel32.dll", SetLastError = false)]
        internal static extern uint WTSGetActiveConsoleSessionId();
    }
}
