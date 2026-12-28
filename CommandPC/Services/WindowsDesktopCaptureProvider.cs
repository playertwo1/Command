using System;
using System.Buffers;
using System.Collections.Generic;
using System.ComponentModel;
using System.Drawing;
using System.Threading;
using System.Threading.Channels;
using System.Threading.Tasks;
using Command.Models;
using Microsoft.Win32;

namespace Command.Services
{
    public class WindowsDesktopCaptureProvider : IDesktopCaptureProvider, IStreamingDesktopCaptureProvider, IDisposable
    {
        private const int MaxQueuedRequests = 4;
        private static readonly TimeSpan DisposeJoinTimeout = TimeSpan.FromSeconds(5);
        private static readonly TimeSpan DefaultDisplayCacheTtl = TimeSpan.FromSeconds(2);

        private readonly IDesktopCaptureBackend _backend;
        private readonly DisplayTopologyCache _displayCache;
        private readonly Channel<WorkItem> _queue = Channel.CreateBounded<WorkItem>(new BoundedChannelOptions(MaxQueuedRequests)
        {
            SingleReader = true,
            SingleWriter = false,
            FullMode = BoundedChannelFullMode.Wait
        });
        private readonly object _lifecycleLock = new();
        private bool _subscribedToDisplaySettings;
        private Thread? _workerThread;
        private bool _disposed;
        // Acessado exclusivamente na thread worker persistente.
        private IntPtr _currentDesktop;

        public WindowsDesktopCaptureProvider()
            : this(new Win32DesktopCaptureBackend(), TimeProvider.System, DefaultDisplayCacheTtl, subscribeToSystemEvents: true)
        {
        }

        internal WindowsDesktopCaptureProvider(IDesktopCaptureBackend backend)
            : this(backend, TimeProvider.System, DefaultDisplayCacheTtl, subscribeToSystemEvents: false)
        {
        }

        internal WindowsDesktopCaptureProvider(
            IDesktopCaptureBackend backend,
            TimeProvider timeProvider,
            TimeSpan displayCacheTtl,
            bool subscribeToSystemEvents = false)
        {
            _backend = backend ?? throw new ArgumentNullException(nameof(backend));
            var resolvedTimeProvider = timeProvider ?? throw new ArgumentNullException(nameof(timeProvider));
            var resolvedTtl = displayCacheTtl > TimeSpan.Zero ? displayCacheTtl : DefaultDisplayCacheTtl;
            _displayCache = new DisplayTopologyCache(_backend, resolvedTimeProvider, resolvedTtl);

            if (subscribeToSystemEvents && OperatingSystem.IsWindows())
            {
                SystemEvents.DisplaySettingsChanged += OnDisplaySettingsChanged;
                _subscribedToDisplaySettings = true;
            }
        }

        internal bool IsWorkerAlive => Volatile.Read(ref _workerThread)?.IsAlive == true;

        internal int? WorkerThreadId => Volatile.Read(ref _workerThread)?.ManagedThreadId;

        internal static bool TryMapCursorToDisplay(
            Point cursorLogicalPos,
            Rectangle logicalBounds,
            Size physicalSize,
            out Point mappedPos)
            => DesktopCursorOverlay.TryMapCursorToDisplay(cursorLogicalPos, logicalBounds, physicalSize, out mappedPos);

        internal static string NormalizeDisplayId(string? deviceName, int fallbackIndex)
            => DisplayTopologyCache.NormalizeDisplayId(deviceName, fallbackIndex);

        internal static bool TryFindDisplay(IReadOnlyList<DisplayDescriptor> displays, string displayId, out DisplayDescriptor matched)
            => DisplayTopologyCache.TryFindDisplay(displays, displayId, out matched);

        internal static DisplayDescriptor ResolveDisplay(IReadOnlyList<DisplayDescriptor> displays, string? displayId)
            => DisplayTopologyCache.ResolveDisplay(displays, displayId);

