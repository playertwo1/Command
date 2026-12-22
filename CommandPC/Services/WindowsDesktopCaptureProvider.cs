using System;
using System.Buffers;
using System.Collections.Generic;
using System.ComponentModel;
using System.Drawing;
using System.Drawing.Drawing2D;
using System.Drawing.Imaging;
using System.IO;
using System.Linq;
using System.Runtime.InteropServices;
using System.Threading;
using System.Threading.Channels;
using System.Threading.Tasks;
using System.Windows.Forms;
using Command.Models;
using Microsoft.Win32;

namespace Command.Services
{
    internal readonly record struct CapturedFrame(byte[] Bytes, int Width, int Height);

    internal readonly record struct PooledCapturedFrame(byte[] Buffer, int Length, int Width, int Height, bool ReturnToPool);

    internal readonly record struct DisplayDescriptor(
        DisplayInfo Info,
        Rectangle LogicalBounds,
        Rectangle PhysicalBounds);

    internal interface IDesktopCaptureBackend
    {
        DesktopSessionState CheckSessionState();
        IReadOnlyList<DisplayDescriptor> GetDisplays();
        IntPtr GetCurrentThreadDesktop();
        IntPtr OpenInputDesktop(uint desiredAccess, out int win32Error);
        bool SetThreadDesktop(IntPtr hDesktop, out int win32Error);
        bool CloseDesktop(IntPtr hDesktop);
        CapturedFrame CaptureFromBoundDesktop(Rectangle logicalBounds, Rectangle physicalBounds, double scale, int? quality, int maxShortSide);

        PooledCapturedFrame CapturePooledFromBoundDesktop(Rectangle logicalBounds, Rectangle physicalBounds, double scale, int? quality, int maxShortSide)
        {
            var frame = CaptureFromBoundDesktop(logicalBounds, physicalBounds, scale, quality, maxShortSide);
            return new PooledCapturedFrame(frame.Bytes, frame.Bytes.Length, frame.Width, frame.Height, ReturnToPool: false);
        }

        void ReleaseCaptureResources()
        {
        }
    }

    public class WindowsDesktopCaptureProvider : IDesktopCaptureProvider, IStreamingDesktopCaptureProvider, IDisposable
    {
        private const uint DESKTOP_SWITCHDESKTOP = 0x0100;
        private const uint DESKTOP_CAPTURE_ACCESS = 0x01FF;
        private const int ERROR_ACCESS_DENIED = 5;
        private const int MaxQueuedRequests = 4;
        private static readonly TimeSpan DisposeJoinTimeout = TimeSpan.FromSeconds(5);
        private static readonly TimeSpan DefaultDisplayCacheTtl = TimeSpan.FromSeconds(2);
        private const uint SRCCOPY = 0x00CC0020;
        private const uint BI_RGB = 0;
        private const uint DIB_RGB_COLORS = 0;

        [DllImport("kernel32.dll")]
        private static extern uint GetCurrentThreadId();

        [DllImport("user32.dll", SetLastError = true)]
        private static extern IntPtr GetThreadDesktop(uint dwThreadId);

        [DllImport("user32.dll", SetLastError = true)]
        private static extern IntPtr OpenInputDesktop(uint dwFlags, bool fInherit, uint dwDesiredAccess);

        [DllImport("user32.dll", SetLastError = true)]
        private static extern bool SetThreadDesktop(IntPtr hDesktop);

        [DllImport("user32.dll", SetLastError = true)]
        private static extern bool CloseDesktop(IntPtr hDesktop);

        [DllImport("user32.dll", SetLastError = true)]
        private static extern IntPtr GetDC(IntPtr hWnd);

        [DllImport("user32.dll", SetLastError = true)]
        private static extern int ReleaseDC(IntPtr hWnd, IntPtr hDC);

        [DllImport("gdi32.dll", SetLastError = true)]
        private static extern int GetDeviceCaps(IntPtr hdc, int nIndex);
        private const int DESKTOPHORZRES = 118;
        private const int DESKTOPVERTRES = 117;
        private const uint MONITORINFOF_PRIMARY = 0x00000001;
        private const int ENUM_CURRENT_SETTINGS = -1;

        [StructLayout(LayoutKind.Sequential)]
        private struct RECT
        {
            public int Left;
            public int Top;
            public int Right;
            public int Bottom;
        }

        [StructLayout(LayoutKind.Sequential, CharSet = CharSet.Unicode)]
        private struct MONITORINFOEX
        {
            public int cbSize;
            public RECT rcMonitor;
            public RECT rcWork;
            public uint dwFlags;
            [MarshalAs(UnmanagedType.ByValTStr, SizeConst = 32)]
            public string szDevice;
        }

