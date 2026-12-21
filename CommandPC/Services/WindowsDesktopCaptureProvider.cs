using System;
using System.Collections.Generic;
using System.ComponentModel;
using System.Drawing;
using System.Drawing.Imaging;
using System.IO;
using System.Linq;
using System.Runtime.InteropServices;
using System.Threading;
using System.Threading.Channels;
using System.Threading.Tasks;
using System.Windows.Forms;
using Command.Models;

namespace Command.Services
{
    internal readonly record struct CapturedFrame(byte[] Bytes, int Width, int Height);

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
    }

    public class WindowsDesktopCaptureProvider : IDesktopCaptureProvider, IDisposable
    {
        private const uint DESKTOP_SWITCHDESKTOP = 0x0100;
        private const uint DESKTOP_CAPTURE_ACCESS = 0x01FF;
        private const int ERROR_ACCESS_DENIED = 5;
        private const int MaxQueuedRequests = 4;
        private static readonly TimeSpan DisposeJoinTimeout = TimeSpan.FromSeconds(5);
        private const uint SRCCOPY = 0x00CC0020;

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

        [DllImport("gdi32.dll", SetLastError = true)]
        private static extern IntPtr CreateCompatibleDC(IntPtr hdc);

        [DllImport("gdi32.dll", SetLastError = true)]
        private static extern IntPtr CreateCompatibleBitmap(IntPtr hdc, int nWidth, int nHeight);

        [DllImport("gdi32.dll", SetLastError = true)]
        private static extern IntPtr SelectObject(IntPtr hdc, IntPtr hgdiobj);

        [DllImport("gdi32.dll", SetLastError = true)]
        private static extern bool DeleteDC(IntPtr hdc);

        [DllImport("gdi32.dll", SetLastError = true)]
        private static extern bool DeleteObject(IntPtr hObject);

        [DllImport("gdi32.dll", SetLastError = true)]
        private static extern bool BitBlt(IntPtr hdcDest, int nXDest, int nYDest, int nWidth, int nHeight, IntPtr hdcSrc, int nXSrc, int nYSrc, uint dwRop);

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

        private readonly IDesktopCaptureBackend _backend;
        private readonly Channel<WorkItem> _queue = Channel.CreateBounded<WorkItem>(new BoundedChannelOptions(MaxQueuedRequests)
        {
            SingleReader = true,
            SingleWriter = false,
            FullMode = BoundedChannelFullMode.Wait
        });
        private readonly object _lifecycleLock = new();
        private Thread? _workerThread;
        private bool _disposed;
        // Acessado exclusivamente na thread worker persistente.
        private IntPtr _currentDesktop;

        public WindowsDesktopCaptureProvider()
            : this(Win32DesktopCaptureBackend.Instance)
        {
        }

        internal WindowsDesktopCaptureProvider(IDesktopCaptureBackend backend)
        {
            _backend = backend ?? throw new ArgumentNullException(nameof(backend));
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

        internal static DisplayDescriptor ResolveDisplay(IReadOnlyList<DisplayDescriptor> displays, string? displayId)
        {
            if (displays == null || displays.Count == 0)
            {
                throw new InvalidOperationException("Monitor não encontrado ou sessão não interativa.");
            }

            if (!string.IsNullOrWhiteSpace(displayId))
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
                        return d;
                    }
                }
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

        public IReadOnlyList<DisplayInfo> GetDisplays()
        {
            ObjectDisposedException.ThrowIf(Volatile.Read(ref _disposed), this);
            var descriptors = _backend.GetDisplays();
            if (descriptors.Count == 0)
            {
                return Array.Empty<DisplayInfo>();
            }

            var result = new DisplayInfo[descriptors.Count];
            for (int i = 0; i < descriptors.Count; i++)
            {
                result[i] = descriptors[i].Info;
            }
            return result;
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
            var display = ResolveDisplay(_backend.GetDisplays(), displayId);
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

        internal static Size PreviewSize(int width, int height, double scale, int maxShortSide)
        {
            if (maxShortSide > 0)
                scale = Math.Min(scale, (double)maxShortSide / Math.Min(width, height));

            return new Size(Math.Max(1, (int)(width * scale)), Math.Max(1, (int)(height * scale)));
        }

        private byte[] CaptureScreenSync(out int width, out int height, double scale, int? quality, int maxShortSide, string? displayId)
        {
            ObjectDisposedException.ThrowIf(Volatile.Read(ref _disposed), this);

            var display = ResolveDisplay(_backend.GetDisplays(), displayId);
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
            }
        }

        private CapturedFrame ExecuteCaptureOnWorker(CaptureWorkItem request, IntPtr initialDesktop)
        {
            IntPtr hDesktop = _backend.OpenInputDesktop(DESKTOP_CAPTURE_ACCESS, out int openErr);
            if (hDesktop == IntPtr.Zero)
            {
                ReleaseCurrentDesktop(initialDesktop);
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
                throw new InvalidOperationException($"Falha de captura da API do Windows: {ex.Message}", ex);
            }
#pragma warning restore CA1031

            if (frame.Bytes == null || frame.Bytes.Length == 0)
            {
                throw new InvalidOperationException("Falha ao codificar buffer de imagem capturado.");
            }

            return frame;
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
            lock (_lifecycleLock)
            {
                if (_disposed)
                {
                    return;
                }

                Volatile.Write(ref _disposed, true);
                _queue.Writer.TryComplete();
                worker = _workerThread;
            }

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

        private sealed class Win32DesktopCaptureBackend : IDesktopCaptureBackend
        {
            private static class JpegCodecHolder
            {
                public static readonly ImageCodecInfo Instance = Array.Find(
                    ImageCodecInfo.GetImageEncoders(), codec => codec.FormatID == ImageFormat.Jpeg.Guid)!;
            }

            public static Win32DesktopCaptureBackend Instance { get; } = new();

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
                int srcX = physicalBounds.X;
                int srcY = physicalBounds.Y;
                int capturedWidth = physicalBounds.Width > 0 ? physicalBounds.Width : logicalBounds.Width;
                int capturedHeight = physicalBounds.Height > 0 ? physicalBounds.Height : logicalBounds.Height;

                IntPtr sDC = GetDC(IntPtr.Zero);
                if (sDC == IntPtr.Zero)
                {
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

                    IntPtr mDC = CreateCompatibleDC(sDC);
                    if (mDC == IntPtr.Zero)
                    {
                        throw new Win32Exception(Marshal.GetLastWin32Error(), "Falha ao criar DC compatível em memória.");
                    }

                    try
                    {
                        IntPtr hBmp = CreateCompatibleBitmap(sDC, capturedWidth, capturedHeight);
                        if (hBmp == IntPtr.Zero)
                        {
                            throw new Win32Exception(Marshal.GetLastWin32Error(), "Falha ao alocar bitmap GDI compatível.");
                        }

                        try
                        {
                            IntPtr old = SelectObject(mDC, hBmp);
                            bool ok = BitBlt(mDC, 0, 0, capturedWidth, capturedHeight, sDC, srcX, srcY, SRCCOPY);
                            int bitBltErr = Marshal.GetLastWin32Error();
                            // Processo sem DPI-awareness lê o cursor em coordenadas lógicas; aplica offset e escala do monitor alvo.
                            if (ok) DrawCursor(mDC, logicalBounds, new Size(capturedWidth, capturedHeight), Math.Max(24, capturedHeight / 45));
                            SelectObject(mDC, old);

                            if (!ok)
                            {
                                throw new Win32Exception(bitBltErr, $"BitBlt falhou com código de erro {bitBltErr}.");
                            }

                            using var bmp = Image.FromHbitmap(hBmp);
                            using var ms = new MemoryStream();
                            if (quality.HasValue)
                            {
                                var size = PreviewSize(capturedWidth, capturedHeight, scale, maxShortSide);
                                using var resized = size == bmp.Size ? null : new Bitmap(bmp, size);
                                using var parameters = new EncoderParameters(1);
                                parameters.Param[0] = new EncoderParameter(Encoder.Quality, (long)quality.Value);
                                (resized ?? bmp).Save(ms, JpegCodecHolder.Instance, parameters);
                            }
                            else
                            {
                                bmp.Save(ms, ImageFormat.Jpeg);
                            }

                            return new CapturedFrame(ms.ToArray(), capturedWidth, capturedHeight);
                        }
                        finally
                        {
                            DeleteObject(hBmp);
                        }
                    }
                    finally
                    {
                        DeleteDC(mDC);
                    }
                }
                finally
                {
                    ReleaseDC(IntPtr.Zero, sDC);
                }
            }
        }
    }
}
