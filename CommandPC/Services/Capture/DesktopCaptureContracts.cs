using System;
using System.Collections.Generic;
using System.Drawing;
using Command.Models;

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

        CapturedFrame CaptureFromBoundDesktop(Rectangle logicalBounds, Rectangle physicalBounds, double scale, int? quality, int maxShortSide, bool showCursor)
            => CaptureFromBoundDesktop(logicalBounds, physicalBounds, scale, quality, maxShortSide);

        PooledCapturedFrame CapturePooledFromBoundDesktop(Rectangle logicalBounds, Rectangle physicalBounds, double scale, int? quality, int maxShortSide)
        {
            var frame = CaptureFromBoundDesktop(logicalBounds, physicalBounds, scale, quality, maxShortSide);
            return new PooledCapturedFrame(frame.Bytes, frame.Bytes.Length, frame.Width, frame.Height, ReturnToPool: false);
        }

        PooledCapturedFrame CapturePooledFromBoundDesktop(Rectangle logicalBounds, Rectangle physicalBounds, double scale, int? quality, int maxShortSide, bool showCursor)
        {
            if (showCursor)
            {
                return CapturePooledFromBoundDesktop(logicalBounds, physicalBounds, scale, quality, maxShortSide);
            }

            var frame = CaptureFromBoundDesktop(logicalBounds, physicalBounds, scale, quality, maxShortSide, showCursor);
            return new PooledCapturedFrame(frame.Bytes, frame.Bytes.Length, frame.Width, frame.Height, ReturnToPool: false);
        }

        void ReleaseCaptureResources()
        {
        }
    }
}
