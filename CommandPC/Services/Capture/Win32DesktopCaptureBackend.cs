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
using System.Windows.Forms;
using Command.Interop;
using Command.Models;

namespace Command.Services
{
    internal sealed class Win32DesktopCaptureBackend : IDesktopCaptureBackend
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
            IntPtr hDesktop = DesktopCaptureNativeMethods.OpenInputDesktop(
                0,
                false,
                DesktopCaptureNativeMethods.DESKTOP_SWITCHDESKTOP);
            if (hDesktop == IntPtr.Zero)
            {
                int error = Marshal.GetLastWin32Error();
                if (error == DesktopCaptureNativeMethods.ERROR_ACCESS_DENIED)
                {
                    // Workstation locked ou Secure Desktop (UAC / Winlogon)
                    return DesktopSessionState.SessionLocked;
                }

                return DesktopSessionState.NotInteractive;
            }

            DesktopCaptureNativeMethods.CloseDesktop(hDesktop);
            return DesktopSessionState.Ready;
        }

        public IReadOnlyList<DisplayDescriptor> GetDisplays()
        {
            if (!OperatingSystem.IsWindows())
            {
                return Array.Empty<DisplayDescriptor>();
            }

            var raw = new List<(string DeviceName, bool IsPrimary, Rectangle LogicalBounds, Rectangle PhysicalBounds)>();

            User32NativeMethods.EnumDisplayMonitors(
                IntPtr.Zero,
                IntPtr.Zero,
                (IntPtr hMonitor, IntPtr _, ref User32NativeMethods.RECT _, IntPtr _) =>
                {
                    var mi = new User32NativeMethods.MONITORINFOEX
                    {
                        cbSize = (uint)Marshal.SizeOf<User32NativeMethods.MONITORINFOEX>()
                    };
                    if (!User32NativeMethods.GetMonitorInfo(hMonitor, ref mi))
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
                    string deviceName = mi.GetDeviceName();

                    if (!string.IsNullOrWhiteSpace(deviceName))
                    {
                        var dm = new DesktopCaptureNativeMethods.DEVMODE
                        {
                            dmSize = (short)Marshal.SizeOf<DesktopCaptureNativeMethods.DEVMODE>()
                        };
                        if (DesktopCaptureNativeMethods.EnumDisplaySettings(
                                deviceName,
                                DesktopCaptureNativeMethods.ENUM_CURRENT_SETTINGS,
                                ref dm) &&
                            dm.dmPelsWidth > 0 && dm.dmPelsHeight > 0)
                        {
                            physical = new Rectangle(dm.dmPositionX, dm.dmPositionY, dm.dmPelsWidth, dm.dmPelsHeight);
                        }
                    }

                    bool isPrimary = (mi.dwFlags & DesktopCaptureNativeMethods.MONITORINFOF_PRIMARY) != 0;
                    raw.Add((deviceName, isPrimary, logical, physical));
                    return true;
                },
                IntPtr.Zero);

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
                string id = DisplayTopologyCache.NormalizeDisplayId(item.DeviceName, index);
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

            return DesktopCaptureNativeMethods.GetThreadDesktop(Kernel32NativeMethods.GetCurrentThreadId());
        }

        public IntPtr OpenInputDesktop(uint desiredAccess, out int win32Error)
        {
            if (!OperatingSystem.IsWindows())
            {
                win32Error = 0;
                return IntPtr.Zero;
            }

            IntPtr hDesktop = DesktopCaptureNativeMethods.OpenInputDesktop(0, false, desiredAccess);
            win32Error = hDesktop == IntPtr.Zero ? Marshal.GetLastWin32Error() : 0;
            return hDesktop;
        }

        public bool SetThreadDesktop(IntPtr hDesktop, out int win32Error)
        {
            bool ok = DesktopCaptureNativeMethods.SetThreadDesktop(hDesktop);
            win32Error = ok ? 0 : Marshal.GetLastWin32Error();
            return ok;
        }

        public bool CloseDesktop(IntPtr hDesktop)
        {
            return DesktopCaptureNativeMethods.CloseDesktop(hDesktop);
        }

        public CapturedFrame CaptureFromBoundDesktop(Rectangle logicalBounds, Rectangle physicalBounds, double scale, int? quality, int maxShortSide)
            => CaptureFromBoundDesktop(logicalBounds, physicalBounds, scale, quality, maxShortSide, showCursor: true);

        public CapturedFrame CaptureFromBoundDesktop(Rectangle logicalBounds, Rectangle physicalBounds, double scale, int? quality, int maxShortSide, bool showCursor)
        {
            var stream = CaptureToJpegStream(logicalBounds, physicalBounds, scale, quality, maxShortSide, showCursor, out int capturedWidth, out int capturedHeight);
            int length = (int)stream.Length;
            var bytes = new byte[length];
            Buffer.BlockCopy(stream.GetBuffer(), 0, bytes, 0, length);
            return new CapturedFrame(bytes, capturedWidth, capturedHeight);
        }

        public PooledCapturedFrame CapturePooledFromBoundDesktop(Rectangle logicalBounds, Rectangle physicalBounds, double scale, int? quality, int maxShortSide)
            => CapturePooledFromBoundDesktop(logicalBounds, physicalBounds, scale, quality, maxShortSide, showCursor: true);

        public PooledCapturedFrame CapturePooledFromBoundDesktop(Rectangle logicalBounds, Rectangle physicalBounds, double scale, int? quality, int maxShortSide, bool showCursor)
        {
            var stream = CaptureToJpegStream(logicalBounds, physicalBounds, scale, quality, maxShortSide, showCursor, out int capturedWidth, out int capturedHeight);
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
            bool showCursor,
            out int capturedWidth,
            out int capturedHeight)
        {
            int srcX = physicalBounds.X;
            int srcY = physicalBounds.Y;
            capturedWidth = physicalBounds.Width > 0 ? physicalBounds.Width : logicalBounds.Width;
            capturedHeight = physicalBounds.Height > 0 ? physicalBounds.Height : logicalBounds.Height;

            IntPtr sDC = DesktopCaptureNativeMethods.GetDC(IntPtr.Zero);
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
                    int physWidth = DesktopCaptureNativeMethods.GetDeviceCaps(sDC, DesktopCaptureNativeMethods.DESKTOPHORZRES);
                    int physHeight = DesktopCaptureNativeMethods.GetDeviceCaps(sDC, DesktopCaptureNativeMethods.DESKTOPVERTRES);
                    if (physWidth > 0 && physHeight > 0)
                    {
                        capturedWidth = physWidth;
                        capturedHeight = physHeight;
                    }
                }

                EnsureCaptureSurface(sDC, capturedWidth, capturedHeight);

                bool ok = DesktopCaptureNativeMethods.BitBlt(
                    _memDc,
                    0,
                    0,
                    capturedWidth,
                    capturedHeight,
                    sDC,
                    srcX,
                    srcY,
                    DesktopCaptureNativeMethods.SRCCOPY);
                if (!ok)
                {
                    int bitBltErr = Marshal.GetLastWin32Error();
                    throw new Win32Exception(bitBltErr, $"BitBlt falhou com código de erro {bitBltErr}.");
                }

                // Processo sem DPI-awareness lê o cursor em coordenadas lógicas; aplica offset e escala do monitor alvo.
                if (showCursor)
                {
                    DesktopCursorOverlay.DrawCursor(_memDc, logicalBounds, new Size(capturedWidth, capturedHeight), Math.Max(24, capturedHeight / 45));
                }
                DesktopCaptureNativeMethods.GdiFlush();

                _jpegStream ??= new MemoryStream(InitialJpegStreamCapacity);
                _jpegStream.SetLength(0);
                _jpegStream.Position = 0;

                if (quality.HasValue)
                {
                    var size = WindowsDesktopCaptureProvider.PreviewSize(capturedWidth, capturedHeight, scale, maxShortSide);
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
                DesktopCaptureNativeMethods.ReleaseDC(IntPtr.Zero, sDC);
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

            IntPtr memDc = DesktopCaptureNativeMethods.CreateCompatibleDC(screenDc);
            if (memDc == IntPtr.Zero)
            {
                throw new Win32Exception(Marshal.GetLastWin32Error(), "Falha ao criar DC compatível em memória.");
            }

            var bmi = new DesktopCaptureNativeMethods.BITMAPINFO
            {
                bmiHeader = new DesktopCaptureNativeMethods.BITMAPINFOHEADER
                {
                    biSize = (uint)Marshal.SizeOf<DesktopCaptureNativeMethods.BITMAPINFOHEADER>(),
                    biWidth = width,
                    biHeight = -height, // Top-down DIB para compatibilidade direta com GDI+ Bitmap
                    biPlanes = 1,
                    biBitCount = 32,
                    biCompression = DesktopCaptureNativeMethods.BI_RGB
                }
            };

            IntPtr hDib = DesktopCaptureNativeMethods.CreateDIBSection(
                memDc,
                ref bmi,
                DesktopCaptureNativeMethods.DIB_RGB_COLORS,
                out IntPtr bits,
                IntPtr.Zero,
                0);
            if (hDib == IntPtr.Zero || bits == IntPtr.Zero)
            {
                int err = Marshal.GetLastWin32Error();
                if (hDib != IntPtr.Zero)
                {
                    Gdi32NativeMethods.DeleteObject(hDib);
                }
                DesktopCaptureNativeMethods.DeleteDC(memDc);
                throw new Win32Exception(err, "Falha ao alocar DIB section GDI.");
            }

            IntPtr oldBitmap = DesktopCaptureNativeMethods.SelectObject(memDc, hDib);
            if (oldBitmap == IntPtr.Zero)
            {
                int err = Marshal.GetLastWin32Error();
                Gdi32NativeMethods.DeleteObject(hDib);
                DesktopCaptureNativeMethods.DeleteDC(memDc);
                throw new Win32Exception(err, "Falha ao selecionar DIB section no DC em memória.");
            }

            Bitmap dibBitmap;
            try
            {
                dibBitmap = new Bitmap(width, height, width * 4, PixelFormat.Format32bppRgb, bits);
            }
            catch
            {
                DesktopCaptureNativeMethods.SelectObject(memDc, oldBitmap);
                Gdi32NativeMethods.DeleteObject(hDib);
                DesktopCaptureNativeMethods.DeleteDC(memDc);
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
                DesktopCaptureNativeMethods.SelectObject(_memDc, _oldBitmap);
                _oldBitmap = IntPtr.Zero;
            }

            if (_hDib != IntPtr.Zero)
            {
                Gdi32NativeMethods.DeleteObject(_hDib);
                _hDib = IntPtr.Zero;
            }

            if (_memDc != IntPtr.Zero)
            {
                DesktopCaptureNativeMethods.DeleteDC(_memDc);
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
