using System;
using System.Linq;
using System.Reflection;
using System.Runtime.CompilerServices;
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
            "IsWindowVisible",
            "GetWindowText",
            "GetWindowTextLength",
            "SetForegroundWindow",
            "LockWorkStation",
            "SendMessageTimeout",
            "GetNumberOfPhysicalMonitorsFromHMONITOR",
            "GetPhysicalMonitorsFromHMONITOR",
            "DestroyPhysicalMonitors",
            "GetMonitorBrightness",
            "SetMonitorBrightness",
            "SetSuspendState",
        };

        [Fact]
        public void SharedStructs_MatchNativeWin32Layout()
        {
            Assert.Equal(16, Marshal.SizeOf<User32NativeMethods.RECT>());
            // DWORD cbSize (4) + RECT rcMonitor (16) + RECT rcWork (16) + DWORD dwFlags (4) + WCHAR szDevice[32] (64)
            Assert.Equal(104, Marshal.SizeOf<User32NativeMethods.MONITORINFOEX>());
            // HANDLE hPhysicalMonitor (IntPtr.Size) + WCHAR szPhysicalMonitorDescription[128] (256), padded to pointer alignment
            Assert.Equal(IntPtr.Size + 256, Marshal.SizeOf<Dxva2NativeMethods.PHYSICAL_MONITOR>());
            // DWORD LowPart (4) + LONG HighPart (4)
            Assert.Equal(8, Marshal.SizeOf<Luid>());
        }

        [Fact]
        public void CentralizedWin32Methods_HaveSinglePInvokeDeclarationInCommandAssembly()
        {
            var commandAssembly = typeof(User32NativeMethods).Assembly;
            var allMethods = GetAssemblyStaticMethods(commandAssembly);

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
        public void CommandAssembly_HasNoDuplicateWin32PInvokeEntryPoints()
        {
            var commandAssembly = typeof(User32NativeMethods).Assembly;
            var allMethods = GetAssemblyStaticMethods(commandAssembly);

            var libraryImports = allMethods
                .Select(m => (Method: m, Attr: m.GetCustomAttribute<LibraryImportAttribute>()))
                .Where(x => x.Attr != null)
                .Select(x => (
                    Library: x.Attr!.LibraryName.ToLowerInvariant(),
                    EntryPoint: (string.IsNullOrWhiteSpace(x.Attr.EntryPoint) ? x.Method.Name : x.Attr.EntryPoint!).ToLowerInvariant(),
                    Owner: $"{x.Method.DeclaringType?.FullName}.{x.Method.Name}"))
                .ToList();

            var handWrittenDllImports = allMethods
                .Where(m => m.GetCustomAttribute<LibraryImportAttribute>() == null)
                .Where(m => !IsCompilerGeneratedStub(m))
                .Select(m => (Method: m, Attr: m.GetCustomAttribute<DllImportAttribute>()))
                .Where(x => x.Attr != null)
                .Select(x => (
                    Library: x.Attr!.Value.ToLowerInvariant(),
                    EntryPoint: (string.IsNullOrWhiteSpace(x.Attr.EntryPoint) ? x.Method.Name : x.Attr.EntryPoint!).ToLowerInvariant(),
                    Owner: $"{x.Method.DeclaringType?.FullName}.{x.Method.Name}"))
                .ToList();

            var duplicates = libraryImports
                .Concat(handWrittenDllImports)
                .GroupBy(x => (x.Library, x.EntryPoint))
                .Where(g => g.Count() > 1)
                .Select(g => $"{g.Key.Library}!{g.Key.EntryPoint}: {string.Join(", ", g.Select(x => x.Owner))}")
                .ToList();

            Assert.True(
                duplicates.Count == 0,
                "Duplicate Win32 P/Invoke entry points detected:\n" + string.Join("\n", duplicates));
        }

        [Fact]
        public void CentralizedWin32Methods_HaveExpectedMarshalingAttributes()
        {
            AssertLibraryImport(typeof(Kernel32NativeMethods), "GetCurrentThreadId", "kernel32.dll", setLastError: false, expectBoolReturnMarshal: false);
            AssertLibraryImport(typeof(Kernel32NativeMethods), "WTSGetActiveConsoleSessionId", "kernel32.dll", setLastError: false, expectBoolReturnMarshal: false);

            AssertLibraryImport(typeof(Gdi32NativeMethods), "DeleteObject", "gdi32.dll", setLastError: true, expectBoolReturnMarshal: true);

            AssertLibraryImport(typeof(User32NativeMethods), "EnumDisplayMonitors", "user32.dll", setLastError: true, expectBoolReturnMarshal: true);
            var getMonitorInfo = AssertLibraryImport(typeof(User32NativeMethods), "GetMonitorInfo", "user32.dll", setLastError: true, expectBoolReturnMarshal: true);
            Assert.Equal("GetMonitorInfoW", getMonitorInfo.GetCustomAttribute<LibraryImportAttribute>()!.EntryPoint);

            AssertLibraryImport(typeof(User32NativeMethods), "EnumWindows", "user32.dll", setLastError: true, expectBoolReturnMarshal: true);
            AssertLibraryImport(typeof(User32NativeMethods), "GetForegroundWindow", "user32.dll", setLastError: false, expectBoolReturnMarshal: false);
            AssertLibraryImport(typeof(User32NativeMethods), "GetWindowThreadProcessId", "user32.dll", setLastError: true, expectBoolReturnMarshal: false);

            var postThreadMessage = AssertLibraryImport(typeof(User32NativeMethods), "PostThreadMessage", "user32.dll", setLastError: true, expectBoolReturnMarshal: true);
            Assert.Equal("PostThreadMessageW", postThreadMessage.GetCustomAttribute<LibraryImportAttribute>()!.EntryPoint);
            var ptmParams = postThreadMessage.GetParameters();
            Assert.Equal(4, ptmParams.Length);
            Assert.Equal(typeof(uint), ptmParams[0].ParameterType);
            Assert.Equal(typeof(uint), ptmParams[1].ParameterType);

            AssertLibraryImport(typeof(User32NativeMethods), "IsWindowVisible", "user32.dll", setLastError: false, expectBoolReturnMarshal: true);

            var getWindowText = AssertLibraryImport(typeof(User32NativeMethods), "GetWindowText", "user32.dll", setLastError: false, expectBoolReturnMarshal: false);
            var getWindowTextAttr = getWindowText.GetCustomAttribute<LibraryImportAttribute>()!;
            Assert.Equal("GetWindowTextW", getWindowTextAttr.EntryPoint);
            Assert.Equal(StringMarshalling.Utf16, getWindowTextAttr.StringMarshalling);

            var getWindowTextLength = AssertLibraryImport(typeof(User32NativeMethods), "GetWindowTextLength", "user32.dll", setLastError: false, expectBoolReturnMarshal: false);
            Assert.Equal("GetWindowTextLengthW", getWindowTextLength.GetCustomAttribute<LibraryImportAttribute>()!.EntryPoint);

            AssertLibraryImport(typeof(User32NativeMethods), "SetForegroundWindow", "user32.dll", setLastError: false, expectBoolReturnMarshal: true);
            AssertLibraryImport(typeof(User32NativeMethods), "LockWorkStation", "user32.dll", setLastError: true, expectBoolReturnMarshal: true);

            var sendMessageTimeout = AssertLibraryImport(typeof(User32NativeMethods), "SendMessageTimeout", "user32.dll", setLastError: true, expectBoolReturnMarshal: false);
            Assert.Equal("SendMessageTimeoutW", sendMessageTimeout.GetCustomAttribute<LibraryImportAttribute>()!.EntryPoint);
            var smtParams = sendMessageTimeout.GetParameters();
            Assert.Equal(7, smtParams.Length);
            Assert.Equal(typeof(UIntPtr), smtParams[2].ParameterType);
            Assert.Equal(typeof(UIntPtr).MakeByRefType(), smtParams[6].ParameterType);

            AssertLibraryImport(typeof(Dxva2NativeMethods), "GetNumberOfPhysicalMonitorsFromHMONITOR", "dxva2.dll", setLastError: true, expectBoolReturnMarshal: true);
            AssertLibraryImport(typeof(Dxva2NativeMethods), "GetPhysicalMonitorsFromHMONITOR", "dxva2.dll", setLastError: true, expectBoolReturnMarshal: true);
            AssertLibraryImport(typeof(Dxva2NativeMethods), "DestroyPhysicalMonitors", "dxva2.dll", setLastError: true, expectBoolReturnMarshal: true);
            AssertLibraryImport(typeof(Dxva2NativeMethods), "GetMonitorBrightness", "dxva2.dll", setLastError: true, expectBoolReturnMarshal: true);
            AssertLibraryImport(typeof(Dxva2NativeMethods), "SetMonitorBrightness", "dxva2.dll", setLastError: true, expectBoolReturnMarshal: true);

            AssertLibraryImport(typeof(PowrprofNativeMethods), "SetSuspendState", "powrprof.dll", setLastError: true, expectBoolReturnMarshal: true);
        }

        private static MethodInfo[] GetAssemblyStaticMethods(Assembly assembly)
        {
            Type[] types;
            try
            {
                types = assembly.GetTypes();
            }
            catch (ReflectionTypeLoadException ex)
            {
                types = ex.Types.Where(t => t != null).Cast<Type>().ToArray();
            }

            return types
                .SelectMany(t => t.GetMethods(BindingFlags.Public | BindingFlags.NonPublic | BindingFlags.Static | BindingFlags.DeclaredOnly))
                .ToArray();
        }

        private static bool IsCompilerGeneratedStub(MethodInfo method)
        {
            if (method.GetCustomAttribute<CompilerGeneratedAttribute>() != null ||
                method.DeclaringType?.GetCustomAttribute<CompilerGeneratedAttribute>() != null)
            {
                return true;
            }

            // [LibraryImport] source generator emits local function P/Invoke stubs named "<MethodName>g____PInvoke|..."
            return method.Name.Contains("____PInvoke", StringComparison.Ordinal);
        }

        private static bool MatchesWin32Method(string declaredName, string? entryPoint, string canonicalName)
        {
            if (string.Equals(declaredName, canonicalName, StringComparison.Ordinal) ||
                string.Equals(entryPoint, canonicalName, StringComparison.Ordinal))
            {
                return true;
            }

            return (canonicalName == "GetMonitorInfo" && string.Equals(entryPoint, "GetMonitorInfoW", StringComparison.Ordinal)) ||
                   (canonicalName == "PostThreadMessage" && string.Equals(entryPoint, "PostThreadMessageW", StringComparison.Ordinal)) ||
                   (canonicalName == "GetWindowText" && string.Equals(entryPoint, "GetWindowTextW", StringComparison.Ordinal)) ||
                   (canonicalName == "GetWindowTextLength" && string.Equals(entryPoint, "GetWindowTextLengthW", StringComparison.Ordinal)) ||
                   (canonicalName == "SendMessageTimeout" && string.Equals(entryPoint, "SendMessageTimeoutW", StringComparison.Ordinal));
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
