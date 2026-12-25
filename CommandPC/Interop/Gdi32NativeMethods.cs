using System;
using System.Runtime.InteropServices;

namespace Command.Interop
{
    internal static class Gdi32NativeMethods
    {
        [DllImport("gdi32.dll", SetLastError = true)]
        [return: MarshalAs(UnmanagedType.Bool)]
        internal static extern bool DeleteObject(IntPtr hObject);
    }
}
