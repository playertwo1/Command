using System;
using System.Collections.Generic;
using System.Drawing;
using System.Drawing.Drawing2D;
using System.Drawing.Imaging;
using System.IO;
using System.Linq;
using System.Threading.Tasks;

namespace Command.Services
{
    internal readonly record struct MediaThumbnailKey(
        string SessionId,
        string Title,
        string Artist,
        string AlbumTitle)
    {
        public static MediaThumbnailKey Create(string? sessionId, string? title, string? artist, string? albumTitle) =>
            new(
                sessionId ?? string.Empty,
                title ?? string.Empty,
                artist ?? string.Empty,
                albumTitle ?? string.Empty);
    }

    internal sealed class MediaThumbnailCache
    {
        public const int MaxThumbnailDimensionPx = 200;
        private readonly int _maxEntries;
        private readonly object _lock = new();
        private readonly Dictionary<MediaThumbnailKey, (string DataUri, long LastAccessTick)> _entries = new();
        private long _accessClock;

        public MediaThumbnailCache(int maxEntries = 32)
        {
            _maxEntries = Math.Max(1, maxEntries);
        }

        public int Count
        {
            get
            {
                lock (_lock)
                {
                    return _entries.Count;
                }
            }
        }

        public bool TryGet(MediaThumbnailKey key, out string? dataUri)
        {
            lock (_lock)
            {
                if (_entries.TryGetValue(key, out var entry))
                {
                    _entries[key] = (entry.DataUri, ++_accessClock);
                    dataUri = entry.DataUri;
                    return true;
                }

                dataUri = null;
                return false;
            }
        }

        public void Set(MediaThumbnailKey key, string dataUri)
        {
            lock (_lock)
            {
                // Replace any previous track thumbnail cached for the same session ID.
                var staleSameSession = _entries.Keys
                    .Where(k => string.Equals(k.SessionId, key.SessionId, StringComparison.Ordinal) && !k.Equals(key))
                    .ToList();
                foreach (var oldKey in staleSameSession)
                {
                    _entries.Remove(oldKey);
                }

                _entries[key] = (dataUri, ++_accessClock);

                while (_entries.Count > _maxEntries)
                {
                    var oldest = _entries.OrderBy(kv => kv.Value.LastAccessTick).First().Key;
                    _entries.Remove(oldest);
                }
            }
        }

        public void EvictClosedSessions(IReadOnlySet<string> activeSessionIds)
        {
            lock (_lock)
            {
                var closedKeys = _entries.Keys
                    .Where(k => !activeSessionIds.Contains(k.SessionId))
                    .ToList();
                foreach (var key in closedKeys)
                {
                    _entries.Remove(key);
                }
            }
        }

        public async Task<string?> GetOrFetchAsync(
            MediaThumbnailKey key,
            bool includeThumbnail,
            bool hasThumbnail,
            Func<Task<byte[]?>> readRawBytesAsync)
        {
            if (!includeThumbnail || !hasThumbnail)
            {
                return null;
            }

            if (TryGet(key, out var cached))
            {
                return cached;
            }

            var rawBytes = await readRawBytesAsync().ConfigureAwait(false);
            if (rawBytes == null || rawBytes.Length == 0)
            {
                return null;
            }

            var encoded = ResizeAndEncodeDataUri(rawBytes);
            Set(key, encoded);
            return encoded;
        }

        public static string ResizeAndEncodeDataUri(byte[] rawBytes, int maxDimension = MaxThumbnailDimensionPx)
        {
            try
            {
                using var input = new MemoryStream(rawBytes);
                using var src = Image.FromStream(input);
                int targetW = src.Width;
                int targetH = src.Height;
                if (src.Width > maxDimension || src.Height > maxDimension)
                {
                    var scale = (double)maxDimension / Math.Max(src.Width, src.Height);
                    targetW = Math.Max(1, (int)(src.Width * scale));
                    targetH = Math.Max(1, (int)(src.Height * scale));
                }

                using var dst = new Bitmap(targetW, targetH);
                using (var g = Graphics.FromImage(dst))
                {
                    g.InterpolationMode = InterpolationMode.HighQualityBicubic;
                    g.DrawImage(src, 0, 0, targetW, targetH);
                }

                using var output = new MemoryStream();
                dst.Save(output, ImageFormat.Jpeg);
                return "data:image/jpeg;base64," + Convert.ToBase64String(output.ToArray());
            }
#pragma warning disable CA1031 // Best-effort thumbnail resize falls back to original image bytes
            catch (Exception ex)
            {
                Lib.Log.Debug(ex, "Midia: falha ao redimensionar miniatura");
                return "data:image/png;base64," + Convert.ToBase64String(rawBytes);
            }
#pragma warning restore CA1031
        }
    }
}