        [StructLayout(LayoutKind.Sequential, CharSet = CharSet.Unicode)]
        private struct DEVMODE
        {
            [MarshalAs(UnmanagedType.ByValTStr, SizeConst = 32)]
            public string dmDeviceName;
            public short dmSpecVersion;
            public short dmDriverVersion;
            public short dmSize;
            public short dmDriverExtra;
            public int dmFields;
            public int dmPositionX;
            public int dmPositionY;
            public int dmDisplayOrientation;
            public int dmDisplayFixedOutput;
            public short dmColor;
            public short dmDuplex;
            public short dmYResolution;
            public short dmTTOption;
            public short dmCollate;
            [MarshalAs(UnmanagedType.ByValTStr, SizeConst = 32)]
            public string dmFormName;
            public short dmLogPixels;
            public int dmBitsPerPel;
            public int dmPelsWidth;
            public int dmPelsHeight;
            public int dmDisplayFlags;
            public int dmDisplayFrequency;
            public int dmICMMethod;
            public int dmICMIntent;
            public int dmMediaType;
            public int dmDitherType;
            public int dmReserved1;
            public int dmReserved2;
            public int dmPanningWidth;
            public int dmPanningHeight;
        }

        private delegate bool MonitorEnumProc(IntPtr hMonitor, IntPtr hdcMonitor, ref RECT lprcMonitor, IntPtr dwData);

        [DllImport("user32.dll")]
        private static extern bool EnumDisplayMonitors(IntPtr hdc, IntPtr lprcClip, MonitorEnumProc lpfnEnum, IntPtr dwData);

        [DllImport("user32.dll", CharSet = CharSet.Unicode, EntryPoint = "GetMonitorInfoW")]
        private static extern bool GetMonitorInfo(IntPtr hMonitor, ref MONITORINFOEX lpmi);

        [DllImport("user32.dll", CharSet = CharSet.Unicode, EntryPoint = "EnumDisplaySettingsW")]
        private static extern bool EnumDisplaySettings(string lpszDeviceName, int iModeNum, ref DEVMODE lpDevMode);

        [StructLayout(LayoutKind.Sequential)]
        private struct BITMAPINFOHEADER
        {
            public uint biSize;
            public int biWidth;
            public int biHeight;
            public ushort biPlanes;
            public ushort biBitCount;
            public uint biCompression;
            public uint biSizeImage;
            public int biXPelsPerMeter;
            public int biYPelsPerMeter;
            public uint biClrUsed;
            public uint biClrImportant;
        }

        [StructLayout(LayoutKind.Sequential)]
        private struct BITMAPINFO
        {
            public BITMAPINFOHEADER bmiHeader;
            public uint bmiColors;
        }

        [DllImport("gdi32.dll", SetLastError = true)]
        private static extern IntPtr CreateCompatibleDC(IntPtr hdc);

        [DllImport("gdi32.dll", SetLastError = true)]
        private static extern IntPtr CreateDIBSection(
            IntPtr hdc,
            ref BITMAPINFO pbmi,
            uint usage,
            out IntPtr ppvBits,
            IntPtr hSection,
            uint offset);

        [DllImport("gdi32.dll", SetLastError = true)]
        private static extern IntPtr SelectObject(IntPtr hdc, IntPtr hgdiobj);

        [DllImport("gdi32.dll", SetLastError = true)]
        private static extern bool DeleteDC(IntPtr hdc);

        [DllImport("gdi32.dll", SetLastError = true)]
        private static extern bool DeleteObject(IntPtr hObject);

        [DllImport("gdi32.dll", SetLastError = true)]
        private static extern bool BitBlt(IntPtr hdcDest, int nXDest, int nYDest, int nWidth, int nHeight, IntPtr hdcSrc, int nXSrc, int nYSrc, uint dwRop);

        [DllImport("gdi32.dll")]
        private static extern bool GdiFlush();

        // BitBlt não copia o cursor do mouse; sem ele o app não mostra onde o ponteiro está.
        private const int CURSOR_SHOWING = 0x00000001;
        private const uint DI_NORMAL = 0x0003;

        [StructLayout(LayoutKind.Sequential)]
        private struct POINT { public int X; public int Y; }

        [StructLayout(LayoutKind.Sequential)]
        private struct CURSORINFO
        {
            public int cbSize;
            public int flags;
            public IntPtr hCursor;
            public POINT ptScreenPos;
        }

        [StructLayout(LayoutKind.Sequential)]
        private struct ICONINFO
        {
            public bool fIcon;
            public int xHotspot;
            public int yHotspot;
            public IntPtr hbmMask;
            public IntPtr hbmColor;
        }

