using System;
using System.Collections.Generic;
using System.Linq;
using System.Security.Cryptography;
using System.Text;

namespace Command.Services
{
    public sealed record ClipboardHistoryMetadata(
        string Id,
        string Kind,
        string? PreviewText,
        string ContentHash,
        int ByteLength,
        int? Width,
        int? Height,
        DateTimeOffset TimestampUtc);

    public sealed class ClipboardHistoryEntry
    {
        public required string Id { get; init; }
        public required string Kind { get; init; } // "text" or "image"
        public string? Text { get; init; }
        public byte[]? PngBytes { get; init; }
        public required string ContentHash { get; init; }
        public int ByteLength { get; init; }
        public int? Width { get; init; }
        public int? Height { get; init; }
        public DateTimeOffset TimestampUtc { get; init; }

        public ClipboardHistoryMetadata ToMetadata()
        {
            string? preview = null;
            if (!string.IsNullOrEmpty(Text))
            {
                var singleLine = Text.Replace("\r", " ").Replace("\n", " ").Trim();
                preview = singleLine.Length > 120 ? singleLine[..120] + "…" : singleLine;
            }

            return new ClipboardHistoryMetadata(
                Id,
                Kind,
                preview,
                ContentHash,
                ByteLength,
                Width,
                Height,
                TimestampUtc);
        }
    }

    /// <summary>
    /// Buffer circular volátil em memória (máximo 20 itens) com o histórico recente
    /// de texto e imagens PNG da área de transferência. Nunca persiste em disco.
    /// </summary>
    public sealed class ClipboardHistoryService
    {
        public const int MaxEntries = 20;
        public const int MaxImageBytes = 8 * 1024 * 1024; // 8 MiB
        private static readonly byte[] PngSignature = { 0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A };

        private readonly object _lock = new();
        private readonly LinkedList<ClipboardHistoryEntry> _entries = new();

        public static bool IsValidPng(byte[]? bytes)
        {
            if (bytes == null || bytes.Length < PngSignature.Length || bytes.Length > MaxImageBytes)
            {
                return false;
            }

            for (var i = 0; i < PngSignature.Length; i++)
            {
                if (bytes[i] != PngSignature[i])
                {
                    return false;
                }
            }

            return true;
        }

        public static (int? width, int? height) TryReadPngDimensions(byte[] bytes)
        {
            // PNG IHDR chunk starts at byte 16 (width: 4 bytes BE, height: 4 bytes BE)
            if (bytes.Length < 24 || !IsValidPng(bytes))
            {
                return (null, null);
            }

            int width = (bytes[16] << 24) | (bytes[17] << 16) | (bytes[18] << 8) | bytes[19];
            int height = (bytes[20] << 24) | (bytes[21] << 16) | (bytes[22] << 8) | bytes[23];
            return (width > 0 ? width : null, height > 0 ? height : null);
        }

        public ClipboardHistoryEntry RecordText(string text)
        {
            var utf8 = Encoding.UTF8.GetBytes(text);
            var hash = Convert.ToHexString(SHA256.HashData(utf8)).ToLowerInvariant();
            var entry = new ClipboardHistoryEntry
            {
                Id = Guid.NewGuid().ToString("N")[..12],
                Kind = "text",
                Text = text,
                ContentHash = hash,
                ByteLength = utf8.Length,
                TimestampUtc = DateTimeOffset.UtcNow,
            };
            AddOrPromote(entry);
            return entry;
        }

        public ClipboardHistoryEntry RecordImage(byte[] pngBytes, int? width = null, int? height = null)
        {
            if (!IsValidPng(pngBytes))
            {
                throw new ArgumentException("Invalid PNG payload or exceeds 8 MiB limit.", nameof(pngBytes));
            }

            if (width == null || height == null)
            {
                var dims = TryReadPngDimensions(pngBytes);
                width ??= dims.width;
                height ??= dims.height;
            }

            var copy = new byte[pngBytes.Length];
            Buffer.BlockCopy(pngBytes, 0, copy, 0, pngBytes.Length);
            var hash = Convert.ToHexString(SHA256.HashData(copy)).ToLowerInvariant();
            var entry = new ClipboardHistoryEntry
            {
                Id = Guid.NewGuid().ToString("N")[..12],
                Kind = "image",
                PngBytes = copy,
                ContentHash = hash,
                ByteLength = copy.Length,
                Width = width,
                Height = height,
                TimestampUtc = DateTimeOffset.UtcNow,
            };
            AddOrPromote(entry);
            return entry;
        }

        public IReadOnlyList<ClipboardHistoryMetadata> GetEntries()
        {
            lock (_lock)
            {
                return _entries.Select(e => e.ToMetadata()).ToList();
            }
        }

        public ClipboardHistoryEntry? GetLatestImage()
        {
            lock (_lock)
            {
                return _entries.FirstOrDefault(e => e.Kind == "image" && e.PngBytes != null);
            }
        }

        public bool TryGetEntry(string id, out ClipboardHistoryEntry? entry)
        {
            lock (_lock)
            {
                entry = _entries.FirstOrDefault(e => string.Equals(e.Id, id, StringComparison.OrdinalIgnoreCase));
                return entry != null;
            }
        }

        public void Clear()
        {
            lock (_lock)
            {
                _entries.Clear();
            }
        }

        /// <summary>
        /// Notificação SignalR contendo exclusivamente metadados (&lt; 2 KiB, sem bytes de imagem).
        /// </summary>
        public static object BuildSignalRNotification(ClipboardHistoryEntry entry) => new
        {
            id = entry.Id,
            kind = entry.Kind,
            contentHash = entry.ContentHash,
            byteLength = entry.ByteLength,
            width = entry.Width,
            height = entry.Height,
            timestampUtc = entry.TimestampUtc,
        };

        private void AddOrPromote(ClipboardHistoryEntry entry)
        {
            lock (_lock)
            {
                var existing = _entries.FirstOrDefault(e =>
                    e.Kind == entry.Kind &&
                    string.Equals(e.ContentHash, entry.ContentHash, StringComparison.OrdinalIgnoreCase));
                if (existing != null)
                {
                    _entries.Remove(existing);
                }

                _entries.AddFirst(entry);
                while (_entries.Count > MaxEntries)
                {
                    _entries.RemoveLast();
                }
            }
        }
    }
}
