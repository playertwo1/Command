using System;
using System.Collections.Generic;
using System.Diagnostics;
using System.Drawing;
using System.Linq;
using System.Runtime.CompilerServices;
using System.Text;
using System.Threading;
using System.Threading.Tasks;
using System.Windows.Forms;
using Command.Models;

namespace Command.Services
{
    public sealed class WindowsClipboardService : IClipboardService, IDisposable
    {
        public static readonly IReadOnlyList<string> SensitiveClipboardFormats = new[]
        {
            "ExcludeClipboardContentFromMonitorProcessing",
            "CanIncludeInClipboardHistory",
            "Clipboard Viewer Ignore",
        };

        private readonly Func<string?>? _customReadClipboardText;
        private readonly Action<string>? _customWriteClipboardText;
        private readonly Func<ClipboardImageReadResult>? _customReadClipboardImage;
        private readonly Action<byte[], string>? _customWriteClipboardImage;
        private readonly Action<Uri> _launchUrl;
        private readonly Func<IReadOnlyCollection<string>> _readClipboardFormats;
        private readonly TimeProvider _timeProvider;
        private readonly ClipboardHistoryStore _historyStore = new();
        private readonly ClipboardStaDispatcher _staDispatcher = new();
        private readonly ClipboardListenerHost _listenerHost;
        private readonly object _hashLock = new();

        private string? _lastContentHash;
        private string? _lastWriteEchoHash;
        private int _pendingNativeDispatch;
        private int _disposed;

        public event Action<ClipboardUpdatePayload>? ClipboardChanged;

        public Func<bool>? ShouldProcessLiveUpdates { get; set; }
        internal int StaWorkerCreationCount => _staDispatcher.WorkerCreationCount;
        internal int ThumbnailGenerationCount => _historyStore.ThumbnailGenerationCount;
        internal int CachedThumbnailEntryCount => _historyStore.CachedThumbnailEntryCount;

        public WindowsClipboardService(
            Func<string?>? readClipboardText = null,
            Action<string>? writeClipboardText = null,
            Action<Uri>? launchUrl = null,
            Func<IReadOnlyCollection<string>>? readClipboardFormats = null,
            TimeProvider? timeProvider = null,
            Func<ClipboardImageReadResult>? readClipboardImage = null,
            Action<byte[], string>? writeClipboardImage = null)
        {
            _customReadClipboardText = readClipboardText;
            _customWriteClipboardText = writeClipboardText;
            _customReadClipboardImage = readClipboardImage;
            _customWriteClipboardImage = writeClipboardImage;
            _launchUrl = launchUrl ?? LaunchDefaultBrowser;
            _readClipboardFormats = readClipboardFormats ?? ClipboardListenerHost.ReadWindowsSensitiveClipboardFormats;
            _timeProvider = timeProvider ?? TimeProvider.System;
            _listenerHost = new ClipboardListenerHost(OnNativeClipboardUpdate);
        }

        public static bool ContainsSensitiveFormat(IEnumerable<string>? formats)
        {
            if (formats is null)
            {
                return false;
            }

            foreach (var format in formats)
            {
                if (string.IsNullOrWhiteSpace(format))
                {
                    continue;
                }

                for (var i = 0; i < SensitiveClipboardFormats.Count; i++)
                {
                    if (string.Equals(format.Trim(), SensitiveClipboardFormats[i], StringComparison.OrdinalIgnoreCase))
                    {
                        return true;
                    }
                }
            }

            return false;
        }

        public static string ComputeContentHash(string text) => ClipboardImageCodec.ComputeContentHash(text);

        public static string ComputeContentHash(byte[] bytes) => ClipboardImageCodec.ComputeContentHash(bytes);

