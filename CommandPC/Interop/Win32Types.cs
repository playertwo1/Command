using System.Runtime.InteropServices;

namespace Command.Interop
{
    [StructLayout(LayoutKind.Sequential)]
    internal struct Luid
    {
        public uint LowPart;
        public int HighPart;
    }
}
