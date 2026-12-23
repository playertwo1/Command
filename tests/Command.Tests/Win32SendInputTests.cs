using System;
using System.Runtime.InteropServices;
using Command.Lib.Input;
using Xunit;

namespace Command.Tests
{
    public class Win32SendInputTests
    {
        [Fact]
        public void InputStructSize_MatchesNativeWin32Layout()
        {
            int expectedSize = IntPtr.Size == 8 ? 40 : 28;
            Assert.Equal(expectedSize, Marshal.SizeOf<Win32SendInput.INPUT>());
        }
    }
}
