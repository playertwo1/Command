using System;
using System.Linq;
using System.Reflection;
using System.Runtime.InteropServices;
using Command.Interop;
using Xunit;

namespace Command.Tests
{
    public class Win32InteropTests
    {
        private static readonly string[] CentralizedWin32Methods =
        {
            "GetCurrentThreadId",
            "WTSGetActiveConsoleSessionId",
            "DeleteObject",
            "EnumDisplayMonitors",
            "GetMonitorInfo",
            "EnumWindows",
            "GetForegroundWindow",
            "GetWindowThreadProcessId",
            "PostThreadMessage",
        };

        [Fact]
        public void SharedStructs_MatchNativeWin32Layout()
        {
            Assert.Equal(16, Marshal.SizeOf<User32NativeMethods.RECT>());
            // DWORD cbSize (4) + RECT rcMonitor (16) + RECT rcWork (16) + DWORD dwFlags (4) + WCHAR szDevice[32] (64)
            Assert.Equal(104, Marshal.SizeOf<User32NativeMethods.MONITORINFOEX>());
        }

        [Fact]
        public void CentralizedWin32Methods_HaveSingleDllImportDeclarationInCommandAssembly()
        {
            var commandAssembly = typeof(User32NativeMethods).Assembly;
            Type[] types;
            try
            {
                types = commandAssembly.GetTypes();
            }
            catch (ReflectionTypeLoadException ex)
            {
                types = ex.Types.Where(t => t != null).Cast<Type>().ToArray();
            }

            var allDllImports = types
                .SelectMany(t => t.GetMethods(BindingFlags.Public | BindingFlags.NonPublic | BindingFlags.Static | BindingFlags.DeclaredOnly))
                .Select(m => (Method: m, Attr: m.GetCustomAttribute<DllImportAttribute>()))
                .Where(x => x.Attr != null)
                .ToList();

            foreach (string methodName in CentralizedWin32Methods)
            {
                var matches = allDllImports
                    .Where(x =>
                        string.Equals(x.Method.Name, methodName, StringComparison.Ordinal) ||
                        string.Equals(x.Attr!.EntryPoint, methodName, StringComparison.Ordinal) ||
                        (methodName == "GetMonitorInfo" && string.Equals(x.Attr!.EntryPoint, "GetMonitorInfoW", StringComparison.Ordinal)))
                    .ToList();

                Assert.Single(matches);
                Assert.Equal("Command.Interop", matches[0].Method.DeclaringType?.Namespace);
            }
        }

        [Fact]
        public void CentralizedWin32Methods_HaveExpectedMarshalingAttributes()
        {
            AssertDllImport(typeof(Kernel32NativeMethods), "GetCurrentThreadId", "kernel32.dll", setLastError: false, expectBoolReturnMarshal: false);
            AssertDllImport(typeof(Kernel32NativeMethods), "WTSGetActiveConsoleSessionId", "kernel32.dll", setLastError: false, expectBoolReturnMarshal: false);

            AssertDllImport(typeof(Gdi32NativeMethods), "DeleteObject", "gdi32.dll", setLastError: true, expectBoolReturnMarshal: true);

            AssertDllImport(typeof(User32NativeMethods), "EnumDisplayMonitors", "user32.dll", setLastError: true, expectBoolReturnMarshal: true);
            var getMonitorInfo = AssertDllImport(typeof(User32NativeMethods), "GetMonitorInfo", "user32.dll", setLastError: true, expectBoolReturnMarshal: true);
            var getMonitorInfoAttr = getMonitorInfo.GetCustomAttribute<DllImportAttribute>()!;
            Assert.Equal("GetMonitorInfoW", getMonitorInfoAttr.EntryPoint);
            Assert.Equal(CharSet.Unicode, getMonitorInfoAttr.CharSet);

            AssertDllImport(typeof(User32NativeMethods), "EnumWindows", "user32.dll", setLastError: true, expectBoolReturnMarshal: true);
            AssertDllImport(typeof(User32NativeMethods), "GetForegroundWindow", "user32.dll", setLastError: false, expectBoolReturnMarshal: false);
            AssertDllImport(typeof(User32NativeMethods), "GetWindowThreadProcessId", "user32.dll", setLastError: true, expectBoolReturnMarshal: false);

            var postThreadMessage = AssertDllImport(typeof(User32NativeMethods), "PostThreadMessage", "user32.dll", setLastError: true, expectBoolReturnMarshal: true);
            var parameters = postThreadMessage.GetParameters();
            Assert.Equal(4, parameters.Length);
            Assert.Equal(typeof(uint), parameters[0].ParameterType);
            Assert.Equal(typeof(uint), parameters[1].ParameterType);
        }

        private static MethodInfo AssertDllImport(
            Type declaringType,
            string methodName,
            string expectedDll,
            bool setLastError,
            bool expectBoolReturnMarshal)
        {
            var method = declaringType.GetMethod(methodName, BindingFlags.NonPublic | BindingFlags.Public | BindingFlags.Static);
            Assert.NotNull(method);

            var attr = method!.GetCustomAttribute<DllImportAttribute>();
            Assert.NotNull(attr);
            Assert.Equal(expectedDll, attr!.Value);
            Assert.Equal(setLastError, attr.SetLastError);

            if (expectBoolReturnMarshal)
            {
                var marshalAs = method.ReturnParameter.GetCustomAttribute<MarshalAsAttribute>();
                Assert.NotNull(marshalAs);
                Assert.Equal(UnmanagedType.Bool, marshalAs!.Value);
            }

            return method;
        }
    }
}
