using System;
using System.Buffers.Binary;
using System.Collections.Generic;
using System.Diagnostics;
using System.Drawing;
using System.Drawing.Drawing2D;
using System.Drawing.Imaging;
using System.IO;
using System.Linq;
using System.Runtime.CompilerServices;
using System.Runtime.InteropServices;
using System.Security.Cryptography;
using System.Text;
using System.Threading;
using System.Threading.Channels;
using System.Threading.Tasks;
using System.Windows.Forms;
using Command.Models;
using Windows.Graphics.Imaging;
using Windows.Storage.Streams;

namespace Command.Services
{
    public sealed record ClipboardReadResult(
        bool HasText,
        string? Text,
        int ByteLength,
        bool TooLarge);

    public sealed record ClipboardImageReadResult(
        bool HasImage,
        byte[]? ImageBytes,
        string? MimeType,
        int Width,
        int Height,
        int ByteLength,
        bool TooLarge,
        string? ContentHash = null)
    {
        public static ClipboardImageReadResult Empty { get; } =
            new(false, null, null, 0, 0, 0, false, null);
    }

    public sealed record ClipboardImageWriteResult(
        string EntryId,
        string MimeType,
        int Width,
        int Height,
        int ByteLength,
        string ContentHash);

    public sealed record ClipboardHistoryImageResult(
        bool Found,
        byte[]? ImageBytes,
        string? MimeType,
        string? ContentHash);

    public sealed record ClipboardHistoryRestoreResult(
        bool Found,
        string? Id,
        string? Kind,
        int ByteLength);

    public sealed class ClipboardPayloadTooLargeException : InvalidOperationException
    {
        public int MaxBytes { get; }
        public int ByteLength { get; }

        public ClipboardPayloadTooLargeException(string message, int maxBytes, int byteLength)
            : base(message)
        {
            MaxBytes = maxBytes;
            ByteLength = byteLength;
        }
    }

    public interface IClipboardService
    {
        ClipboardReadResult ReadText();
        Task<ClipboardReadResult> ReadTextAsync(CancellationToken cancellationToken = default);
        int WriteText(string text);
        Task<int> WriteTextAsync(string text, CancellationToken cancellationToken = default);
        Task<ClipboardImageReadResult> ReadImageAsync(CancellationToken cancellationToken = default);
        Task<ClipboardImageWriteResult> WriteImageAsync(
            byte[] imageBytes,
            string mimeType,
            CancellationToken cancellationToken = default);
        ClipboardHistoryResponse GetHistory();
        ClipboardHistoryImageResult GetHistoryImage(string entryId, int? maxDimension = null);
        Task<ClipboardHistoryRestoreResult> RestoreHistoryEntryAsync(
            string entryId,
            CancellationToken cancellationToken = default);
        int ClearHistory();
        bool TryValidateWebUrl(string? text, out Uri? uri);
        void OpenUrl(Uri uri);
    }

    public sealed partial class WindowsClipboardService : IClipboardService, IDisposable
    {
        private const int MaxClipboardAttempts = 4;
        private const int RetryDelayMs = 25;
        private const int StaQueueCapacity = 64;
        private const int WmClipboardUpdate = 0x031D;
        private const int WmQuit = 0x0012;
        private static readonly IntPtr HwndMessage = new(-3);
        private static readonly TimeSpan StaTimeout = TimeSpan.FromSeconds(5);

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
        private readonly object _hashLock = new();
        private readonly object _historyLock = new();
        private readonly object _listenerLock = new();
        private readonly object _staWorkerLock = new();
        private readonly List<ClipboardHistoryRecord> _history = new();
        private readonly Dictionary<string, Dictionary<int, CachedThumbnail>> _thumbnailCache = new(StringComparer.OrdinalIgnoreCase);
        private readonly Channel<StaWorkItem> _staChannel = Channel.CreateBounded<StaWorkItem>(
            new BoundedChannelOptions(StaQueueCapacity)
            {
                SingleReader = true,
                SingleWriter = false,
                FullMode = BoundedChannelFullMode.Wait,
            });

