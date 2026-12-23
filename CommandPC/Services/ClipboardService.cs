using System;
using System.Collections.Generic;
using System.Diagnostics;
using System.Linq;
using System.Runtime.InteropServices;
using System.Security.Cryptography;
using System.Text;
using System.Threading;
using System.Threading.Channels;
using System.Threading.Tasks;
using System.Windows.Forms;
using Command.Models;

namespace Command.Services
{
    public sealed record ClipboardReadResult(
        bool HasText,
        string? Text,
        int ByteLength,
        bool TooLarge);

    public interface IClipboardService
    {
        ClipboardReadResult ReadText();
        Task<ClipboardReadResult> ReadTextAsync(CancellationToken cancellationToken = default);
        int WriteText(string text);
        Task<int> WriteTextAsync(string text, CancellationToken cancellationToken = default);
        bool TryValidateWebUrl(string? text, out Uri? uri);
        void OpenUrl(Uri uri);
    }

    public sealed class WindowsClipboardService : IClipboardService, IDisposable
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
        private readonly Action<Uri> _launchUrl;
        private readonly Func<IReadOnlyCollection<string>> _readClipboardFormats;
        private readonly TimeProvider _timeProvider;
        private readonly object _hashLock = new();
        private readonly object _listenerLock = new();
        private readonly object _staWorkerLock = new();
        private readonly Channel<StaWorkItem> _staChannel = Channel.CreateBounded<StaWorkItem>(
            new BoundedChannelOptions(StaQueueCapacity)
            {
                SingleReader = true,
                SingleWriter = false,
                FullMode = BoundedChannelFullMode.Wait,
            });

        private string? _lastContentHash;
        private Thread? _listenerThread;
        private ClipboardListenerWindow? _listenerWindow;
        private uint _listenerThreadId;
        private Thread? _staWorkerThread;
        private int _staWorkerCreationCount;
        private int _pendingNativeDispatch;
        private bool _disposed;

        public event Action<ClipboardUpdatePayload>? ClipboardChanged;

        internal Func<bool>? ShouldProcessLiveUpdates { get; set; }
        internal int StaWorkerCreationCount => Volatile.Read(ref _staWorkerCreationCount);

        public WindowsClipboardService(
            Func<string?>? readClipboardText = null,
            Action<string>? writeClipboardText = null,
            Action<Uri>? launchUrl = null,
            Func<IReadOnlyCollection<string>>? readClipboardFormats = null,
            TimeProvider? timeProvider = null)
        {
            _customReadClipboardText = readClipboardText;
            _customWriteClipboardText = writeClipboardText;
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

        private static string ComputeContentHash(byte[] utf8Bytes)
        {
            return Convert.ToHexString(SHA256.HashData(utf8Bytes)).ToLowerInvariant();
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

            string? text;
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
                return null;
            }
#pragma warning restore CA1031

            if (string.IsNullOrEmpty(text))
            {
                return null;
            }

            var utf8Bytes = Encoding.UTF8.GetBytes(text);
            if (utf8Bytes.Length > ClipboardLimits.MaxUtf8Bytes)
            {
                return null;
            }

            var contentHash = ComputeContentHash(utf8Bytes);
            lock (_hashLock)
            {
                if (string.Equals(_lastContentHash, contentHash, StringComparison.OrdinalIgnoreCase))
                {
                    return null;
                }

                _lastContentHash = contentHash;
            }

            return new ClipboardUpdatePayload(
                text,
                utf8Bytes.Length,
                contentHash,
                _timeProvider.GetUtcNow());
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
                StopListeningLocked();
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
                StopListeningLocked();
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

            RecordWrittenHash(utf8Bytes);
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

            RecordWrittenHash(utf8Bytes);
            return utf8Bytes.Length;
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

        private void RecordWrittenHash(byte[] utf8Bytes)
        {
            var contentHash = ComputeContentHash(utf8Bytes);
            lock (_hashLock)
            {
                _lastContentHash = contentHash;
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

        [DllImport("user32.dll", SetLastError = true)]
        [return: MarshalAs(UnmanagedType.Bool)]
        private static extern bool AddClipboardFormatListener(IntPtr hwnd);

        [DllImport("user32.dll", SetLastError = true)]
        [return: MarshalAs(UnmanagedType.Bool)]
        private static extern bool RemoveClipboardFormatListener(IntPtr hwnd);

        [DllImport("user32.dll", CharSet = CharSet.Unicode, SetLastError = true)]
        private static extern uint RegisterClipboardFormat(string lpszFormat);

        [DllImport("user32.dll")]
        [return: MarshalAs(UnmanagedType.Bool)]
        private static extern bool IsClipboardFormatAvailable(uint format);

        [DllImport("user32.dll", SetLastError = true)]
        [return: MarshalAs(UnmanagedType.Bool)]
        private static extern bool PostThreadMessage(uint idThread, int msg, IntPtr wParam, IntPtr lParam);

        [DllImport("kernel32.dll")]
        private static extern uint GetCurrentThreadId();
    }
}