        [DllImport("user32.dll")]
        private static extern bool GetCursorInfo(ref CURSORINFO pci);

        [DllImport("user32.dll")]
        private static extern bool GetIconInfo(IntPtr hIcon, out ICONINFO piconinfo);

        [DllImport("user32.dll")]
        private static extern bool DrawIconEx(IntPtr hdc, int xLeft, int yTop, IntPtr hIcon, int cxWidth, int cyWidth, uint istepIfAniCur, IntPtr hbrFlickerFreeDraw, uint diFlags);

        private sealed record DisplaySnapshot(
            IReadOnlyList<DisplayDescriptor> Descriptors,
            IReadOnlyList<DisplayInfo> Infos,
            long Timestamp);

        private readonly IDesktopCaptureBackend _backend;
        private readonly TimeProvider _timeProvider;
        private readonly TimeSpan _displayCacheTtl;
        private readonly Channel<WorkItem> _queue = Channel.CreateBounded<WorkItem>(new BoundedChannelOptions(MaxQueuedRequests)
        {
            SingleReader = true,
            SingleWriter = false,
            FullMode = BoundedChannelFullMode.Wait
        });
        private readonly object _lifecycleLock = new();
        private readonly object _displayCacheLock = new();
        private DisplaySnapshot? _displayCache;
        private long _displayCacheVersion;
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
            _timeProvider = timeProvider ?? throw new ArgumentNullException(nameof(timeProvider));
            _displayCacheTtl = displayCacheTtl > TimeSpan.Zero ? displayCacheTtl : DefaultDisplayCacheTtl;

            if (subscribeToSystemEvents && OperatingSystem.IsWindows())
            {
                SystemEvents.DisplaySettingsChanged += OnDisplaySettingsChanged;
                _subscribedToDisplaySettings = true;
            }
        }

        internal bool IsWorkerAlive => Volatile.Read(ref _workerThread)?.IsAlive == true;

        internal int? WorkerThreadId => Volatile.Read(ref _workerThread)?.ManagedThreadId;

        // Anel de contraste (branco + roxo do app) para achar o ponteiro numa tela reduzida no celular.
        private static void DrawMarker(IntPtr hdc, int cx, int cy, int radius)
        {
            using var g = Graphics.FromHdc(hdc);
            g.SmoothingMode = System.Drawing.Drawing2D.SmoothingMode.AntiAlias;
            using var outer = new Pen(Color.White, Math.Max(4, radius / 5f));
            using var inner = new Pen(Color.FromArgb(167, 139, 250), Math.Max(2, radius / 10f));
            g.DrawEllipse(outer, cx - radius, cy - radius, radius * 2, radius * 2);
            g.DrawEllipse(inner, cx - radius, cy - radius, radius * 2, radius * 2);
        }

        internal static bool TryMapCursorToDisplay(
            Point cursorLogicalPos,
            Rectangle logicalBounds,
            Size physicalSize,
            out Point mappedPos)
        {
            mappedPos = Point.Empty;
            if (logicalBounds.Width <= 0 || logicalBounds.Height <= 0 ||
                physicalSize.Width <= 0 || physicalSize.Height <= 0)
            {
                return false;
            }

            if (cursorLogicalPos.X < logicalBounds.Left || cursorLogicalPos.X >= logicalBounds.Right ||
                cursorLogicalPos.Y < logicalBounds.Top || cursorLogicalPos.Y >= logicalBounds.Bottom)
            {
                return false;
            }

            double scaleX = (double)physicalSize.Width / logicalBounds.Width;
            double scaleY = (double)physicalSize.Height / logicalBounds.Height;
            int relX = (int)Math.Round((cursorLogicalPos.X - logicalBounds.Left) * scaleX);
            int relY = (int)Math.Round((cursorLogicalPos.Y - logicalBounds.Top) * scaleY);
            mappedPos = new Point(relX, relY);
            return true;
        }

