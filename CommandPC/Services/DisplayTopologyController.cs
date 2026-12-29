using System;
using System.Collections.Generic;
using System.Linq;
using System.Runtime.InteropServices;
using System.Runtime.Versioning;
using Command.Interop;
using Command.Models;

namespace Command.Services
{
    internal sealed class DisplayTopologyController
    {
        internal sealed record ActiveDisplayPathSummary(
            uint AdapterLowPart,
            int AdapterHighPart,
            uint SourceId,
            uint TargetId,
            uint OutputTechnology);

        internal sealed record ActivePathsSnapshot(
            Dictionary<string, bool> DeviceInternalMap,
            IReadOnlyList<ActiveDisplayPathSummary> ActivePaths);

        internal static uint MapTopologyFlag(string normalizedMode) => normalizedMode switch
        {
            DisplayProjectionModes.Internal => DisplayConfigNativeMethods.SdcTopologyInternal,
            DisplayProjectionModes.Clone => DisplayConfigNativeMethods.SdcTopologyClone,
            DisplayProjectionModes.Extend => DisplayConfigNativeMethods.SdcTopologyExtend,
            DisplayProjectionModes.External => DisplayConfigNativeMethods.SdcTopologyExternal,
            _ => 0u
        };

        [SupportedOSPlatform("windows")]
        internal ActivePathsSnapshot QueryActivePathsSnapshotWindows()
        {
            var deviceInternalMap = new Dictionary<string, bool>(StringComparer.OrdinalIgnoreCase);
            var summaries = new List<ActiveDisplayPathSummary>();

            uint flags = DisplayConfigNativeMethods.QdcOnlyActivePaths;
            int sizeResult = DisplayConfigNativeMethods.GetDisplayConfigBufferSizes(flags, out uint numPaths, out uint numModes);
            if (sizeResult != DisplayConfigNativeMethods.ErrorSuccess || numPaths == 0)
            {
                return new ActivePathsSnapshot(deviceInternalMap, summaries);
            }

            var paths = new DisplayConfigNativeMethods.DisplayConfigPathInfo[numPaths];
            var modes = new DisplayConfigNativeMethods.DisplayConfigModeInfo[Math.Max(1u, numModes)];
            int queryResult = DisplayConfigNativeMethods.QueryDisplayConfigActivePaths(
                flags,
                ref numPaths,
                paths,
                ref numModes,
                modes,
                IntPtr.Zero);
            if (queryResult != DisplayConfigNativeMethods.ErrorSuccess)
            {
                return new ActivePathsSnapshot(deviceInternalMap, summaries);
            }

            for (int i = 0; i < numPaths && i < paths.Length; i++)
            {
                var path = paths[i];
                summaries.Add(new ActiveDisplayPathSummary(
                    path.SourceInfo.AdapterId.LowPart,
                    path.SourceInfo.AdapterId.HighPart,
                    path.SourceInfo.Id,
                    path.TargetInfo.Id,
                    path.TargetInfo.OutputTechnology));

                var sourceName = new DisplayConfigNativeMethods.DisplayConfigSourceDeviceName
                {
                    Header = new DisplayConfigNativeMethods.DisplayConfigDeviceInfoHeader
                    {
                        Type = DisplayConfigNativeMethods.DisplayConfigDeviceInfoGetSourceName,
                        Size = (uint)Marshal.SizeOf<DisplayConfigNativeMethods.DisplayConfigSourceDeviceName>(),
                        AdapterId = path.SourceInfo.AdapterId,
                        Id = path.SourceInfo.Id
                    }
                };
                if (DisplayConfigNativeMethods.DisplayConfigGetDeviceInfo(ref sourceName) == DisplayConfigNativeMethods.ErrorSuccess)
                {
                    string gdiDeviceName = sourceName.GetViewGdiDeviceName();
                    if (!string.IsNullOrWhiteSpace(gdiDeviceName))
                    {
                        string normalized = DisplayReconciler.NormalizeDeviceName(gdiDeviceName, i + 1);
                        bool isInternal = DisplayReconciler.IsInternalOutputTechnology(path.TargetInfo.OutputTechnology);
                        if (deviceInternalMap.TryGetValue(normalized, out bool existing))
                        {
                            deviceInternalMap[normalized] = existing || isInternal;
                        }
                        else
                        {
                            deviceInternalMap[normalized] = isInternal;
                        }
                    }
                }
            }

            return new ActivePathsSnapshot(deviceInternalMap, summaries);
        }