        public void InvalidateDisplayCache()
            => _displayCache.Invalidate();

        internal void NotifyDisplaySettingsChanged()
            => OnDisplaySettingsChanged(null, EventArgs.Empty);

        private void OnDisplaySettingsChanged(object? sender, EventArgs e)
        {
            InvalidateDisplayCache();
        }

        public IReadOnlyList<DisplayInfo> GetDisplays()
        {
            ObjectDisposedException.ThrowIf(Volatile.Read(ref _disposed), this);
            return _displayCache.GetDisplaySnapshot().Infos;
        }

        public DesktopSessionState CheckSessionState()
        {
            ObjectDisposedException.ThrowIf(Volatile.Read(ref _disposed), this);
            return _backend.CheckSessionState();
        }

        public async Task<DesktopSessionState> CheckSessionStateAsync(CancellationToken cancellationToken = default)
        {
            ObjectDisposedException.ThrowIf(Volatile.Read(ref _disposed), this);
            cancellationToken.ThrowIfCancellationRequested();
            EnsureWorkerStarted();

            var workItem = new SessionStateWorkItem();
            using var registration = cancellationToken.Register(
                static state => ((SessionStateWorkItem)state!).TrySetCanceled(),
                workItem);

            try
            {
                await _queue.Writer.WriteAsync(workItem, cancellationToken).ConfigureAwait(false);
            }
            catch (ChannelClosedException)
            {
                throw new ObjectDisposedException(nameof(WindowsDesktopCaptureProvider));
            }

            return await workItem.Task.ConfigureAwait(false);
        }

        public byte[] CapturePrimaryScreen(out int width, out int height)
            => CaptureDisplay(null, out width, out height);

        public byte[] CaptureDisplay(string? displayId, out int width, out int height)
            => CaptureScreenSync(out width, out height, 1, null, 0, displayId);

        public byte[] CapturePreview(double scale, int quality, int maxShortSide)
            => CapturePreview(scale, quality, maxShortSide, null);

        public byte[] CapturePreview(double scale, int quality, int maxShortSide, string? displayId)
            => CaptureScreenSync(out _, out _, scale, quality, maxShortSide, displayId);

        public Task<byte[]> CapturePreviewAsync(double scale, int quality, int maxShortSide, CancellationToken cancellationToken = default)
            => CapturePreviewAsync(scale, quality, maxShortSide, null, cancellationToken);

        public Task<byte[]> CapturePreviewAsync(double scale, int quality, int maxShortSide, string? displayId, CancellationToken cancellationToken = default)
            => CapturePreviewAsync(scale, quality, maxShortSide, displayId, showCursor: true, cancellationToken);

        public async Task<byte[]> CapturePreviewAsync(double scale, int quality, int maxShortSide, string? displayId, bool showCursor, CancellationToken cancellationToken = default)
        {
            ObjectDisposedException.ThrowIf(Volatile.Read(ref _disposed), this);
            cancellationToken.ThrowIfCancellationRequested();

            // Consulta bounds fora da thread worker para nunca criar janelas ou hooks WinForms nela.
            var display = _displayCache.ResolveDisplayCached(displayId);
            EnsureWorkerStarted();

            var workItem = new CaptureWorkItem(display.LogicalBounds, display.PhysicalBounds, scale, quality, maxShortSide, showCursor);
            using var registration = cancellationToken.Register(
                static state => ((CaptureWorkItem)state!).TrySetCanceled(),
                workItem);

            try
            {
                await _queue.Writer.WriteAsync(workItem, cancellationToken).ConfigureAwait(false);
            }
            catch (ChannelClosedException)
            {
                throw new ObjectDisposedException(nameof(WindowsDesktopCaptureProvider));
            }

            var frame = await workItem.Task.ConfigureAwait(false);
            return frame.Bytes;
        }

