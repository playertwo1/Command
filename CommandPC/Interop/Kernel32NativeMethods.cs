using System;
using System.Runtime.InteropServices;

namespace Command.Interop
{
    internal static partial class Kernel32NativeMethods
    {
        [LibraryImport("kernel32.dll", SetLastError = false)]
        internal static partial uint GetCurrentThreadId();

        [LibraryImport("kernel32.dll", SetLastError = false)]
        internal static partial uint WTSGetActiveConsoleSessionId();

        [LibraryImport("kernel32.dll", EntryPoint = "GetModuleHandleW", StringMarshalling = StringMarshalling.Utf16, SetLastError = true)]
        internal static partial IntPtr GetModuleHandle(string? lpModuleName);
    }
}
