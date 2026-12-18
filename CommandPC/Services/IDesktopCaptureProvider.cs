using System.Threading;
using System.Threading.Tasks;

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
    }
}