        Task<StreamCaptureResult> IStreamingDesktopCaptureProvider.CaptureStreamFrameAsync(
            double scale,
            int quality,
            int maxShortSide,
            string? displayId,
            CancellationToken cancellationToken)
            => ((IStreamingDesktopCaptureProvider)this).CaptureStreamFrameAsync(
                scale,
                quality,
                maxShortSide,
                displayId,
                showCursor: true,
                cancellationToken);

        async Task<StreamCaptureResult> IStreamingDesktopCaptureProvider.CaptureStreamFrameAsync(
            double scale,
            int quality,
            int maxShortSide,
            string? displayId,
            bool showCursor,
            CancellationToken cancellationToken)
        {
            ObjectDisposedException.ThrowIf(Volatile.Read(ref _disposed), this);
            cancellationToken.ThrowIfCancellationRequested();

            bool hasDisplay = _displayCache.TryResolveDisplayCached(displayId, out var display);
            EnsureWorkerStarted();

            var workItem = new StreamCaptureWorkItem(
                hasDisplay,
                display.LogicalBounds,
                display.PhysicalBounds,
                scale,
                quality,
                maxShortSide,
                showCursor);

            using var registration = cancellationToken.Register(
                static state => ((StreamCaptureWorkItem)state!).TrySetCanceled(),
                workItem);

            try
            {
                await _queue.Writer.WriteAsync(workItem, cancellationToken).ConfigureAwait(false);
            }
            catch (ChannelClosedException)
            {
                throw new ObjectDisposedException(nameof(WindowsDesktopCaptureProvider));
            }

            return await workItem.Task.ConfigureAwait(false);
        }

        internal static Size PreviewSize(int width, int height, double scale, int maxShortSide)
        {
            if (maxShortSide > 0)
                scale = Math.Min(scale, (double)maxShortSide / Math.Min(width, height));

            return new Size(Math.Max(1, (int)(width * scale)), Math.Max(1, (int)(height * scale)));
        }

        private byte[] CaptureScreenSync(out int width, out int height, double scale, int? quality, int maxShortSide, string? displayId)
        {
            ObjectDisposedException.ThrowIf(Volatile.Read(ref _disposed), this);

            var display = _displayCache.ResolveDisplayCached(displayId);
            EnsureWorkerStarted();

            var workItem = new CaptureWorkItem(display.LogicalBounds, display.PhysicalBounds, scale, quality, maxShortSide);
            try
            {
                _queue.Writer.WriteAsync(workItem).AsTask().GetAwaiter().GetResult();
            }
            catch (ChannelClosedException)
            {
                throw new ObjectDisposedException(nameof(WindowsDesktopCaptureProvider));
            }

            var frame = workItem.Task.GetAwaiter().GetResult();
            width = frame.Width;
            height = frame.Height;
            return frame.Bytes;
        }

        private void EnsureWorkerStarted()
        {
            if (Volatile.Read(ref _workerThread) != null)
            {
                ObjectDisposedException.ThrowIf(Volatile.Read(ref _disposed), this);
                return;
            }

            lock (_lifecycleLock)
            {
                ObjectDisposedException.ThrowIf(_disposed, this);
                if (_workerThread != null)
                {
                    return;
                }

                // Thread dedicada de longa duração sem janelas ou hooks para reutilizar SetThreadDesktop sem churn por frame.
                var thread = new Thread(WorkerLoop)
                {
                    IsBackground = true,
                    Name = "DesktopCaptureWorker"
                };
                Volatile.Write(ref _workerThread, thread);
                thread.Start();
            }
        }

