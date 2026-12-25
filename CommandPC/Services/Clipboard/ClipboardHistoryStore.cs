using System;
using System.Collections.Generic;
using System.Threading;
using Command.Models;

namespace Command.Services
{
    internal sealed record ClipboardHistoryRecord(
        string Id,
        string Kind,
        string? Text,
        byte[]? ImageBytes,
        string? MimeType,
        int? Width,
        int? Height,
        int ByteLength,
        string ContentHash,
        DateTimeOffset TimestampUtc);

    internal sealed class ClipboardHistoryStore
    {
        private readonly object _historyLock = new();
        private readonly List<ClipboardHistoryRecord> _history = new();
        private readonly Dictionary<string, Dictionary<int, CachedThumbnail>> _thumbnailCache = new(StringComparer.OrdinalIgnoreCase);
        private long _totalHistoryImageBytes;
        private int _thumbnailGenerationCount;

        internal int ThumbnailGenerationCount => Volatile.Read(ref _thumbnailGenerationCount);

        internal int CachedThumbnailEntryCount
        {
            get
            {
                lock (_historyLock)
                {
                    return _thumbnailCache.Count;
                }
            }
        }

        public ClipboardHistoryResponse GetHistory()
        {
            lock (_historyLock)
            {
                var entries = new List<ClipboardHistoryEntryDto>(_history.Count);
                for (var i = 0; i < _history.Count; i++)
                {
                    var item = _history[i];
                    entries.Add(new ClipboardHistoryEntryDto(
                        item.Id,
                        item.Kind,
                        item.Kind == ClipboardKinds.Text ? BuildTextPreview(item.Text) : null,
                        item.Kind == ClipboardKinds.Text ? item.Text : null,
                        item.MimeType,
                        item.Width,
                        item.Height,
                        item.ByteLength,
                        item.ContentHash,
                        item.TimestampUtc));
                }

                return new ClipboardHistoryResponse(
                    entries,
                    ClipboardLimits.MaxHistoryEntries,
                    _totalHistoryImageBytes,
                    ClipboardLimits.MaxHistoryImageBytes);
            }
        }

        public ClipboardHistoryImageResult GetHistoryImage(string entryId, int? maxDimension = null)
        {
            if (string.IsNullOrWhiteSpace(entryId))
            {
                return new ClipboardHistoryImageResult(false, null, null, null);
            }

            int? clampedMaxDimension = maxDimension.HasValue
                ? Math.Clamp(
                    maxDimension.Value,
                    ClipboardLimits.MinThumbnailMaxDimension,
                    ClipboardLimits.MaxThumbnailMaxDimension)
                : null;

            string canonicalId;
            byte[] sourceBytes;
            string sourceMimeType;
            string? contentHash;

            lock (_historyLock)
            {
                ClipboardHistoryRecord? found = null;
                for (var i = 0; i < _history.Count; i++)
                {
                    var item = _history[i];
                    if (string.Equals(item.Id, entryId, StringComparison.OrdinalIgnoreCase) &&
                        item.Kind == ClipboardKinds.Image &&
                        item.ImageBytes is not null)
                    {
                        found = item;
                        break;
                    }
                }

                if (found is null || found.ImageBytes is null)
                {
                    return new ClipboardHistoryImageResult(false, null, null, null);
                }

                var mimeType = found.MimeType ?? "image/png";
                if (!clampedMaxDimension.HasValue)
                {
                    return new ClipboardHistoryImageResult(
                        true,
                        (byte[])found.ImageBytes.Clone(),
                        mimeType,
                        found.ContentHash);
                }

                var targetMax = clampedMaxDimension.Value;
                if (_thumbnailCache.TryGetValue(found.Id, out var sizeCache) &&
                    sizeCache.TryGetValue(targetMax, out var cachedThumbnail))
                {
                    return new ClipboardHistoryImageResult(
                        true,
                        (byte[])cachedThumbnail.Bytes.Clone(),
                        cachedThumbnail.MimeType,
                        found.ContentHash);
                }

                if (found.Width is > 0 &&
                    found.Height is > 0 &&
                    found.Width.Value <= targetMax &&
                    found.Height.Value <= targetMax)
                {
                    return new ClipboardHistoryImageResult(
                        true,
                        (byte[])found.ImageBytes.Clone(),
                        mimeType,
                        found.ContentHash);
                }

                canonicalId = found.Id;
                sourceBytes = found.ImageBytes;
                sourceMimeType = mimeType;
                contentHash = found.ContentHash;
            }

            // Decode and resize outside _historyLock so thumbnail generation never blocks clipboard reads/writes.
            var generated = ClipboardImageCodec.TryGenerateThumbnail(sourceBytes, sourceMimeType, clampedMaxDimension.Value);
            if (!generated.Resized)
            {
                return new ClipboardHistoryImageResult(
                    true,
                    (byte[])sourceBytes.Clone(),
                    sourceMimeType,
                    contentHash);
            }

            Interlocked.Increment(ref _thumbnailGenerationCount);

            lock (_historyLock)
            {
                var stillPresent = false;
                for (var i = 0; i < _history.Count; i++)
                {
                    if (string.Equals(_history[i].Id, canonicalId, StringComparison.OrdinalIgnoreCase))
                    {
                        stillPresent = true;
                        break;
                    }
                }

                if (stillPresent)
                {
                    if (!_thumbnailCache.TryGetValue(canonicalId, out var sizeCache))
                    {
                        sizeCache = new Dictionary<int, CachedThumbnail>();
                        _thumbnailCache[canonicalId] = sizeCache;
                    }

                    sizeCache[clampedMaxDimension.Value] = new CachedThumbnail(
                        generated.Bytes,
                        generated.MimeType);
                }
            }

            return new ClipboardHistoryImageResult(
                true,
                (byte[])generated.Bytes.Clone(),
                generated.MimeType,
                contentHash);
        }