        private static void DrawCursor(IntPtr hdc, Rectangle logicalBounds, Size physicalSize, int radius)
        {
            var ci = new CURSORINFO { cbSize = Marshal.SizeOf<CURSORINFO>() };
            if (!GetCursorInfo(ref ci) || (ci.flags & CURSOR_SHOWING) == 0 || ci.hCursor == IntPtr.Zero) return;

            var cursorPos = new Point(ci.ptScreenPos.X, ci.ptScreenPos.Y);
            if (!TryMapCursorToDisplay(cursorPos, logicalBounds, physicalSize, out var mappedPos)) return;

            if (!GetIconInfo(ci.hCursor, out var info)) return;
            try
            {
                int x = mappedPos.X - info.xHotspot;
                int y = mappedPos.Y - info.yHotspot;
                DrawMarker(hdc, mappedPos.X, mappedPos.Y, radius);
                DrawIconEx(hdc, x, y, ci.hCursor, 0, 0, 0, IntPtr.Zero, DI_NORMAL);
            }
            finally
            {
                if (info.hbmMask != IntPtr.Zero) DeleteObject(info.hbmMask);
                if (info.hbmColor != IntPtr.Zero) DeleteObject(info.hbmColor);
            }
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

        internal void InvalidateDisplayCache()
        {
            lock (_displayCacheLock)
            {
                _displayCacheVersion++;
                Volatile.Write(ref _displayCache, null);
            }
        }

        internal void NotifyDisplaySettingsChanged()
        {
            OnDisplaySettingsChanged(null, EventArgs.Empty);
        }

        private void OnDisplaySettingsChanged(object? sender, EventArgs e)
        {
            InvalidateDisplayCache();
        }

        private DisplaySnapshot GetDisplaySnapshot(bool forceRefresh = false)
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

        private DisplayDescriptor ResolveDisplayCached(string? displayId)
        {
            var snapshot = GetDisplaySnapshot();
            if (!string.IsNullOrWhiteSpace(displayId) &&
                !TryFindDisplay(snapshot.Descriptors, displayId, out _))
            {
                InvalidateDisplayCache();
                snapshot = GetDisplaySnapshot(forceRefresh: true);
            }

            return ResolveDisplay(snapshot.Descriptors, displayId);
        }

        private bool TryResolveDisplayCached(string? displayId, out DisplayDescriptor display)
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
                InvalidateDisplayCache();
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

        public IReadOnlyList<DisplayInfo> GetDisplays()
        {
            ObjectDisposedException.ThrowIf(Volatile.Read(ref _disposed), this);
            return GetDisplaySnapshot().Infos;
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

        public async Task<byte[]> CapturePreviewAsync(double scale, int quality, int maxShortSide, string? displayId, CancellationToken cancellationToken = default)
        {
            ObjectDisposedException.ThrowIf(Volatile.Read(ref _disposed), this);
            cancellationToken.ThrowIfCancellationRequested();

            // Consulta bounds fora da thread worker para nunca criar janelas ou hooks WinForms nela.
            var display = ResolveDisplayCached(displayId);
            EnsureWorkerStarted();

            var workItem = new CaptureWorkItem(display.LogicalBounds, display.PhysicalBounds, scale, quality, maxShortSide);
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

        async Task<StreamCaptureResult> IStreamingDesktopCaptureProvider.CaptureStreamFrameAsync(
            double scale,
            int quality,
            int maxShortSide,
            string? displayId,
            CancellationToken cancellationToken)
        {
            ObjectDisposedException.ThrowIf(Volatile.Read(ref _disposed), this);
            cancellationToken.ThrowIfCancellationRequested();

            bool hasDisplay = TryResolveDisplayCached(displayId, out var display);
            EnsureWorkerStarted();

            var workItem = new StreamCaptureWorkItem(
                hasDisplay,
                display.LogicalBounds,
                display.PhysicalBounds,
                scale,
                quality,
                maxShortSide);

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

            var display = ResolveDisplayCached(displayId);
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
            IntPtr hDesktop = _backend.OpenInputDesktop(DESKTOP_CAPTURE_ACCESS, out int openErr);
            if (hDesktop == IntPtr.Zero)
            {
                ReleaseCurrentDesktop(initialDesktop);
                InvalidateDisplayCache();
                if (openErr == ERROR_ACCESS_DENIED)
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

                frame = _backend.CaptureFromBoundDesktop(request.LogicalBounds, request.PhysicalBounds, request.Scale, request.Quality, request.MaxShortSide);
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
            IntPtr hDesktop = _backend.OpenInputDesktop(DESKTOP_CAPTURE_ACCESS, out int openErr);
            if (hDesktop == IntPtr.Zero)
            {
                ReleaseCurrentDesktop(initialDesktop);
                InvalidateDisplayCache();
                return StreamCaptureResult.NotReady(
                    openErr == ERROR_ACCESS_DENIED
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
                    request.MaxShortSide);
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

            public CaptureWorkItem(Rectangle logicalBounds, Rectangle physicalBounds, double scale, int? quality, int maxShortSide)
            {
                LogicalBounds = logicalBounds;
                PhysicalBounds = physicalBounds;
                Scale = scale;
                Quality = quality;
                MaxShortSide = maxShortSide;
            }

            public Rectangle LogicalBounds { get; }
            public Rectangle PhysicalBounds { get; }
            public double Scale { get; }
            public int? Quality { get; }
            public int MaxShortSide { get; }
            public Task<CapturedFrame> Task => _tcs.Task;
            public override bool IsCanceled => _tcs.Task.IsCanceled;

            public void TrySetResult(CapturedFrame frame) => _tcs.TrySetResult(frame);
            public void TrySetCanceled() => _tcs.TrySetCanceled();
            public override void TrySetException(Exception exception) => _tcs.TrySetException(exception);
        }

        private sealed class StreamCaptureWorkItem : WorkItem
        {
            private readonly TaskCompletionSource<StreamCaptureResult> _tcs = new(TaskCreationOptions.RunContinuationsAsynchronously);

            public StreamCaptureWorkItem(bool hasDisplay, Rectangle logicalBounds, Rectangle physicalBounds, double scale, int quality, int maxShortSide)
            {
                HasDisplay = hasDisplay;
                LogicalBounds = logicalBounds;
                PhysicalBounds = physicalBounds;
                Scale = scale;
                Quality = quality;
                MaxShortSide = maxShortSide;
            }

            public bool HasDisplay { get; }
            public Rectangle LogicalBounds { get; }
            public Rectangle PhysicalBounds { get; }
            public double Scale { get; }
            public int Quality { get; }
            public int MaxShortSide { get; }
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

        private sealed class Win32DesktopCaptureBackend : IDesktopCaptureBackend
        {
            private const int InitialJpegStreamCapacity = 64 * 1024;

            private static class JpegCodecHolder
            {
                public static readonly ImageCodecInfo Instance = Array.Find(
                    ImageCodecInfo.GetImageEncoders(), codec => codec.FormatID == ImageFormat.Jpeg.Guid)!;
            }

            // Recursos GDI/GDI+/Stream pertencentes exclusivamente à thread worker deste provedor.
            private IntPtr _memDc;
            private IntPtr _hDib;
            private IntPtr _oldBitmap;
            private Bitmap? _dibBitmap;
            private int _captureWidth;
            private int _captureHeight;

            private Bitmap? _resizedBitmap;
            private Graphics? _resizedGraphics;
            private int _resizedWidth;
            private int _resizedHeight;

            private EncoderParameters? _encoderParams;
            private int? _cachedQuality;
            private MemoryStream? _jpegStream;

            public DesktopSessionState CheckSessionState()
            {
                if (!OperatingSystem.IsWindows())
                {
                    return DesktopSessionState.NotInteractive;
                }

                var primary = Screen.PrimaryScreen;
                if (primary == null || primary.Bounds.Width <= 0 || primary.Bounds.Height <= 0)
                {
                    return DesktopSessionState.NotInteractive;
                }

                // Verifica se o desktop de entrada está acessível na sessão interativa
                IntPtr hDesktop = WindowsDesktopCaptureProvider.OpenInputDesktop(0, false, DESKTOP_SWITCHDESKTOP);
                if (hDesktop == IntPtr.Zero)
                {
                    int error = Marshal.GetLastWin32Error();
                    if (error == ERROR_ACCESS_DENIED)
                    {
                        // Workstation locked ou Secure Desktop (UAC / Winlogon)
                        return DesktopSessionState.SessionLocked;
                    }

                    return DesktopSessionState.NotInteractive;
                }

                WindowsDesktopCaptureProvider.CloseDesktop(hDesktop);
                return DesktopSessionState.Ready;
            }

            public IReadOnlyList<DisplayDescriptor> GetDisplays()
            {
                if (!OperatingSystem.IsWindows())
                {
                    return Array.Empty<DisplayDescriptor>();
                }

                var raw = new List<(string DeviceName, bool IsPrimary, Rectangle LogicalBounds, Rectangle PhysicalBounds)>();

                EnumDisplayMonitors(IntPtr.Zero, IntPtr.Zero, (IntPtr hMonitor, IntPtr _, ref RECT _, IntPtr _) =>
                {
                    var mi = new MONITORINFOEX { cbSize = Marshal.SizeOf<MONITORINFOEX>() };
                    if (!GetMonitorInfo(hMonitor, ref mi))
                    {
                        return true;
                    }

                    int logicalW = mi.rcMonitor.Right - mi.rcMonitor.Left;
                    int logicalH = mi.rcMonitor.Bottom - mi.rcMonitor.Top;
                    if (logicalW <= 0 || logicalH <= 0)
                    {
                        return true;
                    }

                    var logical = new Rectangle(mi.rcMonitor.Left, mi.rcMonitor.Top, logicalW, logicalH);
                    var physical = logical;

                    if (!string.IsNullOrWhiteSpace(mi.szDevice))
                    {
                        var dm = new DEVMODE { dmSize = (short)Marshal.SizeOf<DEVMODE>() };
                        if (EnumDisplaySettings(mi.szDevice, ENUM_CURRENT_SETTINGS, ref dm) &&
                            dm.dmPelsWidth > 0 && dm.dmPelsHeight > 0)
                        {
                            physical = new Rectangle(dm.dmPositionX, dm.dmPositionY, dm.dmPelsWidth, dm.dmPelsHeight);
                        }
                    }

                    bool isPrimary = (mi.dwFlags & MONITORINFOF_PRIMARY) != 0;
                    raw.Add((mi.szDevice ?? string.Empty, isPrimary, logical, physical));
                    return true;
                }, IntPtr.Zero);

                if (raw.Count == 0)
                {
                    var primary = Screen.PrimaryScreen;
                    if (primary == null || primary.Bounds.Width <= 0 || primary.Bounds.Height <= 0)
                    {
                        return Array.Empty<DisplayDescriptor>();
                    }

                    raw.Add((primary.DeviceName ?? "DISPLAY1", true, primary.Bounds, primary.Bounds));
                }

                var ordered = raw
                    .OrderByDescending(d => d.IsPrimary)
                    .ThenBy(d => d.PhysicalBounds.X)
                    .ThenBy(d => d.PhysicalBounds.Y)
                    .ThenBy(d => d.DeviceName, StringComparer.OrdinalIgnoreCase)
                    .ToList();

                var result = new List<DisplayDescriptor>(ordered.Count);
                for (int i = 0; i < ordered.Count; i++)
                {
                    int index = i + 1;
                    var item = ordered[i];
                    string id = NormalizeDisplayId(item.DeviceName, index);
                    var info = new DisplayInfo
                    {
                        Id = id,
                        Index = index,
                        Name = $"Monitor {index}",
                        IsPrimary = item.IsPrimary,
                        X = item.PhysicalBounds.X,
                        Y = item.PhysicalBounds.Y,
                        Width = item.PhysicalBounds.Width,
                        Height = item.PhysicalBounds.Height
                    };
                    result.Add(new DisplayDescriptor(info, item.LogicalBounds, item.PhysicalBounds));
                }

                return result;
            }

            public IntPtr GetCurrentThreadDesktop()
            {
                if (!OperatingSystem.IsWindows())
                {
                    return IntPtr.Zero;
                }

                return GetThreadDesktop(GetCurrentThreadId());
            }

            public IntPtr OpenInputDesktop(uint desiredAccess, out int win32Error)
            {
                if (!OperatingSystem.IsWindows())
                {
                    win32Error = 0;
                    return IntPtr.Zero;
                }

                IntPtr hDesktop = WindowsDesktopCaptureProvider.OpenInputDesktop(0, false, desiredAccess);
                win32Error = hDesktop == IntPtr.Zero ? Marshal.GetLastWin32Error() : 0;
                return hDesktop;
            }

            public bool SetThreadDesktop(IntPtr hDesktop, out int win32Error)
            {
                bool ok = WindowsDesktopCaptureProvider.SetThreadDesktop(hDesktop);
                win32Error = ok ? 0 : Marshal.GetLastWin32Error();
                return ok;
            }

            public bool CloseDesktop(IntPtr hDesktop)
            {
                return WindowsDesktopCaptureProvider.CloseDesktop(hDesktop);
            }

            public CapturedFrame CaptureFromBoundDesktop(Rectangle logicalBounds, Rectangle physicalBounds, double scale, int? quality, int maxShortSide)
            {
                var stream = CaptureToJpegStream(logicalBounds, physicalBounds, scale, quality, maxShortSide, out int capturedWidth, out int capturedHeight);
                int length = (int)stream.Length;
                var bytes = new byte[length];
                Buffer.BlockCopy(stream.GetBuffer(), 0, bytes, 0, length);
                return new CapturedFrame(bytes, capturedWidth, capturedHeight);
            }

            public PooledCapturedFrame CapturePooledFromBoundDesktop(Rectangle logicalBounds, Rectangle physicalBounds, double scale, int? quality, int maxShortSide)
            {
                var stream = CaptureToJpegStream(logicalBounds, physicalBounds, scale, quality, maxShortSide, out int capturedWidth, out int capturedHeight);
                int length = (int)stream.Length;
                byte[] pooled = ArrayPool<byte>.Shared.Rent(length);
                Buffer.BlockCopy(stream.GetBuffer(), 0, pooled, 0, length);
                return new PooledCapturedFrame(pooled, length, capturedWidth, capturedHeight, ReturnToPool: true);
            }

            public void ReleaseCaptureResources()
            {
                DisposeResizedSurface();
                DisposeCaptureSurface();

                if (_encoderParams != null)
                {
                    if (_encoderParams.Param != null)
                    {
                        for (int i = 0; i < _encoderParams.Param.Length; i++)
                        {
                            _encoderParams.Param[i]?.Dispose();
                        }
                    }
                    _encoderParams.Dispose();
                    _encoderParams = null;
                    _cachedQuality = null;
                }

                _jpegStream?.Dispose();
                _jpegStream = null;
            }

            private MemoryStream CaptureToJpegStream(
                Rectangle logicalBounds,
                Rectangle physicalBounds,
                double scale,
                int? quality,
                int maxShortSide,
                out int capturedWidth,
                out int capturedHeight)
            {
                int srcX = physicalBounds.X;
                int srcY = physicalBounds.Y;
                capturedWidth = physicalBounds.Width > 0 ? physicalBounds.Width : logicalBounds.Width;
                capturedHeight = physicalBounds.Height > 0 ? physicalBounds.Height : logicalBounds.Height;

                IntPtr sDC = GetDC(IntPtr.Zero);
                if (sDC == IntPtr.Zero)
                {
                    ReleaseCaptureResources();
                    throw new Win32Exception(Marshal.GetLastWin32Error(), "Falha ao obter DC do monitor.");
                }

                try
                {
                    // Fallback DPI-aware para monitor principal caso EnumDisplaySettings não tenha retornado dimensões físicas.
                    if (physicalBounds == logicalBounds && physicalBounds.X == 0 && physicalBounds.Y == 0)
                    {
                        int physWidth = GetDeviceCaps(sDC, DESKTOPHORZRES);
                        int physHeight = GetDeviceCaps(sDC, DESKTOPVERTRES);
                        if (physWidth > 0 && physHeight > 0)
                        {
                            capturedWidth = physWidth;
                            capturedHeight = physHeight;
                        }
                    }

                    EnsureCaptureSurface(sDC, capturedWidth, capturedHeight);

                    bool ok = BitBlt(_memDc, 0, 0, capturedWidth, capturedHeight, sDC, srcX, srcY, SRCCOPY);
                    if (!ok)
                    {
                        int bitBltErr = Marshal.GetLastWin32Error();
                        throw new Win32Exception(bitBltErr, $"BitBlt falhou com código de erro {bitBltErr}.");
                    }

                    // Processo sem DPI-awareness lê o cursor em coordenadas lógicas; aplica offset e escala do monitor alvo.
                    DrawCursor(_memDc, logicalBounds, new Size(capturedWidth, capturedHeight), Math.Max(24, capturedHeight / 45));
                    GdiFlush();

                    _jpegStream ??= new MemoryStream(InitialJpegStreamCapacity);
                    _jpegStream.SetLength(0);
                    _jpegStream.Position = 0;

                    if (quality.HasValue)
                    {
                        var size = PreviewSize(capturedWidth, capturedHeight, scale, maxShortSide);
                        Bitmap sourceToEncode;
                        if (size.Width != capturedWidth || size.Height != capturedHeight)
                        {
                            EnsureResizedSurface(size);
                            _resizedGraphics!.DrawImage(_dibBitmap!, 0, 0, size.Width, size.Height);
                            sourceToEncode = _resizedBitmap!;
                        }
                        else
                        {
                            sourceToEncode = _dibBitmap!;
                        }

                        var parameters = EnsureEncoderParameters(quality.Value);
                        sourceToEncode.Save(_jpegStream, JpegCodecHolder.Instance, parameters);
                    }
                    else
                    {
                        _dibBitmap!.Save(_jpegStream, ImageFormat.Jpeg);
                    }

                    return _jpegStream;
                }
#pragma warning disable CA1031 // Libera handles GDI/GDI+ reutilizáveis em qualquer falha de dispositivo antes de propagar
                catch
                {
                    ReleaseCaptureResources();
                    throw;
                }
#pragma warning restore CA1031
                finally
                {
                    ReleaseDC(IntPtr.Zero, sDC);
                }
            }

            private void EnsureCaptureSurface(IntPtr screenDc, int width, int height)
            {
                if (_memDc != IntPtr.Zero &&
                    _hDib != IntPtr.Zero &&
                    _dibBitmap != null &&
                    _captureWidth == width &&
                    _captureHeight == height)
                {
                    return;
                }

                DisposeCaptureSurface();

                IntPtr memDc = CreateCompatibleDC(screenDc);
                if (memDc == IntPtr.Zero)
                {
                    throw new Win32Exception(Marshal.GetLastWin32Error(), "Falha ao criar DC compatível em memória.");
                }

                var bmi = new BITMAPINFO
                {
                    bmiHeader = new BITMAPINFOHEADER
                    {
                        biSize = (uint)Marshal.SizeOf<BITMAPINFOHEADER>(),
                        biWidth = width,
                        biHeight = -height, // Top-down DIB para compatibilidade direta com GDI+ Bitmap
                        biPlanes = 1,
                        biBitCount = 32,
                        biCompression = BI_RGB
                    }
                };

                IntPtr hDib = CreateDIBSection(memDc, ref bmi, DIB_RGB_COLORS, out IntPtr bits, IntPtr.Zero, 0);
                if (hDib == IntPtr.Zero || bits == IntPtr.Zero)
                {
                    int err = Marshal.GetLastWin32Error();
                    if (hDib != IntPtr.Zero)
                    {
                        DeleteObject(hDib);
                    }
                    DeleteDC(memDc);
                    throw new Win32Exception(err, "Falha ao alocar DIB section GDI.");
                }

                IntPtr oldBitmap = SelectObject(memDc, hDib);
                if (oldBitmap == IntPtr.Zero)
                {
                    int err = Marshal.GetLastWin32Error();
                    DeleteObject(hDib);
                    DeleteDC(memDc);
                    throw new Win32Exception(err, "Falha ao selecionar DIB section no DC em memória.");
                }

                Bitmap dibBitmap;
                try
                {
                    dibBitmap = new Bitmap(width, height, width * 4, PixelFormat.Format32bppRgb, bits);
                }
                catch
                {
                    SelectObject(memDc, oldBitmap);
                    DeleteObject(hDib);
                    DeleteDC(memDc);
                    throw;
                }

                _memDc = memDc;
                _hDib = hDib;
                _oldBitmap = oldBitmap;
                _dibBitmap = dibBitmap;
                _captureWidth = width;
                _captureHeight = height;
            }

            private void DisposeCaptureSurface()
            {
                _dibBitmap?.Dispose();
                _dibBitmap = null;

                if (_memDc != IntPtr.Zero && _oldBitmap != IntPtr.Zero)
                {
                    SelectObject(_memDc, _oldBitmap);
                    _oldBitmap = IntPtr.Zero;
                }

                if (_hDib != IntPtr.Zero)
                {
                    DeleteObject(_hDib);
                    _hDib = IntPtr.Zero;
                }

                if (_memDc != IntPtr.Zero)
                {
                    DeleteDC(_memDc);
                    _memDc = IntPtr.Zero;
                }

                _captureWidth = 0;
                _captureHeight = 0;
            }

            private void EnsureResizedSurface(Size size)
            {
                if (_resizedBitmap != null &&
                    _resizedGraphics != null &&
                    _resizedWidth == size.Width &&
                    _resizedHeight == size.Height)
                {
                    return;
                }

                DisposeResizedSurface();

                var bitmap = new Bitmap(size.Width, size.Height, PixelFormat.Format32bppRgb);
                try
                {
                    var graphics = Graphics.FromImage(bitmap);
                    graphics.CompositingMode = CompositingMode.SourceCopy;
                    graphics.InterpolationMode = InterpolationMode.Bilinear;
                    _resizedBitmap = bitmap;
                    _resizedGraphics = graphics;
                    _resizedWidth = size.Width;
                    _resizedHeight = size.Height;
                }
                catch
                {
                    bitmap.Dispose();
                    throw;
                }
            }

            private void DisposeResizedSurface()
            {
                _resizedGraphics?.Dispose();
                _resizedGraphics = null;
                _resizedBitmap?.Dispose();
                _resizedBitmap = null;
                _resizedWidth = 0;
                _resizedHeight = 0;
            }

            private EncoderParameters EnsureEncoderParameters(int quality)
            {
                if (_encoderParams != null && _cachedQuality == quality)
                {
                    return _encoderParams;
                }

                if (_encoderParams != null)
                {
                    if (_encoderParams.Param != null)
                    {
                        for (int i = 0; i < _encoderParams.Param.Length; i++)
                        {
                            _encoderParams.Param[i]?.Dispose();
                        }
                    }
                    _encoderParams.Dispose();
                    _encoderParams = null;
                }

                var parameters = new EncoderParameters(1);
                parameters.Param[0] = new EncoderParameter(Encoder.Quality, (long)quality);
                _encoderParams = parameters;
                _cachedQuality = quality;
                return parameters;
            }
        }
    }
}