        private void WorkerLoop()
        {
            IntPtr initialDesktop = _backend.GetCurrentThreadDesktop();
            try
            {
                while (_queue.Reader.WaitToReadAsync().AsTask().GetAwaiter().GetResult())
                {
                    while (_queue.Reader.TryRead(out var item))
                    {
                        if (Volatile.Read(ref _disposed))
                        {
                            item.TrySetException(new ObjectDisposedException(nameof(WindowsDesktopCaptureProvider)));
                            continue;
                        }

                        if (item.IsCanceled)
                        {
                            continue;
                        }

                        ProcessWorkItem(item, initialDesktop);
                    }
                }
            }
            finally
            {
                while (_queue.Reader.TryRead(out var remaining))
                {
                    remaining.TrySetException(new ObjectDisposedException(nameof(WindowsDesktopCaptureProvider)));
                }

                _backend.ReleaseCaptureResources();
                ReleaseCurrentDesktop(initialDesktop);
            }
        }

        private void ProcessWorkItem(WorkItem item, IntPtr initialDesktop)
        {
            switch (item)
            {
                case SessionStateWorkItem sessionItem:
                    try
                    {
                        var state = _backend.CheckSessionState();
                        if (state != DesktopSessionState.Ready)
                        {
                            ReleaseCurrentDesktop(initialDesktop);
                        }
                        sessionItem.TrySetResult(state);
                    }
#pragma warning disable CA1031 // Captura excecao da thread worker para propagar ao chamador via TaskCompletionSource
                    catch (Exception ex)
                    {
                        sessionItem.TrySetException(ex);
                    }
#pragma warning restore CA1031
                    break;

                case CaptureWorkItem captureItem:
                    try
                    {
                        var frame = ExecuteCaptureOnWorker(captureItem, initialDesktop);
                        captureItem.TrySetResult(frame);
                    }
#pragma warning disable CA1031 // Captura excecao da thread worker para propagar ao chamador via TaskCompletionSource
                    catch (Exception ex)
                    {
                        captureItem.TrySetException(ex);
                    }
#pragma warning restore CA1031
                    break;

                case StreamCaptureWorkItem streamItem:
                    try
                    {
                        var result = ExecuteStreamCaptureOnWorker(streamItem, initialDesktop);
                        streamItem.TrySetResult(result);
                    }
#pragma warning disable CA1031 // Captura excecao da thread worker para propagar ao chamador via TaskCompletionSource
                    catch (Exception ex)
                    {
                        streamItem.TrySetException(ex);
                    }
#pragma warning restore CA1031
                    break;
            }
        }

        private CapturedFrame ExecuteCaptureOnWorker(CaptureWorkItem request, IntPtr initialDesktop)
        {
            IntPtr hDesktop = _backend.OpenInputDesktop(DesktopCaptureNativeMethods.DESKTOP_CAPTURE_ACCESS, out int openErr);
            if (hDesktop == IntPtr.Zero)
            {
                ReleaseCurrentDesktop(initialDesktop);
                InvalidateDisplayCache();
                if (openErr == DesktopCaptureNativeMethods.ERROR_ACCESS_DENIED)
                {
                    throw new InvalidOperationException("SESSION_LOCKED: Área de trabalho bloqueada ou UAC ativo.");
                }
                throw new Win32Exception(openErr, $"Falha ao abrir desktop de entrada: código {openErr}");
            }

            CapturedFrame frame;
            try
            {
                if (!_backend.SetThreadDesktop(hDesktop, out int setErr))
                {
                    _backend.CloseDesktop(hDesktop);
                    throw new Win32Exception(setErr, "Falha ao vincular thread ao desktop de entrada.");
                }

                // Fecha o handle anterior somente após a thread já estar vinculada ao novo desktop (evita ERROR_BUSY).
                if (_currentDesktop != IntPtr.Zero && _currentDesktop != hDesktop)
                {
                    _backend.CloseDesktop(_currentDesktop);
                }
                _currentDesktop = hDesktop;

                frame = _backend.CaptureFromBoundDesktop(request.LogicalBounds, request.PhysicalBounds, request.Scale, request.Quality, request.MaxShortSide, request.ShowCursor);
            }
#pragma warning disable CA1031 // Encapsula falhas Win32/GDI da API do Windows em InvalidOperationException
            catch (Exception ex)
            {
                InvalidateDisplayCache();
                throw new InvalidOperationException($"Falha de captura da API do Windows: {ex.Message}", ex);
            }
#pragma warning restore CA1031

            if (frame.Bytes == null || frame.Bytes.Length == 0)
            {
                InvalidateDisplayCache();
                throw new InvalidOperationException("Falha ao codificar buffer de imagem capturado.");
            }

            return frame;
        }

