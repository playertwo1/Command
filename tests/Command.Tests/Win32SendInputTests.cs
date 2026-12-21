using System;
using System.Runtime.InteropServices;
using Command.Lib.Input;
using Xunit;

namespace Command.Tests
{
    public class Win32SendInputTests
    {
        [Fact]
        public void InputStructSize_MatchesNativeWin32Size()
        {
            int expectedSize = Environment.Is64BitProcess ? 40 : 28;
            Assert.Equal(expectedSize, Marshal.SizeOf<Win32SendInput.INPUT>());
        }

        [Fact]
        public void InputUnion_OverlaysMouseAndKeyboardAtOffsetZero()
        {
            Assert.Equal(IntPtr.Zero, Marshal.OffsetOf<Win32SendInput.InputUnion>(nameof(Win32SendInput.InputUnion.mi)));
            Assert.Equal(IntPtr.Zero, Marshal.OffsetOf<Win32SendInput.InputUnion>(nameof(Win32SendInput.InputUnion.ki)));
            Assert.Equal(0u, Win32SendInput.INPUT_MOUSE);
            Assert.Equal(1u, Win32SendInput.INPUT_KEYBOARD);
        }
    }
}
