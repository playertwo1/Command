using System;
using System.ComponentModel;
using System.Drawing;
using System.Drawing.Imaging;
using System.IO;
using System.Runtime.InteropServices;
using System.Threading;
using System.Threading.Channels;
using System.Threading.Tasks;
using System.Windows.Forms;

namespace Command.Services
{
    internal readonly record struct CapturedFrame(byte[] Bytes, int Width, int Height);

    internal interface IDesktopCaptureBackend
    {
        DesktopSessionState CheckSessionState();
        Size GetPrimaryScreenBounds();
        IntPtr GetCurrentThreadDesktop();
        IntPtr OpenInputDesktop(uint desiredAccess, out int win32Error);
        bool SetThreadDesktop(IntPtr hDesktop, out int win32Error);
        bool CloseDesktop(IntPtr hDesktop);
        CapturedFrame CaptureFromBoundDesktop(Size logicalBounds, double scale, int? quality, int maxShortSide);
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

        private static void DrawCursor(IntPtr hdc, double scaleX, double scaleY, int radius)
        {
            var ci = new CURSORINFO { cbSize = Marshal.SizeOf<CURSORINFO>() };
            if (!GetCursorInfo(ref ci) || (ci.flags & CURSOR_SHOWING) == 0 || ci.hCursor == IntPtr.Zero) return;
            if (!GetIconInfo(ci.hCursor, out var info)) return;
            try
            {
                int x = (int)Math.Round(ci.ptScreenPos.X * scaleX) - info.xHotspot;
                int y = (int)Math.Round(ci.ptScreenPos.Y * scaleY) - info.yHotspot;
                DrawMarker(hdc, x + info.xHotspot, y + info.yHotspot, radius);
                DrawIconEx(hdc, x, y, ci.hCursor, 0, 0, 0, IntPtr.Zero, DI_NORMAL);
            }
            finally
            {
                if (info.hbmMask != IntPtr.Zero) DeleteObject(info.hbmMask);
                if (info.hbmColor != IntPtr.Zero) DeleteObject(info.hbmColor);
            }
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
            => CaptureScreenSync(out width, out height, 1, null, 0);

        public byte[] CapturePreview(double scale, int quality, int maxShortSide)
            => CaptureScreenSync(out _, out _, scale, quality, maxShortSide);

        public async Task<byte[]> CapturePreviewAsync(double scale, int quality, int maxShortSide, CancellationToken cancellationToken = default)
        {
            ObjectDisposedException.ThrowIf(Volatile.Read(ref _disposed), this);
            cancellationToken.ThrowIfCancellationRequested();

            // Consulta bounds fora da thread worker para nunca criar janelas ou hooks WinForms nela.
            var bounds = _backend.GetPrimaryScreenBounds();
            EnsureWorkerStarted();

            var workItem = new CaptureWorkItem(bounds, scale, quality, maxShortSide);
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

        private byte[] CaptureScreenSync(out int width, out int height, double scale, int? quality, int maxShortSide)
        {
            ObjectDisposedException.ThrowIf(Volatile.Read(ref _disposed), this);

            var bounds = _backend.GetPrimaryScreenBounds();
            EnsureWorkerStarted();

            var workItem = new CaptureWorkItem(bounds, scale, quality, maxShortSide);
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

                frame = _backend.CaptureFromBoundDesktop(request.LogicalBounds, request.Scale, request.Quality, request.MaxShortSide);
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

            public CaptureWorkItem(Size logicalBounds, double scale, int? quality, int maxShortSide)
            {
                LogicalBounds = logicalBounds;
                Scale = scale;
                Quality = quality;
                MaxShortSide = maxShortSide;
            }

            public Size LogicalBounds { get; }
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

            public Size GetPrimaryScreenBounds()
            {
                var primary = Screen.PrimaryScreen;
                if (primary == null || primary.Bounds.Width <= 0 || primary.Bounds.Height <= 0)
                {
                    throw new InvalidOperationException("Monitor principal não encontrado ou sessão não interativa.");
                }

                return primary.Bounds.Size;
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

            public CapturedFrame CaptureFromBoundDesktop(Size logicalBounds, double scale, int? quality, int maxShortSide)
            {
                int capturedWidth = logicalBounds.Width;
                int capturedHeight = logicalBounds.Height;

                IntPtr sDC = GetDC(IntPtr.Zero);
                if (sDC == IntPtr.Zero)
                {
                    throw new Win32Exception(Marshal.GetLastWin32Error(), "Falha ao obter DC do monitor.");
                }

                try
                {
                    // DPI-aware: Obter resolução física nativa do monitor para evitar corte de tela em escalas > 100%
                    int physWidth = GetDeviceCaps(sDC, DESKTOPHORZRES);
                    int physHeight = GetDeviceCaps(sDC, DESKTOPVERTRES);
                    if (physWidth > 0 && physHeight > 0)
                    {
                        capturedWidth = physWidth;
                        capturedHeight = physHeight;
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
                            bool ok = BitBlt(mDC, 0, 0, capturedWidth, capturedHeight, sDC, 0, 0, SRCCOPY);
                            int bitBltErr = Marshal.GetLastWin32Error();
                            // Processo sem DPI-awareness lê o cursor em coordenadas lógicas.
                            if (ok) DrawCursor(mDC, (double)capturedWidth / logicalBounds.Width, (double)capturedHeight / logicalBounds.Height, Math.Max(24, capturedHeight / 45));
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
