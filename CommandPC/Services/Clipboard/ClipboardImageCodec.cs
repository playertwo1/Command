using System;
using System.Buffers.Binary;
using System.Drawing;
using System.Drawing.Imaging;
using System.IO;
using System.Security.Cryptography;
using System.Text;
using System.Windows.Forms;
using Command.Models;

namespace Command.Services
{
    public static class ClipboardImageCodec
    {
        public static string ComputeContentHash(string text)
        {
            var utf8Bytes = Encoding.UTF8.GetBytes(text);
            return ComputeContentHash(utf8Bytes);
        }

        public static string ComputeContentHash(byte[] bytes)
        {
            return Convert.ToHexString(SHA256.HashData(bytes)).ToLowerInvariant();
        }

        public static string? NormalizeAllowedImageMimeType(string? rawMimeType)
        {
            if (string.IsNullOrWhiteSpace(rawMimeType))
            {
                return null;
            }

            var mediaType = rawMimeType.Split(';', 2)[0].Trim().ToLowerInvariant();
            if (mediaType == "image/jpg")
            {
                mediaType = "image/jpeg";
            }

            for (var i = 0; i < ClipboardLimits.AllowedImageMimeTypes.Count; i++)
            {
                if (string.Equals(mediaType, ClipboardLimits.AllowedImageMimeTypes[i], StringComparison.Ordinal))
                {
                    return mediaType;
                }
            }

            return null;
        }

        public static ClipboardImageReadResult NormalizeImageReadResult(ClipboardImageReadResult raw)
        {
            if (!raw.HasImage)
            {
                return ClipboardImageReadResult.Empty;
            }

            if (raw.TooLarge)
            {
                return raw;
            }

            if (raw.ImageBytes is null || raw.ImageBytes.Length == 0)
            {
                return ClipboardImageReadResult.Empty;
            }

            if (raw.ImageBytes.Length > ClipboardLimits.MaxImageBytes)
            {
                return new ClipboardImageReadResult(
                    true,
                    null,
                    NormalizeAllowedImageMimeType(raw.MimeType) ?? "image/png",
                    raw.Width,
                    raw.Height,
                    raw.ImageBytes.Length,
                    TooLarge: true,
                    ContentHash: null);
            }

            var mimeType = NormalizeAllowedImageMimeType(raw.MimeType) ?? "image/png";
            var width = raw.Width;
            var height = raw.Height;
            if ((width <= 0 || height <= 0) && TryReadImageDimensions(raw.ImageBytes, mimeType, out var parsedW, out var parsedH))
            {
                width = parsedW;
                height = parsedH;
            }

            var hash = string.IsNullOrWhiteSpace(raw.ContentHash)
                ? ComputeContentHash(raw.ImageBytes)
                : raw.ContentHash;

            return new ClipboardImageReadResult(
                true,
                raw.ImageBytes,
                mimeType,
                width,
                height,
                raw.ImageBytes.Length,
                TooLarge: false,
                ContentHash: hash);
        }

        internal static ClipboardImageReadResult ReadWindowsClipboardImageOnCurrentSta()
        {
            return ClipboardStaDispatcher.ExecuteWithRetry(() =>
            {
                if (!Clipboard.ContainsImage())
                {
                    return ClipboardImageReadResult.Empty;
                }

                using var image = Clipboard.GetImage();
                if (image is null)
                {
                    return ClipboardImageReadResult.Empty;
                }

                using var ms = new MemoryStream();
                image.Save(ms, ImageFormat.Png);
                var pngBytes = ms.ToArray();
                if (pngBytes.Length == 0)
                {
                    return ClipboardImageReadResult.Empty;
                }

                if (pngBytes.Length > ClipboardLimits.MaxImageBytes)
                {
                    return new ClipboardImageReadResult(
                        true,
                        null,
                        "image/png",
                        image.Width,
                        image.Height,
                        pngBytes.Length,
                        TooLarge: true,
                        ContentHash: null);
                }

                return new ClipboardImageReadResult(
                    true,
                    pngBytes,
                    "image/png",
                    image.Width,
                    image.Height,
                    pngBytes.Length,
                    TooLarge: false,
                    ContentHash: ComputeContentHash(pngBytes));
            });
        }