        private string? _lastContentHash;
        private string? _lastWriteEchoHash;
        private long _totalHistoryImageBytes;
        private Thread? _listenerThread;
        private ClipboardListenerWindow? _listenerWindow;
        private uint _listenerThreadId;
        private Thread? _staWorkerThread;
        private int _staWorkerCreationCount;
        private int _pendingNativeDispatch;
        private int _thumbnailGenerationCount;
        private bool _disposed;

        public event Action<ClipboardUpdatePayload>? ClipboardChanged;

        internal Func<bool>? ShouldProcessLiveUpdates { get; set; }
        internal int StaWorkerCreationCount => Volatile.Read(ref _staWorkerCreationCount);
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
            _readClipboardFormats = readClipboardFormats ?? ReadWindowsSensitiveClipboardFormats;
            _timeProvider = timeProvider ?? TimeProvider.System;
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

                var contentHash = ComputeContentHash(utf8Bytes);
                if (!TryClaimContentHash(contentHash))
                {
                    return null;
                }

                var now = _timeProvider.GetUtcNow();
                var entryId = RecordHistoryText(text, utf8Bytes.Length, contentHash, now);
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

            var mimeType = NormalizeAllowedImageMimeType(imageResult.MimeType) ?? "image/png";
            var imageHash = ComputeContentHash(imageResult.ImageBytes);
            if (!TryClaimContentHash(imageHash))
            {
                return null;
            }

            var width = imageResult.Width;
            var height = imageResult.Height;
            if ((width <= 0 || height <= 0) && TryReadImageDimensions(imageResult.ImageBytes, mimeType, out var parsedW, out var parsedH))
            {
                width = parsedW;
                height = parsedH;
            }

            var timestamp = _timeProvider.GetUtcNow();
            var imageEntryId = RecordHistoryImage(imageResult.ImageBytes, mimeType, width, height, imageHash, timestamp);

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
            if (_disposed)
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

        public bool StartListening()
        {
            if (!OperatingSystem.IsWindows())
            {
                return false;
            }

            lock (_listenerLock)
            {
                if (_disposed || _listenerThread is not null)
                {
                    return _listenerWindow is not null;
                }

                using var readyEvent = new ManualResetEventSlim(false);
                var started = false;

                var thread = new Thread(() =>
                {
                    ClipboardListenerWindow? window = null;
                    try
                    {
                        _listenerThreadId = GetCurrentThreadId();
                        window = new ClipboardListenerWindow(OnNativeClipboardUpdate);
                        if (!window.Start())
                        {
                            window.Dispose();
                            window = null;
                            readyEvent.Set();
                            return;
                        }

                        _listenerWindow = window;
                        started = true;
                        readyEvent.Set();
                        Application.Run();
                    }
#pragma warning disable CA1031 // Headless or restricted desktop sessions may refuse Win32 message windows
                    catch (Exception ex)
                    {
                        Lib.Log.Warning($"Clipboard: listener Win32 indisponível ({ex.GetType().Name})");
                        readyEvent.Set();
                    }
#pragma warning restore CA1031
                    finally
                    {
                        try
                        {
                            window?.Dispose();
                        }
#pragma warning disable CA1031 // Best-effort cleanup of native listener window
                        catch (Exception ex)
                        {
                            Lib.Log.Debug(ex, "Clipboard: erro ao liberar janela listener");
                        }
#pragma warning restore CA1031
                        _listenerWindow = null;
                        _listenerThreadId = 0;
                    }
                })
                {
                    IsBackground = true,
                    Name = "CommandClipboardListenerSTA",
                };

                thread.SetApartmentState(ApartmentState.STA);
                _listenerThread = thread;
                thread.Start();

                if (!readyEvent.Wait(StaTimeout) || !started)
                {
                    StopListeningLocked();
                    return false;
                }

                return true;
            }
        }

        public void StopListening()
        {
            lock (_listenerLock)
            {
                if (_listenerThread is not null)
                {
                    StopListeningLocked();
                }
            }
        }

        public void Dispose()
        {
            lock (_listenerLock)
            {
                if (_disposed)
                {
                    return;
                }

                _disposed = true;
                if (_listenerThread is not null)
                {
                    StopListeningLocked();
                }
            }

            StopStaWorker();
        }