        [SupportedOSPlatform("windows")]
        internal string QueryProjectionModeWindows(IReadOnlyList<ActiveDisplayPathSummary>? cachedActivePaths = null)
        {
            int sizeResult = DisplayConfigNativeMethods.GetDisplayConfigBufferSizes(
                DisplayConfigNativeMethods.QdcDatabaseCurrent,
                out uint numPathArrayElements,
                out uint numModeInfoArrayElements);
            if (sizeResult == DisplayConfigNativeMethods.ErrorSuccess && numPathArrayElements > 0)
            {
                var paths = new DisplayConfigNativeMethods.DisplayConfigPathInfo[numPathArrayElements];
                var modes = new DisplayConfigNativeMethods.DisplayConfigModeInfo[Math.Max(1u, numModeInfoArrayElements)];
                int queryResult = DisplayConfigNativeMethods.QueryDisplayConfig(
                    DisplayConfigNativeMethods.QdcDatabaseCurrent,
                    ref numPathArrayElements,
                    paths,
                    ref numModeInfoArrayElements,
                    modes,
                    out uint currentTopologyId);

                if (queryResult == DisplayConfigNativeMethods.ErrorSuccess)
                {
                    string mapped = currentTopologyId switch
                    {
                        DisplayConfigNativeMethods.SdcTopologyInternal => DisplayProjectionModes.Internal,
                        DisplayConfigNativeMethods.SdcTopologyClone => DisplayProjectionModes.Clone,
                        DisplayConfigNativeMethods.SdcTopologyExtend => DisplayProjectionModes.Extend,
                        DisplayConfigNativeMethods.SdcTopologyExternal => DisplayProjectionModes.External,
                        _ => DisplayProjectionModes.Unknown
                    };
                    if (!string.Equals(mapped, DisplayProjectionModes.Unknown, StringComparison.Ordinal))
                    {
                        return mapped;
                    }
                }
            }

            // Fallback com QDC_ONLY_ACTIVE_PATHS exige currentTopologyId = IntPtr.Zero no Win32.
            if (cachedActivePaths != null)
            {
                return InferProjectionModeFromActivePaths(cachedActivePaths);
            }

            var snapshot = QueryActivePathsSnapshotWindows();
            return InferProjectionModeFromActivePaths(snapshot.ActivePaths);
        }

        [SupportedOSPlatform("windows")]
        internal (bool Success, string? ErrorMessage) TrySetProjectionModeWindows(string normalizedMode, uint topologyFlag)
        {
            int result = DisplayConfigNativeMethods.SetDisplayConfigNative(
                0,
                IntPtr.Zero,
                0,
                IntPtr.Zero,
                topologyFlag | DisplayConfigNativeMethods.SdcApply | DisplayConfigNativeMethods.SdcAllowChanges);

            if (result != DisplayConfigNativeMethods.ErrorSuccess)
            {
                return (false, $"Falha ao aplicar modo de projeção '{normalizedMode}' (Win32={result}).");
            }

            return (true, null);
        }

        internal static string InferProjectionModeFromActivePaths(IReadOnlyList<ActiveDisplayPathSummary> activePaths)
        {
            if (activePaths == null || activePaths.Count == 0)
            {
                return DisplayProjectionModes.Unknown;
            }

            var sourceGroups = activePaths
                .GroupBy(p => (p.AdapterLowPart, p.AdapterHighPart, p.SourceId))
                .ToList();

            if (sourceGroups.Any(g => g.Count() > 1))
            {
                return DisplayProjectionModes.Clone;
            }

            if (sourceGroups.Count > 1)
            {
                return DisplayProjectionModes.Extend;
            }

            return DisplayReconciler.IsInternalOutputTechnology(activePaths[0].OutputTechnology)
                ? DisplayProjectionModes.Internal
                : DisplayProjectionModes.External;
        }
    }
}
