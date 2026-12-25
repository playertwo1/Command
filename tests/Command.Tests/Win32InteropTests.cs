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
        public void CentralizedWin32Methods_HaveSinglePInvokeDeclarationInCommandAssembly()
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

            var allMethods = types
                .SelectMany(t => t.GetMethods(BindingFlags.Public | BindingFlags.NonPublic | BindingFlags.Static | BindingFlags.DeclaredOnly))
                .ToList();

            var allLibraryImports = allMethods
                .Select(m => (Method: m, Attr: m.GetCustomAttribute<LibraryImportAttribute>()))
                .Where(x => x.Attr != null)
                .ToList();

            var allDllImports = allMethods
                .Select(m => (Method: m, Attr: m.GetCustomAttribute<DllImportAttribute>()))
                .Where(x => x.Attr != null)
                .ToList();

            foreach (string methodName in CentralizedWin32Methods)
            {
                var libMatches = allLibraryImports
                    .Where(x => MatchesWin32Method(x.Method.Name, x.Attr!.EntryPoint, methodName))
                    .ToList();

                Assert.Single(libMatches);
                Assert.Equal("Command.Interop", libMatches[0].Method.DeclaringType?.Namespace);

                // Ensure no stray [DllImport] (generated or hand-written) exists outside Command.Interop.
                var strayDllImports = allDllImports
                    .Where(x => MatchesWin32Method(x.Method.Name, x.Attr!.EntryPoint, methodName))
                    .Where(x => !string.Equals(x.Method.DeclaringType?.Namespace, "Command.Interop", StringComparison.Ordinal))
                    .ToList();

                Assert.Empty(strayDllImports);
            }
        }

        [Fact]
        public void CentralizedWin32Methods_HaveExpectedMarshalingAttributes()
        {
            AssertLibraryImport(typeof(Kernel32NativeMethods), "GetCurrentThreadId", "kernel32.dll", setLastError: false, expectBoolReturnMarshal: false);
            AssertLibraryImport(typeof(Kernel32NativeMethods), "WTSGetActiveConsoleSessionId", "kernel32.dll", setLastError: false, expectBoolReturnMarshal: false);

            AssertLibraryImport(typeof(Gdi32NativeMethods), "DeleteObject", "gdi32.dll", setLastError: true, expectBoolReturnMarshal: true);

            AssertLibraryImport(typeof(User32NativeMethods), "EnumDisplayMonitors", "user32.dll", setLastError: true, expectBoolReturnMarshal: true);
            var getMonitorInfo = AssertLibraryImport(typeof(User32NativeMethods), "GetMonitorInfo", "user32.dll", setLastError: true, expectBoolReturnMarshal: true);
            var getMonitorInfoAttr = getMonitorInfo.GetCustomAttribute<LibraryImportAttribute>()!;
            Assert.Equal("GetMonitorInfoW", getMonitorInfoAttr.EntryPoint);

            AssertLibraryImport(typeof(User32NativeMethods), "EnumWindows", "user32.dll", setLastError: true, expectBoolReturnMarshal: true);
            AssertLibraryImport(typeof(User32NativeMethods), "GetForegroundWindow", "user32.dll", setLastError: false, expectBoolReturnMarshal: false);
            AssertLibraryImport(typeof(User32NativeMethods), "GetWindowThreadProcessId", "user32.dll", setLastError: true, expectBoolReturnMarshal: false);

            var postThreadMessage = AssertLibraryImport(typeof(User32NativeMethods), "PostThreadMessage", "user32.dll", setLastError: true, expectBoolReturnMarshal: true);
            var postThreadMessageAttr = postThreadMessage.GetCustomAttribute<LibraryImportAttribute>()!;
            Assert.Equal("PostThreadMessageW", postThreadMessageAttr.EntryPoint);
            var parameters = postThreadMessage.GetParameters();
            Assert.Equal(4, parameters.Length);
            Assert.Equal(typeof(uint), parameters[0].ParameterType);
            Assert.Equal(typeof(uint), parameters[1].ParameterType);
        }

        private static bool MatchesWin32Method(string declaredName, string? entryPoint, string canonicalName)
        {
            if (string.Equals(declaredName, canonicalName, StringComparison.Ordinal) ||
                string.Equals(entryPoint, canonicalName, StringComparison.Ordinal))
            {
                return true;
            }

            return (canonicalName == "GetMonitorInfo" && string.Equals(entryPoint, "GetMonitorInfoW", StringComparison.Ordinal)) ||
                   (canonicalName == "PostThreadMessage" && string.Equals(entryPoint, "PostThreadMessageW", StringComparison.Ordinal));
        }

        private static MethodInfo AssertLibraryImport(
            Type declaringType,
            string methodName,
            string expectedDll,
            bool setLastError,
            bool expectBoolReturnMarshal)
        {
            var methods = declaringType
                .GetMethods(BindingFlags.NonPublic | BindingFlags.Public | BindingFlags.Static)
                .Where(m => string.Equals(m.Name, methodName, StringComparison.Ordinal) &&
                            m.GetCustomAttribute<LibraryImportAttribute>() != null)
                .ToList();

            var method = Assert.Single(methods);

            var attr = method.GetCustomAttribute<LibraryImportAttribute>();
            Assert.NotNull(attr);
            Assert.Equal(expectedDll, attr!.LibraryName);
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
