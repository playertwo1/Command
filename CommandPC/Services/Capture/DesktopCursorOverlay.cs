using System;
using System.Drawing;
using System.Drawing.Drawing2D;
using System.Runtime.InteropServices;
using Command.Interop;

namespace Command.Services
{
    internal static class DesktopCursorOverlay
    {
        // Anel de contraste (branco + roxo do app) para achar o ponteiro numa tela reduzida no celular.
        private static void DrawMarker(IntPtr hdc, int cx, int cy, int radius)
        {
            using var g = Graphics.FromHdc(hdc);
            g.SmoothingMode = SmoothingMode.AntiAlias;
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

        internal static void DrawCursor(IntPtr hdc, Rectangle logicalBounds, Size physicalSize, int radius)
        {
            var ci = new DesktopCaptureNativeMethods.CURSORINFO
            {
                cbSize = Marshal.SizeOf<DesktopCaptureNativeMethods.CURSORINFO>()
            };
            if (!DesktopCaptureNativeMethods.GetCursorInfo(ref ci) ||
                (ci.flags & DesktopCaptureNativeMethods.CURSOR_SHOWING) == 0 ||
                ci.hCursor == IntPtr.Zero)
            {
                return;
            }

            var cursorPos = new Point(ci.ptScreenPos.X, ci.ptScreenPos.Y);
            if (!TryMapCursorToDisplay(cursorPos, logicalBounds, physicalSize, out var mappedPos))
            {
                return;
            }

            if (!DesktopCaptureNativeMethods.GetIconInfo(ci.hCursor, out var info))
            {
                return;
            }

            try
            {
                int x = mappedPos.X - info.xHotspot;
                int y = mappedPos.Y - info.yHotspot;
                DrawMarker(hdc, mappedPos.X, mappedPos.Y, radius);
                DesktopCaptureNativeMethods.DrawIconEx(
                    hdc,
                    x,
                    y,
                    ci.hCursor,
                    0,
                    0,
                    0,
                    IntPtr.Zero,
                    DesktopCaptureNativeMethods.DI_NORMAL);
            }
            finally
            {
                if (info.hbmMask != IntPtr.Zero)
                {
                    Gdi32NativeMethods.DeleteObject(info.hbmMask);
                }

                if (info.hbmColor != IntPtr.Zero)
                {
                    Gdi32NativeMethods.DeleteObject(info.hbmColor);
                }
            }
        }
    }
}
