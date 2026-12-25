using System;
using System.Collections.Generic;
using System.Runtime.InteropServices;

namespace Command.Services
{
    /// <summary>
    /// Temperatura da GPU pelo driver já instalado. Não pede elevação.
    /// Se a DLL não existir, a leitura volta null.
    /// </summary>
    internal static partial class GpuThermalReader
    {
        private static readonly NvidiaThermal Nvidia = new();
        private static readonly AmdThermal Amd = new();

        public static float? ReadNvidia()
        {
            try
            {
                return Nvidia.Read();
            }
#pragma warning disable CA1031 // Native NVAPI driver probe is best-effort
            catch (Exception ex)
            {
                Lib.Log.Debug(ex, "GpuThermalReader: falha ao ler temperatura NVIDIA");
                return null;
            }
#pragma warning restore CA1031
        }

        public static float? ReadAmd()
        {
            try
            {
                return Amd.Read();
            }
#pragma warning disable CA1031 // Native ADL driver probe is best-effort
            catch (Exception ex)
            {
                Lib.Log.Debug(ex, "GpuThermalReader: falha ao ler temperatura AMD");
                return null;
            }
#pragma warning restore CA1031
        }

        public static void Shutdown()
        {
            try
            {
                Nvidia.Shutdown();
            }
#pragma warning disable CA1031 // Native NVAPI driver teardown must remain non-throwing
            catch (Exception ex)
            {
                Lib.Log.Debug(ex, "GpuThermalReader: falha ao encerrar driver NVIDIA");
            }
#pragma warning restore CA1031

            try
            {
                Amd.Shutdown();
            }
#pragma warning disable CA1031 // Native ADL driver teardown must remain non-throwing
            catch (Exception ex)
            {
                Lib.Log.Debug(ex, "GpuThermalReader: falha ao encerrar driver AMD");
            }
#pragma warning restore CA1031
        }

        internal sealed class NvidiaThermal
        {
            private const uint InitializeId = 0x0150E828;
            private const uint UnloadId = 0xD22BDD7E;
            private const uint EnumPhysicalGpusId = 0xE5AC921F;
            private const uint GetThermalSettingsId = 0xE3640A56;
            private const int ThermalTargetAll = 15;

            private readonly object _gate = new();
            private readonly Func<NvidiaBindings?> _loader;
            private bool _ready;
            private bool _initialized;
            private NvidiaBindings? _bindings;

            public NvidiaThermal()
                : this(LoadNativeBindings)
            {
            }

            internal NvidiaThermal(Func<NvidiaBindings?> loader)
            {
                _loader = loader ?? throw new ArgumentNullException(nameof(loader));
            }

            public float? Read()
            {
                lock (_gate)
                {
                    if (!Ensure()) return null;

                    var handles = new IntPtr[64];
                    if (_bindings!.EnumGpus(handles, out var count) != 0 || count == 0) return null;

                    float? best = null;
                    var limit = Math.Min(count, handles.Length);
                    for (var i = 0; i < limit; i++)
                    {
                        if (handles[i] == IntPtr.Zero) continue;
                        var settings = new NvThermalSettings
                        {
                            Version = (uint)Marshal.SizeOf<NvThermalSettings>() | (2u << 16),
                        };
                        if (_bindings.GetThermal(handles[i], ThermalTargetAll, ref settings) != 0) continue;
                        best = Hotter(best, SensorCelsius(settings.Sensor0));
                        best = Hotter(best, SensorCelsius(settings.Sensor1));
                        best = Hotter(best, SensorCelsius(settings.Sensor2));
                    }
                    return best;
                }
            }

            public void Shutdown()
            {
                lock (_gate)
                {
                    var bindings = _bindings;
                    var wasInitialized = _initialized;

                    _ready = false;
                    _initialized = false;
                    _bindings = null;

                    if (bindings == null) return;

                    if (wasInitialized && bindings.Unload != null)
                    {
                        try
                        {
                            _ = bindings.Unload();
                        }
#pragma warning disable CA1031 // Native NVAPI unload must remain non-throwing
                        catch (Exception ex)
                        {
                            Lib.Log.Debug(ex, "GpuThermalReader: falha em NvAPI_Unload");
                        }
#pragma warning restore CA1031
                    }

                    ReleaseModule(bindings.FreeModule);
                }
            }