        internal static (int Width, int Height, string? EchoHash) WriteWindowsClipboardImageOnCurrentSta(byte[] imageBytes)
        {
            return ClipboardStaDispatcher.ExecuteWithRetry(() =>
            {
                using var input = new MemoryStream(imageBytes, writable: false);
                using var decoded = Image.FromStream(input);
                using var bitmap = new Bitmap(decoded);
                Clipboard.SetImage(bitmap);

                string? echoHash = null;
                try
                {
                    using var readBack = Clipboard.GetImage();
                    if (readBack is not null)
                    {
                        using var echoStream = new MemoryStream();
                        readBack.Save(echoStream, ImageFormat.Png);
                        var echoBytes = echoStream.ToArray();
                        if (echoBytes.Length > 0 && echoBytes.Length <= ClipboardLimits.MaxImageBytes)
                        {
                            echoHash = ComputeContentHash(echoBytes);
                        }
                    }
                }
#pragma warning disable CA1031 // Best-effort echo hash readback after setting clipboard image
                catch (Exception ex)
                {
                    Lib.Log.Debug(ex, "Clipboard: falha ao calcular hash de eco após gravar imagem");
                }
#pragma warning restore CA1031

                return (bitmap.Width, bitmap.Height, echoHash);
            });
        }

        internal static bool TryReadImageDimensions(
            ReadOnlySpan<byte> bytes,
            string mimeType,
            out int width,
            out int height)
        {
            width = 0;
            height = 0;

            if (mimeType == "image/png" &&
                bytes.Length >= 24 &&
                bytes[0] == 0x89 && bytes[1] == 0x50 && bytes[2] == 0x4E && bytes[3] == 0x47)
            {
                width = (int)BinaryPrimitives.ReadUInt32BigEndian(bytes.Slice(16, 4));
                height = (int)BinaryPrimitives.ReadUInt32BigEndian(bytes.Slice(20, 4));
                return width > 0 && height > 0;
            }

            if (mimeType == "image/jpeg" && bytes.Length >= 4 && bytes[0] == 0xFF && bytes[1] == 0xD8)
            {
                var i = 2;
                while (i + 4 < bytes.Length)
                {
                    if (bytes[i] != 0xFF)
                    {
                        break;
                    }

                    var marker = bytes[i + 1];
                    i += 2;
                    if (marker == 0xD8 || marker == 0xD9 || marker == 0x01 || (marker >= 0xD0 && marker <= 0xD7))
                    {
                        continue;
                    }

                    if (i + 2 > bytes.Length)
                    {
                        break;
                    }

                    var segmentLen = BinaryPrimitives.ReadUInt16BigEndian(bytes.Slice(i, 2));
                    if (segmentLen < 2 || i + segmentLen > bytes.Length)
                    {
                        break;
                    }

                    if ((marker >= 0xC0 && marker <= 0xC3) && segmentLen >= 7)
                    {
                        height = BinaryPrimitives.ReadUInt16BigEndian(bytes.Slice(i + 3, 2));
                        width = BinaryPrimitives.ReadUInt16BigEndian(bytes.Slice(i + 5, 2));
                        return width > 0 && height > 0;
                    }

                    i += segmentLen;
                }
            }

            if (mimeType == "image/webp" &&
                bytes.Length >= 30 &&
                bytes[0] == (byte)'R' && bytes[1] == (byte)'I' && bytes[2] == (byte)'F' && bytes[3] == (byte)'F' &&
                bytes[8] == (byte)'W' && bytes[9] == (byte)'E' && bytes[10] == (byte)'B' && bytes[11] == (byte)'P')
            {
                if (bytes[12] == (byte)'V' && bytes[13] == (byte)'P' && bytes[14] == (byte)'8' && bytes[15] == (byte)'X')
                {
                    width = 1 + (bytes[24] | (bytes[25] << 8) | (bytes[26] << 16));
                    height = 1 + (bytes[27] | (bytes[28] << 8) | (bytes[29] << 16));
                    return width > 0 && height > 0;
                }
            }

            return false;
        }
    }
}