        public ClipboardHistoryRecord? FindEntry(string entryId)
        {
            if (string.IsNullOrWhiteSpace(entryId))
            {
                return null;
            }

            lock (_historyLock)
            {
                for (var i = 0; i < _history.Count; i++)
                {
                    if (string.Equals(_history[i].Id, entryId, StringComparison.OrdinalIgnoreCase))
                    {
                        return _history[i];
                    }
                }
            }

            return null;
        }

        public int Clear()
        {
            lock (_historyLock)
            {
                var cleared = _history.Count;
                _history.Clear();
                _thumbnailCache.Clear();
                _totalHistoryImageBytes = 0;
                return cleared;
            }
        }

        public string RecordText(string text, int byteLength, string contentHash, DateTimeOffset timestampUtc)
        {
            var entry = new ClipboardHistoryRecord(
                Id: Guid.NewGuid().ToString("N"),
                Kind: ClipboardKinds.Text,
                Text: text,
                ImageBytes: null,
                MimeType: null,
                Width: null,
                Height: null,
                ByteLength: byteLength,
                ContentHash: contentHash,
                TimestampUtc: timestampUtc);
            return AddLocked(entry);
        }

        public string RecordImage(
            byte[] imageBytes,
            string mimeType,
            int width,
            int height,
            string contentHash,
            DateTimeOffset timestampUtc)
        {
            var entry = new ClipboardHistoryRecord(
                Id: Guid.NewGuid().ToString("N"),
                Kind: ClipboardKinds.Image,
                Text: null,
                ImageBytes: (byte[])imageBytes.Clone(),
                MimeType: mimeType,
                Width: width > 0 ? width : null,
                Height: height > 0 ? height : null,
                ByteLength: imageBytes.Length,
                ContentHash: contentHash,
                TimestampUtc: timestampUtc);
            return AddLocked(entry);
        }

        private string AddLocked(ClipboardHistoryRecord record)
        {
            lock (_historyLock)
            {
                for (var i = _history.Count - 1; i >= 0; i--)
                {
                    var existing = _history[i];
                    if (existing.Kind == record.Kind &&
                        string.Equals(existing.ContentHash, record.ContentHash, StringComparison.OrdinalIgnoreCase))
                    {
                        if (existing.Kind == ClipboardKinds.Image)
                        {
                            _totalHistoryImageBytes = Math.Max(0, _totalHistoryImageBytes - existing.ByteLength);
                            _thumbnailCache.Remove(existing.Id);
                        }

                        _history.RemoveAt(i);
                    }
                }

                _history.Insert(0, record);
                if (record.Kind == ClipboardKinds.Image)
                {
                    _totalHistoryImageBytes += record.ByteLength;
                }

                while (_history.Count > ClipboardLimits.MaxHistoryEntries)
                {
                    var lastIndex = _history.Count - 1;
                    var evicted = _history[lastIndex];
                    _history.RemoveAt(lastIndex);
                    if (evicted.Kind == ClipboardKinds.Image)
                    {
                        _totalHistoryImageBytes = Math.Max(0, _totalHistoryImageBytes - evicted.ByteLength);
                        _thumbnailCache.Remove(evicted.Id);
                    }
                }

                while (_totalHistoryImageBytes > ClipboardLimits.MaxHistoryImageBytes)
                {
                    var oldestImageIndex = -1;
                    for (var i = _history.Count - 1; i >= 0; i--)
                    {
                        if (_history[i].Kind == ClipboardKinds.Image)
                        {
                            oldestImageIndex = i;
                            break;
                        }
                    }

                    if (oldestImageIndex < 0)
                    {
                        _totalHistoryImageBytes = 0;
                        break;
                    }

                    var evictedImage = _history[oldestImageIndex];
                    _history.RemoveAt(oldestImageIndex);
                    _totalHistoryImageBytes = Math.Max(0, _totalHistoryImageBytes - evictedImage.ByteLength);
                    _thumbnailCache.Remove(evictedImage.Id);
                }

                return record.Id;
            }
        }

        internal static string? BuildTextPreview(string? text)
        {
            if (string.IsNullOrEmpty(text))
            {
                return null;
            }

            var compact = string.Join(' ', text.Split((char[]?)null, StringSplitOptions.RemoveEmptyEntries));
            if (compact.Length <= 160)
            {
                return compact;
            }

            return compact[..160] + "…";
        }

        private sealed record CachedThumbnail(
            byte[] Bytes,
            string MimeType);
    }
}
