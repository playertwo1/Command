using System;
using System.Collections.Generic;
using System.Threading;
using System.Threading.Tasks;
using Command.Models;

namespace Command.Services
{
    public enum DesktopSessionState
    {
        Ready,
        SessionLocked,
        SecureDesktop,
        NotInteractive
    }

    public interface IDesktopCaptureProvider
    {
        DesktopSessionState CheckSessionState();
        byte[] CapturePreview(double scale, int quality, int maxShortSide);
        byte[] CapturePrimaryScreen(out int width, out int height);

        IReadOnlyList<DisplayInfo> GetDisplays() => Array.Empty<DisplayInfo>();

        byte[] CaptureDisplay(string? displayId, out int width, out int height)
            => CapturePrimaryScreen(out width, out height);

        byte[] CapturePreview(double scale, int quality, int maxShortSide, string? displayId)
            => CapturePreview(scale, quality, maxShortSide);

        Task<DesktopSessionState> CheckSessionStateAsync(CancellationToken cancellationToken = default)
        {
            cancellationToken.ThrowIfCancellationRequested();
            return Task.FromResult(CheckSessionState());
        }

        Task<byte[]> CapturePreviewAsync(double scale, int quality, int maxShortSide, CancellationToken cancellationToken = default)
        {
            cancellationToken.ThrowIfCancellationRequested();
            return Task.FromResult(CapturePreview(scale, quality, maxShortSide));
        }

        Task<byte[]> CapturePreviewAsync(double scale, int quality, int maxShortSide, string? displayId, CancellationToken cancellationToken = default)
        {
            cancellationToken.ThrowIfCancellationRequested();
            if (string.IsNullOrWhiteSpace(displayId))
            {
                return CapturePreviewAsync(scale, quality, maxShortSide, cancellationToken);
            }
            return Task.FromResult(CapturePreview(scale, quality, maxShortSide, displayId));
        }
    }
}