        private StreamCaptureResult ExecuteStreamCaptureOnWorker(StreamCaptureWorkItem request, IntPtr initialDesktop)
        {
            IntPtr hDesktop = _backend.OpenInputDesktop(DesktopCaptureNativeMethods.DESKTOP_CAPTURE_ACCESS, out int openErr);
            if (hDesktop == IntPtr.Zero)
            {
                ReleaseCurrentDesktop(initialDesktop);
                InvalidateDisplayCache();
                return StreamCaptureResult.NotReady(
                    openErr == DesktopCaptureNativeMethods.ERROR_ACCESS_DENIED
                        ? DesktopSessionState.SessionLocked
                        : DesktopSessionState.NotInteractive);
            }

            if (!request.HasDisplay)
            {
                _backend.CloseDesktop(hDesktop);
                ReleaseCurrentDesktop(initialDesktop);
                InvalidateDisplayCache();
                return StreamCaptureResult.NotReady(DesktopSessionState.NotInteractive);
            }

            PooledCapturedFrame frame;
            try
            {
                if (!_backend.SetThreadDesktop(hDesktop, out int setErr))
                {
                    _backend.CloseDesktop(hDesktop);
                    ReleaseCurrentDesktop(initialDesktop);
                    throw new Win32Exception(setErr, "Falha ao vincular thread ao desktop de entrada.");
                }

                // Fecha o handle anterior somente após a thread já estar vinculada ao novo desktop (evita ERROR_BUSY).
                if (_currentDesktop != IntPtr.Zero && _currentDesktop != hDesktop)
                {
                    _backend.CloseDesktop(_currentDesktop);
                }
                _currentDesktop = hDesktop;

                frame = _backend.CapturePooledFromBoundDesktop(
                    request.LogicalBounds,
                    request.PhysicalBounds,
                    request.Scale,
                    request.Quality,
                    request.MaxShortSide,
                    request.ShowCursor);
            }
#pragma warning disable CA1031 // Encapsula falhas Win32/GDI da API do Windows em InvalidOperationException
            catch (Exception ex)
            {
                InvalidateDisplayCache();
                throw new InvalidOperationException($"Falha de captura da API do Windows: {ex.Message}", ex);
            }
#pragma warning restore CA1031

            if (frame.Buffer == null || frame.Length <= 0)
            {
                if (frame.ReturnToPool && frame.Buffer != null)
                {
                    ArrayPool<byte>.Shared.Return(frame.Buffer);
                }
                InvalidateDisplayCache();
                throw new InvalidOperationException("Falha ao codificar buffer de imagem capturado.");
            }

            return StreamCaptureResult.Ready(frame.Buffer, frame.Length, frame.ReturnToPool);
        }

        private void ReleaseCurrentDesktop(IntPtr initialDesktop)
        {
            if (_currentDesktop == IntPtr.Zero)
            {
                return;
            }

            if (initialDesktop != IntPtr.Zero && initialDesktop != _currentDesktop)
            {
                _backend.SetThreadDesktop(initialDesktop, out _);
            }

            _backend.CloseDesktop(_currentDesktop);
            _currentDesktop = IntPtr.Zero;
        }

        public void Dispose()
        {
            Dispose(true);
            GC.SuppressFinalize(this);
        }