        private void StopListeningLocked()
        {
            var thread = _listenerThread;
            var threadId = _listenerThreadId;
            if (thread is null)
            {
                return;
            }

            if (threadId != 0)
            {
                try
                {
                    _ = PostThreadMessage(threadId, WmQuit, IntPtr.Zero, IntPtr.Zero);
                }
#pragma warning disable CA1031 // Best-effort thread quit signal during shutdown
                catch (Exception ex)
                {
                    Lib.Log.Debug(ex, "Clipboard: falha ao sinalizar encerramento da thread listener");
                }
#pragma warning restore CA1031
            }

            if (thread.IsAlive && Thread.CurrentThread != thread)
            {
                thread.Join(TimeSpan.FromSeconds(2));
            }

            _listenerThread = null;
            _listenerWindow = null;
            _listenerThreadId = 0;
        }

        private void OnNativeClipboardUpdate()
        {
            // Runs directly on CommandClipboardListenerSTA; capture formats and text here
            // without hopping to the ThreadPool to spawn another STA thread.
            if (_disposed)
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
            _ = RecordHistoryText(text, utf8Bytes.Length, contentHash, _timeProvider.GetUtcNow());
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
            _ = RecordHistoryText(text, utf8Bytes.Length, contentHash, _timeProvider.GetUtcNow());
            return utf8Bytes.Length;
        }

