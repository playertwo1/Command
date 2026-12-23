using System;
using System.Collections.Generic;
using System.Threading;
using Command.Models;

namespace Command.Services
{
    internal sealed class DisplayTopologyCache
    {
        internal sealed record DisplaySnapshot(
            IReadOnlyList<DisplayDescriptor> Descriptors,
            IReadOnlyList<DisplayInfo> Infos,
            long Timestamp);

        private readonly IDesktopCaptureBackend _backend;
        private readonly TimeProvider _timeProvider;
        private readonly TimeSpan _displayCacheTtl;
        private readonly object _displayCacheLock = new();
        private DisplaySnapshot? _displayCache;
        private long _displayCacheVersion;

        internal DisplayTopologyCache(
            IDesktopCaptureBackend backend,
            TimeProvider timeProvider,
            TimeSpan displayCacheTtl)
        {
            _backend = backend ?? throw new ArgumentNullException(nameof(backend));
            _timeProvider = timeProvider ?? throw new ArgumentNullException(nameof(timeProvider));
            _displayCacheTtl = displayCacheTtl;
        }

        internal static string NormalizeDisplayId(string? deviceName, int fallbackIndex)
        {
            if (string.IsNullOrWhiteSpace(deviceName))
            {
                return $"DISPLAY{fallbackIndex}";
            }

            string trimmed = deviceName.Trim();
            if (trimmed.StartsWith(@"\\.\", StringComparison.Ordinal))
            {
                trimmed = trimmed.Substring(4);
            }

            return string.IsNullOrWhiteSpace(trimmed) ? $"DISPLAY{fallbackIndex}" : trimmed;
        }

        internal static bool TryFindDisplay(IReadOnlyList<DisplayDescriptor> displays, string displayId, out DisplayDescriptor matched)
        {
            string requested = displayId.Trim();
            string normalizedRequested = NormalizeDisplayId(requested, 0);

            for (int i = 0; i < displays.Count; i++)
            {
                var d = displays[i];
                if (string.Equals(d.Info.Id, requested, StringComparison.OrdinalIgnoreCase) ||
                    string.Equals(d.Info.Id, normalizedRequested, StringComparison.OrdinalIgnoreCase) ||
                    string.Equals(d.Info.Index.ToString(System.Globalization.CultureInfo.InvariantCulture), requested, StringComparison.Ordinal))
                {
                    matched = d;
                    return true;
                }
            }

            matched = default;
            return false;
        }

        internal static DisplayDescriptor ResolveDisplay(IReadOnlyList<DisplayDescriptor> displays, string? displayId)
        {
            if (displays == null || displays.Count == 0)
            {
                throw new InvalidOperationException("Monitor não encontrado ou sessão não interativa.");
            }

            if (!string.IsNullOrWhiteSpace(displayId) && TryFindDisplay(displays, displayId, out var matched))
            {
                return matched;
            }

            for (int i = 0; i < displays.Count; i++)
            {
                if (displays[i].Info.IsPrimary)
                {
                    return displays[i];
                }
            }

            return displays[0];
        }

        internal void Invalidate()
        {
            lock (_displayCacheLock)
            {
                _displayCacheVersion++;
                Volatile.Write(ref _displayCache, null);
            }
        }

        internal DisplaySnapshot GetDisplaySnapshot(bool forceRefresh = false)
        {
            if (!forceRefresh)
            {
                var cached = Volatile.Read(ref _displayCache);
                if (cached != null &&
                    cached.Descriptors.Count > 0 &&
                    _timeProvider.GetElapsedTime(cached.Timestamp) < _displayCacheTtl)
                {
                    return cached;
                }
            }

            long versionBefore;
            lock (_displayCacheLock)
            {
                if (!forceRefresh)
                {
                    var cached = _displayCache;
                    if (cached != null &&
                        cached.Descriptors.Count > 0 &&
                        _timeProvider.GetElapsedTime(cached.Timestamp) < _displayCacheTtl)
                    {
                        return cached;
                    }
                }

                versionBefore = _displayCacheVersion;
            }

            var descriptors = _backend.GetDisplays();
            IReadOnlyList<DisplayInfo> infos;
            if (descriptors.Count == 0)
            {
                infos = Array.Empty<DisplayInfo>();
            }
            else
            {
                var infoArray = new DisplayInfo[descriptors.Count];
                for (int i = 0; i < descriptors.Count; i++)
                {
                    infoArray[i] = descriptors[i].Info;
                }
                infos = infoArray;
            }

            var snapshot = new DisplaySnapshot(descriptors, infos, _timeProvider.GetTimestamp());
            if (descriptors.Count > 0)
            {
                lock (_displayCacheLock)
                {
                    if (_displayCacheVersion == versionBefore)
                    {
                        Volatile.Write(ref _displayCache, snapshot);
                    }
                }
            }

            return snapshot;
        }

        internal DisplayDescriptor ResolveDisplayCached(string? displayId)
        {
            var snapshot = GetDisplaySnapshot();
            if (!string.IsNullOrWhiteSpace(displayId) &&
                !TryFindDisplay(snapshot.Descriptors, displayId, out _))
            {
                Invalidate();
                snapshot = GetDisplaySnapshot(forceRefresh: true);
            }

            return ResolveDisplay(snapshot.Descriptors, displayId);
        }

        internal bool TryResolveDisplayCached(string? displayId, out DisplayDescriptor display)
        {
            var snapshot = GetDisplaySnapshot();
            if (snapshot.Descriptors.Count == 0)
            {
                display = default;
                return false;
            }

            if (!string.IsNullOrWhiteSpace(displayId) &&
                !TryFindDisplay(snapshot.Descriptors, displayId, out _))
            {
                Invalidate();
                snapshot = GetDisplaySnapshot(forceRefresh: true);
                if (snapshot.Descriptors.Count == 0)
                {
                    display = default;
                    return false;
                }
            }

            display = ResolveDisplay(snapshot.Descriptors, displayId);
            return true;
        }
    }
}