            private bool Ensure()
            {
                if (_ready) return _initialized;
                _ready = true;

                NvidiaBindings? bindings = null;
                try
                {
                    bindings = _loader();
                    if (bindings == null) return false;
                    if (bindings.Initialize() != 0)
                    {
                        ReleaseModule(bindings.FreeModule);
                        return false;
                    }

                    _bindings = bindings;
                    _initialized = true;
                    return true;
                }
#pragma warning disable CA1031 // Native NVAPI initialization is best-effort
                catch (Exception ex)
                {
                    Lib.Log.Debug(ex, "GpuThermalReader: falha ao inicializar NVAPI");
                    if (bindings != null) ReleaseModule(bindings.FreeModule);
                    return false;
                }
#pragma warning restore CA1031
            }

            private static NvidiaBindings? LoadNativeBindings()
            {
                var module = LoadLibrary("nvapi64.dll");
                if (module == IntPtr.Zero) module = LoadLibrary("nvapi.dll");
                if (module == IntPtr.Zero) return null;

                var queryPtr = GetProcAddress(module, "nvAPI_QueryInterface");
                if (queryPtr == IntPtr.Zero) queryPtr = GetProcAddress(module, "NvAPI_QueryInterface");
                if (queryPtr == IntPtr.Zero)
                {
                    FreeModuleHandle(module);
                    return null;
                }

                var query = Marshal.GetDelegateForFunctionPointer<QueryInterfaceDelegate>(queryPtr);
                var initialize = Bind<InitializeDelegate>(query, InitializeId);
                var unload = Bind<UnloadDelegate>(query, UnloadId);
                var enumGpus = Bind<EnumPhysicalGpusDelegate>(query, EnumPhysicalGpusId);
                var getThermal = Bind<GetThermalDelegate>(query, GetThermalSettingsId);
                if (initialize == null || enumGpus == null || getThermal == null)
                {
                    FreeModuleHandle(module);
                    return null;
                }

                return new NvidiaBindings(
                    initialize,
                    unload,
                    enumGpus,
                    getThermal,
                    () => FreeModuleHandle(module));
            }

            private static T? Bind<T>(QueryInterfaceDelegate query, uint id) where T : Delegate
            {
                var ptr = query(id);
                return ptr == IntPtr.Zero ? null : Marshal.GetDelegateForFunctionPointer<T>(ptr);
            }

            private static void ReleaseModule(Action? freeModule)
            {
                if (freeModule == null) return;
                try
                {
                    freeModule();
                }
#pragma warning disable CA1031 // Native DLL unload must remain non-throwing
                catch (Exception ex)
                {
                    Lib.Log.Debug(ex, "GpuThermalReader: falha ao descarregar biblioteca NVIDIA");
                }
#pragma warning restore CA1031
            }

            private static float? SensorCelsius(NvSensor sensor)
            {
                if (sensor.CurrentTemp == 0 || sensor.CurrentTemp > 150) return null;
                return sensor.CurrentTemp;
            }

            private static float? Hotter(float? current, float? next)
            {
                if (next == null) return current;
                if (current == null || next > current) return next;
                return current;
            }

            internal sealed record NvidiaBindings(
                InitializeDelegate Initialize,
                UnloadDelegate? Unload,
                EnumPhysicalGpusDelegate EnumGpus,
                GetThermalDelegate GetThermal,
                Action? FreeModule = null);

            [UnmanagedFunctionPointer(CallingConvention.Cdecl)]
            private delegate IntPtr QueryInterfaceDelegate(uint id);

            [UnmanagedFunctionPointer(CallingConvention.Cdecl)]
            internal delegate int InitializeDelegate();

            [UnmanagedFunctionPointer(CallingConvention.Cdecl)]
            internal delegate int UnloadDelegate();

            [UnmanagedFunctionPointer(CallingConvention.Cdecl)]
            internal delegate int EnumPhysicalGpusDelegate(
                [Out][MarshalAs(UnmanagedType.LPArray, SizeConst = 64)] IntPtr[] gpus,
                out int count);

            [UnmanagedFunctionPointer(CallingConvention.Cdecl)]
            internal delegate int GetThermalDelegate(IntPtr gpu, int sensorIndex, ref NvThermalSettings settings);