        public async Task<ClipboardImageReadResult> ReadImageAsync(CancellationToken cancellationToken = default)
        {
            cancellationToken.ThrowIfCancellationRequested();
            if (_customReadClipboardImage != null)
            {
                return NormalizeImageReadResult(_customReadClipboardImage());
            }

            if (!OperatingSystem.IsWindows())
            {
                return ClipboardImageReadResult.Empty;
            }

            var result = await RunOnStaDispatcherAsync(ReadWindowsClipboardImageOnCurrentSta, cancellationToken)
                .ConfigureAwait(false);
            return NormalizeImageReadResult(result);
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

            var normalizedMime = NormalizeAllowedImageMimeType(mimeType);
            if (normalizedMime is null)
            {
                throw new ArgumentException("Unsupported clipboard image MIME type.", nameof(mimeType));
            }

            var bytesCopy = (byte[])imageBytes.Clone();
            var contentHash = ComputeContentHash(bytesCopy);
            _ = TryReadImageDimensions(bytesCopy, normalizedMime, out var width, out var height);
            string? postWriteEchoHash = null;

            if (_customWriteClipboardImage != null)
            {
                _customWriteClipboardImage(bytesCopy, normalizedMime);
            }
            else if (OperatingSystem.IsWindows())
            {
                var writeMeta = await RunOnStaDispatcherAsync(
                    () => WriteWindowsClipboardImageOnCurrentSta(bytesCopy, normalizedMime),
                    cancellationToken).ConfigureAwait(false);
                if (writeMeta.Width > 0 && writeMeta.Height > 0)
                {
                    width = writeMeta.Width;
                    height = writeMeta.Height;
                }

                postWriteEchoHash = writeMeta.EchoHash;
            }

            RecordWrittenHashValue(contentHash, postWriteEchoHash);
            var entryId = RecordHistoryImage(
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
            var generated = TryGenerateThumbnail(sourceBytes, sourceMimeType, clampedMaxDimension.Value);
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

        private static (bool Resized, byte[] Bytes, string MimeType) TryGenerateThumbnail(
            byte[] sourceBytes,
            string sourceMimeType,
            int maxDimension)
        {
            if (!OperatingSystem.IsWindows())
            {
                return (false, sourceBytes, sourceMimeType);
            }

            try
            {
                using var input = new MemoryStream(sourceBytes, writable: false);
                using var sourceImage = Image.FromStream(input);
                if (sourceImage.Width <= 0 || sourceImage.Height <= 0)
                {
                    return (false, sourceBytes, sourceMimeType);
                }

                if (sourceImage.Width <= maxDimension && sourceImage.Height <= maxDimension)
                {
                    return (false, sourceBytes, sourceMimeType);
                }

                var scale = Math.Min(
                    (double)maxDimension / sourceImage.Width,
                    (double)maxDimension / sourceImage.Height);
                var targetWidth = Math.Clamp((int)Math.Round(sourceImage.Width * scale), 1, maxDimension);
                var targetHeight = Math.Clamp((int)Math.Round(sourceImage.Height * scale), 1, maxDimension);

                using var thumbnail = new Bitmap(targetWidth, targetHeight, PixelFormat.Format32bppArgb);
                thumbnail.SetResolution(sourceImage.HorizontalResolution, sourceImage.VerticalResolution);

                using (var graphics = Graphics.FromImage(thumbnail))
                {
                    graphics.CompositingMode = CompositingMode.SourceCopy;
                    graphics.CompositingQuality = CompositingQuality.HighQuality;
                    graphics.InterpolationMode = InterpolationMode.HighQualityBicubic;
                    graphics.SmoothingMode = SmoothingMode.HighQuality;
                    graphics.PixelOffsetMode = PixelOffsetMode.HighQuality;

                    using var wrapMode = new ImageAttributes();
                    wrapMode.SetWrapMode(WrapMode.TileFlipXY);
                    graphics.DrawImage(
                        sourceImage,
                        new Rectangle(0, 0, targetWidth, targetHeight),
                        0,
                        0,
                        sourceImage.Width,
                        sourceImage.Height,
                        GraphicsUnit.Pixel,
                        wrapMode);
                }

                var useJpeg = string.Equals(sourceMimeType, "image/jpeg", StringComparison.OrdinalIgnoreCase);
                var outputFormat = useJpeg ? ImageFormat.Jpeg : ImageFormat.Png;
                var outputMimeType = useJpeg ? "image/jpeg" : "image/png";

                using var output = new MemoryStream();
                thumbnail.Save(output, outputFormat);
                var thumbnailBytes = output.ToArray();
                if (thumbnailBytes.Length == 0)
                {
                    return (false, sourceBytes, sourceMimeType);
                }

                return (true, thumbnailBytes, outputMimeType);
            }
            catch (ArgumentException)
            {
                return (false, sourceBytes, sourceMimeType);
            }
            catch (ExternalException)
            {
                return (false, sourceBytes, sourceMimeType);
            }
            catch (OutOfMemoryException)
            {
                return (false, sourceBytes, sourceMimeType);
            }
            catch (NotSupportedException)
            {
                return (false, sourceBytes, sourceMimeType);
            }
        }

        public async Task<ClipboardHistoryRestoreResult> RestoreHistoryEntryAsync(
            string entryId,
            CancellationToken cancellationToken = default)
        {
            cancellationToken.ThrowIfCancellationRequested();
            if (string.IsNullOrWhiteSpace(entryId))
            {
                return new ClipboardHistoryRestoreResult(false, null, null, 0);
            }

            ClipboardHistoryRecord? found = null;
            lock (_historyLock)
            {
                for (var i = 0; i < _history.Count; i++)
                {
                    if (string.Equals(_history[i].Id, entryId, StringComparison.OrdinalIgnoreCase))
                    {
                        found = _history[i];
                        break;
                    }
                }
            }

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

        public int ClearHistory()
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

        private string RecordHistoryText(string text, int byteLength, string contentHash, DateTimeOffset timestampUtc)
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
            return AddToHistoryLocked(entry);
        }

        private string RecordHistoryImage(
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
            return AddToHistoryLocked(entry);
        }

        private string AddToHistoryLocked(ClipboardHistoryRecord record)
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

        private static string? BuildTextPreview(string? text)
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

        private static ClipboardImageReadResult NormalizeImageReadResult(ClipboardImageReadResult raw)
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
            var contentHash = ComputeContentHash(utf8Bytes);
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
            return ExecuteWithRetry(() =>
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
            ExecuteWithRetry(() =>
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
                return ReadWindowsClipboardImageOnCurrentSta();
            }

            return RunOnStaDispatcherAsync(ReadWindowsClipboardImageOnCurrentSta, CancellationToken.None)
                .GetAwaiter()
                .GetResult();
        }

        private static ClipboardImageReadResult ReadWindowsClipboardImageOnCurrentSta()
        {
            return ExecuteWithRetry(() =>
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

        private static (int Width, int Height, string? EchoHash) WriteWindowsClipboardImageOnCurrentSta(
            byte[] imageBytes,
            string normalizedMime)
        {
            using var bitmap = DecodeWindowsClipboardBitmap(imageBytes, normalizedMime);

            return ExecuteWithRetry(() =>
            {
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

        [MethodImpl(MethodImplOptions.NoInlining)]
        internal static Bitmap DecodeWindowsClipboardBitmap(byte[] imageBytes, string normalizedMime)
        {
            if (string.Equals(normalizedMime, "image/webp", StringComparison.OrdinalIgnoreCase))
            {
                return DecodeWebpToBitmap(imageBytes);
            }

            using var input = new MemoryStream(imageBytes, writable: false);
            using var decoded = Image.FromStream(input);
            return new Bitmap(decoded);
        }

        [MethodImpl(MethodImplOptions.NoInlining)]
        private static Bitmap DecodeWebpToBitmap(byte[] imageBytes)
        {
            try
            {
                return Task.Run(() => DecodeWebpToBitmapCoreAsync(imageBytes)).GetAwaiter().GetResult();
            }
#pragma warning disable CA1031 // CsWinRT maps WINCODEC_ERR_* HRESULTs to base System.Exception as well as COMException
            catch (Exception ex) when (ex is not ArgumentException and not OperationCanceledException)
            {
                throw new ArgumentException("Invalid WebP image payload.", nameof(imageBytes), ex);
            }
#pragma warning restore CA1031
        }

        private static async Task<Bitmap> DecodeWebpToBitmapCoreAsync(byte[] imageBytes)
        {
            using var stream = new InMemoryRandomAccessStream();
            using (var writer = new DataWriter(stream.GetOutputStreamAt(0)))
            {
                writer.WriteBytes(imageBytes);
                await writer.StoreAsync().AsTask().ConfigureAwait(false);
                await writer.FlushAsync().AsTask().ConfigureAwait(false);
                writer.DetachStream();
            }

            stream.Seek(0);

            var decoder = await BitmapDecoder.CreateAsync(stream).AsTask().ConfigureAwait(false);
            var pixelWidth = checked((int)decoder.OrientedPixelWidth);
            var pixelHeight = checked((int)decoder.OrientedPixelHeight);
            if (pixelWidth <= 0 || pixelHeight <= 0)
            {
                throw new ArgumentException("Decoded WebP image has invalid dimensions.", nameof(imageBytes));
            }

            var pixelData = await decoder.GetPixelDataAsync(
                BitmapPixelFormat.Bgra8,
                BitmapAlphaMode.Straight,
                new BitmapTransform(),
                ExifOrientationMode.RespectExifOrientation,
                ColorManagementMode.DoNotColorManage).AsTask().ConfigureAwait(false);

            var bgraPixels = pixelData.DetachPixelData();
            var expectedByteCount = checked(pixelWidth * pixelHeight * 4);
            if (bgraPixels.Length < expectedByteCount)
            {
                throw new ArgumentException("Decoded WebP pixel buffer is truncated.", nameof(imageBytes));
            }

            var bitmap = new Bitmap(pixelWidth, pixelHeight, PixelFormat.Format32bppArgb);
            try
            {
                var rect = new Rectangle(0, 0, pixelWidth, pixelHeight);
                var bitmapData = bitmap.LockBits(rect, ImageLockMode.WriteOnly, PixelFormat.Format32bppArgb);
                try
                {
                    var sourceStride = pixelWidth * 4;
                    if (bitmapData.Stride == sourceStride)
                    {
                        Marshal.Copy(bgraPixels, 0, bitmapData.Scan0, expectedByteCount);
                    }
                    else
                    {
                        for (var y = 0; y < pixelHeight; y++)
                        {
                            Marshal.Copy(
                                bgraPixels,
                                y * sourceStride,
                                IntPtr.Add(bitmapData.Scan0, y * bitmapData.Stride),
                                sourceStride);
                        }
                    }
                }
                finally
                {
                    bitmap.UnlockBits(bitmapData);
                }

                return bitmap;
            }
            catch
            {
                bitmap.Dispose();
                throw;
            }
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

        private sealed record CachedThumbnail(
            byte[] Bytes,
            string MimeType);

        private sealed record ClipboardHistoryRecord(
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

        private static void LaunchDefaultBrowser(Uri uri)
        {
            Process.Start(new ProcessStartInfo
            {
                FileName = uri.AbsoluteUri,
                UseShellExecute = true
            });
        }

        private static T ExecuteWithRetry<T>(Func<T> action)
        {
            Exception? lastError = null;
            for (var attempt = 0; attempt < MaxClipboardAttempts; attempt++)
            {
                try
                {
                    return action();
                }
                catch (ExternalException ex)
                {
                    lastError = ex;
                    if (attempt + 1 < MaxClipboardAttempts)
                    {
                        Thread.Sleep(RetryDelayMs);
                    }
                }
            }

            throw lastError ?? new InvalidOperationException("Failed to access Windows clipboard.");
        }

        internal async Task<T> RunOnStaDispatcherAsync<T>(Func<T> action, CancellationToken cancellationToken = default)
        {
            ObjectDisposedException.ThrowIf(_disposed, this);
            cancellationToken.ThrowIfCancellationRequested();

            if (Thread.CurrentThread.GetApartmentState() == ApartmentState.STA)
            {
                return action();
            }

            EnsureStaWorkerStarted();

            var tcs = new TaskCompletionSource<object?>(TaskCreationOptions.RunContinuationsAsynchronously);
            var workItem = new StaWorkItem(() => action(), tcs, cancellationToken);

            using var timeoutCts = CancellationTokenSource.CreateLinkedTokenSource(cancellationToken);
            timeoutCts.CancelAfter(StaTimeout);

            try
            {
                await _staChannel.Writer.WriteAsync(workItem, timeoutCts.Token).ConfigureAwait(false);
            }
            catch (ChannelClosedException)
            {
                throw new ObjectDisposedException(nameof(WindowsClipboardService));
            }
            catch (OperationCanceledException) when (!cancellationToken.IsCancellationRequested)
            {
                throw new TimeoutException("Timed out waiting to enqueue Windows clipboard STA operation.");
            }

            try
            {
                var result = await tcs.Task.WaitAsync(timeoutCts.Token).ConfigureAwait(false);
                return (T)result!;
            }
            catch (OperationCanceledException) when (!cancellationToken.IsCancellationRequested)
            {
                throw new TimeoutException("Timed out waiting for Windows clipboard STA operation.");
            }
        }

        private void EnsureStaWorkerStarted()
        {
            if (_staWorkerThread is not null)
            {
                return;
            }

            lock (_staWorkerLock)
            {
                ObjectDisposedException.ThrowIf(_disposed, this);
                if (_staWorkerThread is not null)
                {
                    return;
                }

                var worker = new Thread(RunStaWorkerLoop)
                {
                    IsBackground = true,
                    Name = "CommandClipboardWorkerSTA",
                };

                if (OperatingSystem.IsWindows())
                {
                    worker.SetApartmentState(ApartmentState.STA);
                }

                _staWorkerThread = worker;
                Interlocked.Increment(ref _staWorkerCreationCount);
                worker.Start();
            }
        }

        private void RunStaWorkerLoop()
        {
            var reader = _staChannel.Reader;
            try
            {
                while (reader.WaitToReadAsync().AsTask().GetAwaiter().GetResult())
                {
                    while (reader.TryRead(out var item))
                    {
                        if (_disposed)
                        {
                            item.Completion.TrySetCanceled();
                            continue;
                        }

                        if (item.CancellationToken.IsCancellationRequested)
                        {
                            item.Completion.TrySetCanceled(item.CancellationToken);
                            continue;
                        }

                        try
                        {
                            var result = item.Work();
                            item.Completion.TrySetResult(result);
                        }
                        catch (ArgumentException ex)
                        {
                            item.Completion.TrySetException(ex);
                        }
#pragma warning disable CA1031 // Marshal any STA worker exception to the awaiting caller
                        catch (Exception ex)
                        {
                            item.Completion.TrySetException(
                                new InvalidOperationException("Windows clipboard operation failed.", ex));
                        }
#pragma warning restore CA1031
                    }
                }
            }
            finally
            {
                while (reader.TryRead(out var remaining))
                {
                    remaining.Completion.TrySetCanceled();
                }
            }
        }

        private void StopStaWorker()
        {
            _staChannel.Writer.TryComplete();

            Thread? worker;
            lock (_staWorkerLock)
            {
                worker = _staWorkerThread;
                _staWorkerThread = null;
            }

            if (worker is not null && worker.IsAlive && Thread.CurrentThread != worker)
            {
                worker.Join(TimeSpan.FromSeconds(2));
            }
        }

        private sealed record StaWorkItem(
            Func<object?> Work,
            TaskCompletionSource<object?> Completion,
            CancellationToken CancellationToken);

        private static IReadOnlyCollection<string> ReadWindowsSensitiveClipboardFormats()
        {
            if (!OperatingSystem.IsWindows())
            {
                return Array.Empty<string>();
            }

            var matched = new List<string>();
            for (var i = 0; i < SensitiveClipboardFormats.Count; i++)
            {
                var formatName = SensitiveClipboardFormats[i];
                var formatId = RegisterClipboardFormat(formatName);
                if (formatId != 0 && IsClipboardFormatAvailable(formatId))
                {
                    matched.Add(formatName);
                }
            }

            return matched;
        }

        private sealed class ClipboardListenerWindow : NativeWindow, IDisposable
        {
            private readonly Action _onClipboardUpdated;
            private bool _registered;
            private bool _disposed;

            public ClipboardListenerWindow(Action onClipboardUpdated)
            {
                _onClipboardUpdated = onClipboardUpdated;
            }

            public bool Start()
            {
                CreateHandle(new CreateParams
                {
                    Caption = "CommandClipboardListener",
                    Parent = HwndMessage,
                });

                if (Handle == IntPtr.Zero)
                {
                    return false;
                }

                _registered = AddClipboardFormatListener(Handle);
                return _registered;
            }

            protected override void WndProc(ref Message m)
            {
                if (m.Msg == WmClipboardUpdate)
                {
                    _onClipboardUpdated();
                }

                base.WndProc(ref m);
            }

            public void Dispose()
            {
                if (_disposed)
                {
                    return;
                }

                _disposed = true;
                if (_registered && Handle != IntPtr.Zero)
                {
                    _ = RemoveClipboardFormatListener(Handle);
                    _registered = false;
                }

                if (Handle != IntPtr.Zero)
                {
                    DestroyHandle();
                }
            }
        }

        [LibraryImport("user32.dll", SetLastError = true)]
        [return: MarshalAs(UnmanagedType.Bool)]
        private static partial bool AddClipboardFormatListener(IntPtr hwnd);

        [LibraryImport("user32.dll", SetLastError = true)]
        [return: MarshalAs(UnmanagedType.Bool)]
        private static partial bool RemoveClipboardFormatListener(IntPtr hwnd);

        [LibraryImport("user32.dll", EntryPoint = "RegisterClipboardFormatW", StringMarshalling = StringMarshalling.Utf16, SetLastError = true)]
        private static partial uint RegisterClipboardFormat(string lpszFormat);

        [LibraryImport("user32.dll")]
        [return: MarshalAs(UnmanagedType.Bool)]
        private static partial bool IsClipboardFormatAvailable(uint format);

        [LibraryImport("user32.dll", EntryPoint = "PostThreadMessageW", SetLastError = true)]
        [return: MarshalAs(UnmanagedType.Bool)]
        private static partial bool PostThreadMessage(uint idThread, int msg, IntPtr wParam, IntPtr lParam);

        [LibraryImport("kernel32.dll")]
        private static partial uint GetCurrentThreadId();
    }
}
