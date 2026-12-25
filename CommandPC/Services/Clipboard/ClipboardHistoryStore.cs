using System;
using System.Collections.Generic;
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
        private long _totalHistoryImageBytes;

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

        public ClipboardHistoryImageResult GetHistoryImage(string entryId)
        {
            if (string.IsNullOrWhiteSpace(entryId))
            {
                return new ClipboardHistoryImageResult(false, null, null, null);
            }

            lock (_historyLock)
            {
                for (var i = 0; i < _history.Count; i++)
                {
                    var item = _history[i];
                    if (string.Equals(item.Id, entryId, StringComparison.OrdinalIgnoreCase) &&
                        item.Kind == ClipboardKinds.Image &&
                        item.ImageBytes is not null)
                    {
                        return new ClipboardHistoryImageResult(
                            true,
                            (byte[])item.ImageBytes.Clone(),
                            item.MimeType ?? "image/png",
                            item.ContentHash);
                    }
                }
            }

            return new ClipboardHistoryImageResult(false, null, null, null);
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
    }
}