        public ClipboardUpdatePayload? TryCaptureClipboardUpdate()
        {
            IReadOnlyCollection<string>? formats;
            try
            {
                formats = _readClipboardFormats();
            }
#pragma warning disable CA1031 // Best-effort clipboard format inspection; skip update if clipboard is unavailable
            catch (Exception ex)
            {
                Lib.Log.Debug(ex, "Clipboard: falha ao inspecionar formatos da área de transferência");
                return null;
            }
#pragma warning restore CA1031

            if (ContainsSensitiveFormat(formats))
            {
                return null;
            }

            string? text = null;
            if (_customReadClipboardText != null || (_customReadClipboardImage == null && OperatingSystem.IsWindows()))
            {
                try
                {
                    text = _customReadClipboardText != null
                        ? _customReadClipboardText()
                        : ReadWindowsClipboardDirectOrSta();
                }
#pragma warning disable CA1031 // Best-effort clipboard read; skip update on lock contention or timeout
                catch (Exception ex)
                {
                    Lib.Log.Debug(ex, "Clipboard: falha ao ler texto da área de transferência");
                    text = null;
                }
#pragma warning restore CA1031
            }

            if (!string.IsNullOrEmpty(text))
            {
                var utf8Bytes = Encoding.UTF8.GetBytes(text);
                if (utf8Bytes.Length > ClipboardLimits.MaxUtf8Bytes)
                {
                    return null;
                }

                var contentHash = ClipboardImageCodec.ComputeContentHash(utf8Bytes);
                if (!TryClaimContentHash(contentHash))
                {
                    return null;
                }

                var now = _timeProvider.GetUtcNow();
                var entryId = _historyStore.RecordText(text, utf8Bytes.Length, contentHash, now);
                return new ClipboardUpdatePayload(
                    text,
                    utf8Bytes.Length,
                    contentHash,
                    now,
                    Kind: ClipboardKinds.Text,
                    EntryId: entryId);
            }

            if (_customReadClipboardImage == null && (_customReadClipboardText != null || !OperatingSystem.IsWindows()))
            {
                return null;
            }

            ClipboardImageReadResult imageResult;
            try
            {
                imageResult = _customReadClipboardImage != null
                    ? _customReadClipboardImage()
                    : ReadWindowsClipboardImageDirectOrSta();
            }
#pragma warning disable CA1031 // Best-effort clipboard image read; skip update on lock contention or timeout
            catch (Exception ex)
            {
                Lib.Log.Debug(ex, "Clipboard: falha ao ler imagem da área de transferência");
                return null;
            }
#pragma warning restore CA1031

            if (!imageResult.HasImage ||
                imageResult.TooLarge ||
                imageResult.ImageBytes is null ||
                imageResult.ImageBytes.Length == 0 ||
                imageResult.ImageBytes.Length > ClipboardLimits.MaxImageBytes)
            {
                return null;
            }

            var mimeType = ClipboardImageCodec.NormalizeAllowedImageMimeType(imageResult.MimeType) ?? "image/png";
            var imageHash = ClipboardImageCodec.ComputeContentHash(imageResult.ImageBytes);
            if (!TryClaimContentHash(imageHash))
            {
                return null;
            }

            var width = imageResult.Width;
            var height = imageResult.Height;
            if ((width <= 0 || height <= 0) && ClipboardImageCodec.TryReadImageDimensions(imageResult.ImageBytes, mimeType, out var parsedW, out var parsedH))
            {
                width = parsedW;
                height = parsedH;
            }

            var timestamp = _timeProvider.GetUtcNow();
            var imageEntryId = _historyStore.RecordImage(imageResult.ImageBytes, mimeType, width, height, imageHash, timestamp);

            return new ClipboardUpdatePayload(
                string.Empty,
                imageResult.ImageBytes.Length,
                imageHash,
                timestamp,
                Kind: ClipboardKinds.Image,
                EntryId: imageEntryId,
                MimeType: mimeType,
                Width: width > 0 ? width : null,
                Height: height > 0 ? height : null);
        }

        private bool TryClaimContentHash(string contentHash)
        {
            lock (_hashLock)
            {
                if (string.Equals(_lastContentHash, contentHash, StringComparison.OrdinalIgnoreCase) ||
                    string.Equals(_lastWriteEchoHash, contentHash, StringComparison.OrdinalIgnoreCase))
                {
                    return false;
                }

                _lastContentHash = contentHash;
                _lastWriteEchoHash = null;
                return true;
            }
        }

        internal void ProcessClipboardChangeNotification()
        {
            if (Volatile.Read(ref _disposed) != 0)
            {
                return;
            }

            var handler = ClipboardChanged;
            if (handler is null)
            {
                return;
            }

            if (ShouldProcessLiveUpdates is { } shouldProcess && !shouldProcess())
            {
                return;
            }

            var update = TryCaptureClipboardUpdate();
            if (update is null)
            {
                return;
            }

            InvokeClipboardChanged(handler, update);
        }

        public bool StartListening() => _listenerHost.Start();

        public void StopListening() => _listenerHost.Stop();

        public void Dispose()
        {
            if (Interlocked.Exchange(ref _disposed, 1) != 0)
            {
                return;
            }

            _listenerHost.Dispose();
            _staDispatcher.Dispose();
        }