        protected virtual void Dispose(bool disposing)
        {
            if (!disposing)
            {
                return;
            }

            Thread? worker;
            bool unsubscribeDisplaySettings;
            lock (_lifecycleLock)
            {
                if (_disposed)
                {
                    return;
                }

                Volatile.Write(ref _disposed, true);
                unsubscribeDisplaySettings = _subscribedToDisplaySettings;
                _subscribedToDisplaySettings = false;
                _queue.Writer.TryComplete();
                worker = _workerThread;
            }

            if (unsubscribeDisplaySettings && OperatingSystem.IsWindows())
            {
                SystemEvents.DisplaySettingsChanged -= OnDisplaySettingsChanged;
            }

            InvalidateDisplayCache();

            if (worker != null && worker != Thread.CurrentThread && worker.IsAlive)
            {
                worker.Join(DisposeJoinTimeout);
            }
        }

        private abstract class WorkItem
        {
            public abstract bool IsCanceled { get; }
            public abstract void TrySetException(Exception exception);
        }

        private sealed class SessionStateWorkItem : WorkItem
        {
            private readonly TaskCompletionSource<DesktopSessionState> _tcs = new(TaskCreationOptions.RunContinuationsAsynchronously);

            public Task<DesktopSessionState> Task => _tcs.Task;
            public override bool IsCanceled => _tcs.Task.IsCanceled;

            public void TrySetResult(DesktopSessionState state) => _tcs.TrySetResult(state);
            public void TrySetCanceled() => _tcs.TrySetCanceled();
            public override void TrySetException(Exception exception) => _tcs.TrySetException(exception);
        }

        private sealed class CaptureWorkItem : WorkItem
        {
            private readonly TaskCompletionSource<CapturedFrame> _tcs = new(TaskCreationOptions.RunContinuationsAsynchronously);

            public CaptureWorkItem(Rectangle logicalBounds, Rectangle physicalBounds, double scale, int? quality, int maxShortSide, bool showCursor = true)
            {
                LogicalBounds = logicalBounds;
                PhysicalBounds = physicalBounds;
                Scale = scale;
                Quality = quality;
                MaxShortSide = maxShortSide;
                ShowCursor = showCursor;
            }

            public Rectangle LogicalBounds { get; }
            public Rectangle PhysicalBounds { get; }
            public double Scale { get; }
            public int? Quality { get; }
            public int MaxShortSide { get; }
            public bool ShowCursor { get; }
            public Task<CapturedFrame> Task => _tcs.Task;
            public override bool IsCanceled => _tcs.Task.IsCanceled;

            public void TrySetResult(CapturedFrame frame) => _tcs.TrySetResult(frame);
            public void TrySetCanceled() => _tcs.TrySetCanceled();
            public override void TrySetException(Exception exception) => _tcs.TrySetException(exception);
        }

        private sealed class StreamCaptureWorkItem : WorkItem
        {
            private readonly TaskCompletionSource<StreamCaptureResult> _tcs = new(TaskCreationOptions.RunContinuationsAsynchronously);

            public StreamCaptureWorkItem(bool hasDisplay, Rectangle logicalBounds, Rectangle physicalBounds, double scale, int quality, int maxShortSide, bool showCursor = true)
            {
                HasDisplay = hasDisplay;
                LogicalBounds = logicalBounds;
                PhysicalBounds = physicalBounds;
                Scale = scale;
                Quality = quality;
                MaxShortSide = maxShortSide;
                ShowCursor = showCursor;
            }

            public bool HasDisplay { get; }
            public Rectangle LogicalBounds { get; }
            public Rectangle PhysicalBounds { get; }
            public double Scale { get; }
            public int Quality { get; }
            public int MaxShortSide { get; }
            public bool ShowCursor { get; }
            public Task<StreamCaptureResult> Task => _tcs.Task;
            public override bool IsCanceled => _tcs.Task.IsCanceled;

            public void TrySetResult(StreamCaptureResult result)
            {
                if (!_tcs.TrySetResult(result))
                {
                    result.Dispose();
                }
            }

            public void TrySetCanceled() => _tcs.TrySetCanceled();
            public override void TrySetException(Exception exception) => _tcs.TrySetException(exception);
        }
    }
}