            [StructLayout(LayoutKind.Sequential)]
            internal struct NvSensor
            {
                public int Controller;
                public uint DefaultMinTemp;
                public uint DefaultMaxTemp;
                public uint CurrentTemp;
                public int Target;
            }

            [StructLayout(LayoutKind.Sequential)]
            internal struct NvThermalSettings
            {
                public uint Version;
                public uint Count;
                public NvSensor Sensor0;
                public NvSensor Sensor1;
                public NvSensor Sensor2;
            }
        }

        internal sealed class AmdThermal
        {
            private readonly object _gate = new();
            private readonly object _allocGate = new();
            private readonly List<IntPtr> _allocations = new();
            private readonly Func<AmdBindings?> _loader;
            private readonly Func<int, IntPtr> _allocMemory;
            private readonly Action<IntPtr> _freeMemory;
            private readonly AllocDelegate _allocCallback;
            private bool _ready;
            private bool _initialized;
            private AmdBindings? _bindings;

            public AmdThermal()
                : this(LoadNativeBindings, Marshal.AllocHGlobal, Marshal.FreeHGlobal)
            {
            }

            internal AmdThermal(
                Func<AmdBindings?> loader,
                Func<int, IntPtr>? allocMemory = null,
                Action<IntPtr>? freeMemory = null)
            {
                _loader = loader ?? throw new ArgumentNullException(nameof(loader));
                _allocMemory = allocMemory ?? Marshal.AllocHGlobal;
                _freeMemory = freeMemory ?? Marshal.FreeHGlobal;
                _allocCallback = TrackedAlloc;
            }

            public float? Read()
            {
                lock (_gate)
                {
                    if (!Ensure()) return null;
                    if (_bindings!.AdapterCount(out var adapters) != 0 || adapters <= 0) return null;

                    float? best = null;
                    var limit = Math.Min(adapters, 8);
                    for (var i = 0; i < limit; i++)
                    {
                        var reading = new AdlTemperature { Size = Marshal.SizeOf<AdlTemperature>() };
                        if (_bindings.Temperature(i, 0, ref reading) != 0) continue;
                        var celsius = ThermalScale.FromMilliCelsius(reading.Temperature);
                        if (celsius == null) continue;
                        if (best == null || celsius > best) best = celsius;
                    }
                    return best;
                }
            }

            public void Shutdown()
            {
                lock (_gate)
                {
                    var bindings = _bindings;
                    var wasInitialized = _initialized;

                    _ready = false;
                    _initialized = false;
                    _bindings = null;

                    if (wasInitialized && bindings?.Destroy != null)
                    {
                        try
                        {
                            _ = bindings.Destroy();
                        }
#pragma warning disable CA1031 // Native ADL destroy must remain non-throwing
                        catch (Exception ex)
                        {
                            Lib.Log.Debug(ex, "GpuThermalReader: falha em ADL_Main_Control_Destroy");
                        }
#pragma warning restore CA1031
                    }

                    FreeAllocations();
                    ReleaseModule(bindings?.FreeModule);
                }
            }

            private bool Ensure()
            {
                if (_ready) return _initialized;
                _ready = true;

                AmdBindings? bindings = null;
                try
                {
                    bindings = _loader();
                    if (bindings == null) return false;
                    if (bindings.Create(_allocCallback, 1) != 0)
                    {
                        FreeAllocations();
                        ReleaseModule(bindings.FreeModule);
                        return false;
                    }

                    _bindings = bindings;
                    _initialized = true;
                    return true;
                }
#pragma warning disable CA1031 // Native ADL initialization is best-effort
                catch (Exception ex)
                {
                    Lib.Log.Debug(ex, "GpuThermalReader: falha ao inicializar ADL");
                    FreeAllocations();
                    ReleaseModule(bindings?.FreeModule);
                    return false;
                }
#pragma warning restore CA1031
            }

            private IntPtr TrackedAlloc(int size)
            {
                var ptr = _allocMemory(size);
                if (ptr != IntPtr.Zero)
                {
                    lock (_allocGate)
                    {
                        _allocations.Add(ptr);
                    }
                }
                return ptr;
            }