        private void OnNativeClipboardUpdate()
        {
            // Runs directly on CommandClipboardListenerSTA; capture formats and text here
            // without hopping to the ThreadPool to spawn another STA thread.
            if (Volatile.Read(ref _disposed) != 0)
            {
                return;
            }

            var handler = ClipboardChanged;
            if (handler is null)
            {
                return;
            }

            if (ShouldProcessLiveUpdates is { } shouldProcess && !shouldProcess())
            {
                return;
            }

            var update = TryCaptureClipboardUpdate();
            if (update is null)
            {
                return;
            }

            // Coalesce rapid notification bursts while dispatching only the captured payload
            // asynchronously to subscribers.
            if (Interlocked.Exchange(ref _pendingNativeDispatch, 1) == 0)
            {
                _ = Task.Run(() =>
                {
                    try
                    {
                        InvokeClipboardChanged(handler, update);
                    }
                    finally
                    {
                        Interlocked.Exchange(ref _pendingNativeDispatch, 0);
                    }
                });
            }
            else
            {
                _ = Task.Run(() => InvokeClipboardChanged(handler, update));
            }
        }

        private static void InvokeClipboardChanged(Action<ClipboardUpdatePayload> handler, ClipboardUpdatePayload update)
        {
            try
            {
                handler.Invoke(update);
            }
#pragma warning disable CA1031 // Isolate clipboard event subscriber failures
            catch (Exception ex)
            {
                Lib.Log.Debug(ex, "Clipboard: falha no subscriber de ClipboardChanged");
            }
#pragma warning restore CA1031
        }

        public ClipboardReadResult ReadText()
        {
            var text = _customReadClipboardText != null
                ? _customReadClipboardText()
                : ReadWindowsClipboardDirectOrSta();
            return BuildReadResult(text);
        }

        public async Task<ClipboardReadResult> ReadTextAsync(CancellationToken cancellationToken = default)
        {
            cancellationToken.ThrowIfCancellationRequested();
            if (_customReadClipboardText != null)
            {
                return BuildReadResult(_customReadClipboardText());
            }

            var text = await RunOnStaDispatcherAsync(ReadWindowsClipboardOnCurrentSta, cancellationToken)
                .ConfigureAwait(false);
            return BuildReadResult(text);
        }

        private static ClipboardReadResult BuildReadResult(string? text)
        {
            if (string.IsNullOrEmpty(text))
            {
                return new ClipboardReadResult(false, null, 0, false);
            }

            var byteLength = Encoding.UTF8.GetByteCount(text);
            if (byteLength > ClipboardLimits.MaxUtf8Bytes)
            {
                return new ClipboardReadResult(true, null, byteLength, true);
            }

            return new ClipboardReadResult(true, text, byteLength, false);
        }

        public int WriteText(string text)
        {
            var utf8Bytes = ValidateWriteText(text);
            if (_customWriteClipboardText != null)
            {
                _customWriteClipboardText(text);
            }
            else
            {
                WriteWindowsClipboardDirectOrSta(text);
            }

            var contentHash = RecordWrittenHash(utf8Bytes);
            _ = _historyStore.RecordText(text, utf8Bytes.Length, contentHash, _timeProvider.GetUtcNow());
            return utf8Bytes.Length;
        }

        public async Task<int> WriteTextAsync(string text, CancellationToken cancellationToken = default)
        {
            cancellationToken.ThrowIfCancellationRequested();
            var utf8Bytes = ValidateWriteText(text);
            if (_customWriteClipboardText != null)
            {
                _customWriteClipboardText(text);
            }
            else
            {
                await RunOnStaDispatcherAsync(
                    () =>
                    {
                        WriteWindowsClipboardOnCurrentSta(text);
                        return true;
                    },
                    cancellationToken).ConfigureAwait(false);
            }

            var contentHash = RecordWrittenHash(utf8Bytes);
            _ = _historyStore.RecordText(text, utf8Bytes.Length, contentHash, _timeProvider.GetUtcNow());
            return utf8Bytes.Length;
        }

        public async Task<ClipboardImageReadResult> ReadImageAsync(CancellationToken cancellationToken = default)
        {
            cancellationToken.ThrowIfCancellationRequested();
            if (_customReadClipboardImage != null)
            {
                return ClipboardImageCodec.NormalizeImageReadResult(_customReadClipboardImage());
            }

            if (!OperatingSystem.IsWindows())
            {
                return ClipboardImageReadResult.Empty;
            }

            var result = await RunOnStaDispatcherAsync(ClipboardImageCodec.ReadWindowsClipboardImageOnCurrentSta, cancellationToken)
                .ConfigureAwait(false);
            return ClipboardImageCodec.NormalizeImageReadResult(result);
        }

