using System;
using System.Runtime.InteropServices;

namespace Command.Interop
{
    internal static partial class Gdi32NativeMethods
    {
        [LibraryImport("gdi32.dll", SetLastError = true)]
        [return: MarshalAs(UnmanagedType.Bool)]
        internal static partial bool DeleteObject(IntPtr hObject);
    }
}