            private void FreeAllocations()
            {
                List<IntPtr> toFree;
                lock (_allocGate)
                {
                    if (_allocations.Count == 0) return;
                    toFree = new List<IntPtr>(_allocations);
                    _allocations.Clear();
                }

                foreach (var ptr in toFree)
                {
                    try
                    {
                        _freeMemory(ptr);
                    }
#pragma warning disable CA1031 // Unmanaged memory cleanup must remain non-throwing
                    catch (Exception ex)
                    {
                        Lib.Log.Debug(ex, "GpuThermalReader: falha ao liberar alocação nativa AMD ADL");
                    }
#pragma warning restore CA1031
                }
            }

            private static AmdBindings? LoadNativeBindings()
            {
                var module = LoadLibrary("atiadlxx.dll");
                if (module == IntPtr.Zero) module = LoadLibrary("atiadlxy.dll");
                if (module == IntPtr.Zero) return null;

                var create = Bind<ControlCreateDelegate>(module, "ADL_Main_Control_Create");
                var destroy = Bind<ControlDestroyDelegate>(module, "ADL_Main_Control_Destroy");
                var count = Bind<AdapterCountDelegate>(module, "ADL_Adapter_NumberOfAdapters_Get");
                var temperature = Bind<TemperatureDelegate>(module, "ADL_Overdrive5_Temperature_Get");
                if (create == null || count == null || temperature == null)
                {
                    FreeModuleHandle(module);
                    return null;
                }

                return new AmdBindings(
                    create,
                    destroy,
                    count,
                    temperature,
                    () => FreeModuleHandle(module));
            }

            private static T? Bind<T>(IntPtr module, string name) where T : Delegate
            {
                var ptr = GetProcAddress(module, name);
                return ptr == IntPtr.Zero ? null : Marshal.GetDelegateForFunctionPointer<T>(ptr);
            }

            private static void ReleaseModule(Action? freeModule)
            {
                if (freeModule == null) return;
                try
                {
                    freeModule();
                }
#pragma warning disable CA1031 // Native DLL unload must remain non-throwing
                catch (Exception ex)
                {
                    Lib.Log.Debug(ex, "GpuThermalReader: falha ao descarregar biblioteca AMD ADL");
                }
#pragma warning restore CA1031
            }

            internal sealed record AmdBindings(
                ControlCreateDelegate Create,
                ControlDestroyDelegate? Destroy,
                AdapterCountDelegate AdapterCount,
                TemperatureDelegate Temperature,
                Action? FreeModule = null);

            [UnmanagedFunctionPointer(CallingConvention.Cdecl)]
            internal delegate IntPtr AllocDelegate(int size);

            [UnmanagedFunctionPointer(CallingConvention.Cdecl)]
            internal delegate int ControlCreateDelegate(AllocDelegate alloc, int connectedOnly);

            [UnmanagedFunctionPointer(CallingConvention.Cdecl)]
            internal delegate int ControlDestroyDelegate();

            [UnmanagedFunctionPointer(CallingConvention.Cdecl)]
            internal delegate int AdapterCountDelegate(out int count);

            [UnmanagedFunctionPointer(CallingConvention.Cdecl)]
            internal delegate int TemperatureDelegate(int adapterIndex, int thermalController, ref AdlTemperature temperature);

            [StructLayout(LayoutKind.Sequential)]
            internal struct AdlTemperature
            {
                public int Size;
                public int Temperature;
            }
        }

        private static void FreeModuleHandle(IntPtr module)
        {
            if (module == IntPtr.Zero) return;
            try
            {
                _ = FreeLibrary(module);
            }
#pragma warning disable CA1031 // Best-effort Win32 module cleanup
            catch (Exception ex)
            {
                Lib.Log.Debug(ex, "GpuThermalReader: falha ao chamar FreeLibrary");
            }
#pragma warning restore CA1031
        }

        [LibraryImport("kernel32.dll", EntryPoint = "LoadLibraryW", StringMarshalling = StringMarshalling.Utf16, SetLastError = true)]
        private static partial IntPtr LoadLibrary(string fileName);

        [LibraryImport("kernel32.dll", StringMarshalling = StringMarshalling.Utf8, SetLastError = true)]
        private static partial IntPtr GetProcAddress(IntPtr module, string name);

        [LibraryImport("kernel32.dll", SetLastError = true)]
        [return: MarshalAs(UnmanagedType.Bool)]
        private static partial bool FreeLibrary(IntPtr module);
    }
}