        public async Task<ClipboardImageWriteResult> WriteImageAsync(
            byte[] imageBytes,
            string mimeType,
            CancellationToken cancellationToken = default)
        {
            cancellationToken.ThrowIfCancellationRequested();
            if (imageBytes is null || imageBytes.Length == 0)
            {
                throw new ArgumentException("Clipboard image must not be empty.", nameof(imageBytes));
            }

            if (imageBytes.Length > ClipboardLimits.MaxImageBytes)
            {
                throw new ClipboardPayloadTooLargeException(
                    "Clipboard image exceeds 10 MiB limit.",
                    ClipboardLimits.MaxImageBytes,
                    imageBytes.Length);
            }

            var normalizedMime = ClipboardImageCodec.NormalizeAllowedImageMimeType(mimeType);
            if (normalizedMime is null)
            {
                throw new ArgumentException("Unsupported clipboard image MIME type.", nameof(mimeType));
            }

            var bytesCopy = (byte[])imageBytes.Clone();
            var contentHash = ClipboardImageCodec.ComputeContentHash(bytesCopy);
            _ = ClipboardImageCodec.TryReadImageDimensions(bytesCopy, normalizedMime, out var width, out var height);
            string? postWriteEchoHash = null;

            if (_customWriteClipboardImage != null)
            {
                _customWriteClipboardImage(bytesCopy, normalizedMime);
            }
            else if (OperatingSystem.IsWindows())
            {
                var writeMeta = await RunOnStaDispatcherAsync(
                    () => ClipboardImageCodec.WriteWindowsClipboardImageOnCurrentSta(bytesCopy, normalizedMime),
                    cancellationToken).ConfigureAwait(false);
                if (writeMeta.Width > 0 && writeMeta.Height > 0)
                {
                    width = writeMeta.Width;
                    height = writeMeta.Height;
                }

                postWriteEchoHash = writeMeta.EchoHash;
            }

            RecordWrittenHashValue(contentHash, postWriteEchoHash);
            var entryId = _historyStore.RecordImage(
                bytesCopy,
                normalizedMime,
                width,
                height,
                contentHash,
                _timeProvider.GetUtcNow());

            return new ClipboardImageWriteResult(
                entryId,
                normalizedMime,
                width,
                height,
                bytesCopy.Length,
                contentHash);
        }

        public ClipboardHistoryResponse GetHistory() => _historyStore.GetHistory();

        public ClipboardHistoryImageResult GetHistoryImage(string entryId, int? maxDimension = null) =>
            _historyStore.GetHistoryImage(entryId, maxDimension);

        public async Task<ClipboardHistoryRestoreResult> RestoreHistoryEntryAsync(
            string entryId,
            CancellationToken cancellationToken = default)
        {
            cancellationToken.ThrowIfCancellationRequested();
            var found = _historyStore.FindEntry(entryId);
            if (found is null)
            {
                return new ClipboardHistoryRestoreResult(false, null, null, 0);
            }

            if (found.Kind == ClipboardKinds.Image && found.ImageBytes is not null)
            {
                var writeResult = await WriteImageAsync(
                    found.ImageBytes,
                    found.MimeType ?? "image/png",
                    cancellationToken).ConfigureAwait(false);
                return new ClipboardHistoryRestoreResult(true, writeResult.EntryId, ClipboardKinds.Image, writeResult.ByteLength);
            }

            if (found.Kind == ClipboardKinds.Text && !string.IsNullOrEmpty(found.Text))
            {
                var writtenBytes = await WriteTextAsync(found.Text, cancellationToken).ConfigureAwait(false);
                return new ClipboardHistoryRestoreResult(true, found.Id, ClipboardKinds.Text, writtenBytes);
            }

            return new ClipboardHistoryRestoreResult(false, null, null, 0);
        }

        public int ClearHistory() => _historyStore.Clear();

        private static byte[] ValidateWriteText(string text)
        {
            if (string.IsNullOrEmpty(text))
            {
                throw new ArgumentException("Clipboard text must not be empty.", nameof(text));
            }

            var utf8Bytes = Encoding.UTF8.GetBytes(text);
            if (utf8Bytes.Length > ClipboardLimits.MaxUtf8Bytes)
            {
                throw new InvalidOperationException("Clipboard text exceeds 64 KiB UTF-8 limit.");
            }

            return utf8Bytes;
        }

        private string RecordWrittenHash(byte[] utf8Bytes)
        {
            var contentHash = ClipboardImageCodec.ComputeContentHash(utf8Bytes);
            RecordWrittenHashValue(contentHash, null);
            return contentHash;
        }

        private void RecordWrittenHashValue(string contentHash, string? echoHash)
        {
            lock (_hashLock)
            {
                _lastContentHash = contentHash;
                _lastWriteEchoHash = echoHash;
            }
        }

        public bool TryValidateWebUrl(string? text, out Uri? uri)
        {
            uri = null;
            if (string.IsNullOrWhiteSpace(text))
            {
                return false;
            }

            var trimmed = text.Trim();
            if (trimmed.Any(c => char.IsWhiteSpace(c) || char.IsControl(c)))
            {
                return false;
            }

            if (!Uri.TryCreate(trimmed, UriKind.Absolute, out var parsed) || parsed == null)
            {
                return false;
            }

            var isHttp = parsed.Scheme.Equals(Uri.UriSchemeHttp, StringComparison.OrdinalIgnoreCase)
                || parsed.Scheme.Equals(Uri.UriSchemeHttps, StringComparison.OrdinalIgnoreCase);

            if (!isHttp || string.IsNullOrWhiteSpace(parsed.Host))
            {
                return false;
            }

            uri = parsed;
            return true;
        }

        public void OpenUrl(Uri uri)
        {
            if (uri == null || !TryValidateWebUrl(uri.AbsoluteUri, out var validated) || validated == null)
            {
                throw new ArgumentException("Only validated http and https URLs can be opened.", nameof(uri));
            }

            _launchUrl(validated);
        }

        private string? ReadWindowsClipboardDirectOrSta()
        {
            if (Thread.CurrentThread.GetApartmentState() == ApartmentState.STA)
            {
                return ReadWindowsClipboardOnCurrentSta();
            }

            return RunOnStaDispatcherAsync(ReadWindowsClipboardOnCurrentSta, CancellationToken.None)
                .GetAwaiter()
                .GetResult();
        }

        private void WriteWindowsClipboardDirectOrSta(string text)
        {
            if (Thread.CurrentThread.GetApartmentState() == ApartmentState.STA)
            {
                WriteWindowsClipboardOnCurrentSta(text);
                return;
            }

            _ = RunOnStaDispatcherAsync(
                () =>
                {
                    WriteWindowsClipboardOnCurrentSta(text);
                    return true;
                },
                CancellationToken.None)
                .GetAwaiter()
                .GetResult();
        }

        private static string? ReadWindowsClipboardOnCurrentSta()
        {
            return ClipboardStaDispatcher.ExecuteWithRetry(() =>
            {
                if (!Clipboard.ContainsText(TextDataFormat.UnicodeText))
                {
                    return null;
                }

                return Clipboard.GetText(TextDataFormat.UnicodeText);
            });
        }

        private static void WriteWindowsClipboardOnCurrentSta(string text)
        {
            ClipboardStaDispatcher.ExecuteWithRetry(() =>
            {
                Clipboard.SetText(text, TextDataFormat.UnicodeText);
                return true;
            });
        }

        private ClipboardImageReadResult ReadWindowsClipboardImageDirectOrSta()
        {
            if (!OperatingSystem.IsWindows())
            {
                return ClipboardImageReadResult.Empty;
            }

            if (Thread.CurrentThread.GetApartmentState() == ApartmentState.STA)
            {
                return ClipboardImageCodec.ReadWindowsClipboardImageOnCurrentSta();
            }

            return RunOnStaDispatcherAsync(ClipboardImageCodec.ReadWindowsClipboardImageOnCurrentSta, CancellationToken.None)
                .GetAwaiter()
                .GetResult();
        }

        internal Task<T> RunOnStaDispatcherAsync<T>(Func<T> action, CancellationToken cancellationToken = default)
        {
            return _staDispatcher.RunAsync(action, cancellationToken);
        }

        [MethodImpl(MethodImplOptions.NoInlining)]
        internal static Bitmap DecodeWindowsClipboardBitmap(byte[] imageBytes, string normalizedMime) =>
            ClipboardImageCodec.DecodeWindowsClipboardBitmap(imageBytes, normalizedMime);

        internal static bool TryReadImageDimensions(
            ReadOnlySpan<byte> bytes,
            string mimeType,
            out int width,
            out int height) =>
            ClipboardImageCodec.TryReadImageDimensions(bytes, mimeType, out width, out height);

        private static void LaunchDefaultBrowser(Uri uri)
        {
            Process.Start(new ProcessStartInfo
            {
                FileName = uri.AbsoluteUri,
                UseShellExecute = true
            });
        }
    }
}
