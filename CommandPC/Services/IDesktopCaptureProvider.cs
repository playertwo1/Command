using System;
using System.Buffers;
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

    internal readonly struct StreamCaptureResult : IDisposable
    {
        private readonly byte[]? _buffer;
        private readonly int _length;
        private readonly bool _returnToPool;

        public DesktopSessionState SessionState { get; }

        public ReadOnlyMemory<byte> FrameBytes =>
            _buffer != null && _length > 0
                ? new ReadOnlyMemory<byte>(_buffer, 0, _length)
                : ReadOnlyMemory<byte>.Empty;

        private StreamCaptureResult(DesktopSessionState sessionState, byte[]? buffer, int length, bool returnToPool)
        {
            SessionState = sessionState;
            _buffer = buffer;
            _length = length;
            _returnToPool = returnToPool;
        }

        public static StreamCaptureResult Ready(byte[] buffer, int length, bool returnToPool)
            => new(DesktopSessionState.Ready, buffer, length, returnToPool);

        public static StreamCaptureResult NotReady(DesktopSessionState state)
            => new(state, null, 0, false);

        public void Dispose()
        {
            if (_returnToPool && _buffer != null)
            {
                ArrayPool<byte>.Shared.Return(_buffer);
            }
        }
    }

    internal interface IStreamingDesktopCaptureProvider
    {
        Task<StreamCaptureResult> CaptureStreamFrameAsync(
            double scale,
            int quality,
            int maxShortSide,
            string? displayId,
            CancellationToken cancellationToken = default);

        Task<StreamCaptureResult> CaptureStreamFrameAsync(
            double scale,
            int quality,
            int maxShortSide,
            string? displayId,
            bool showCursor,
            CancellationToken cancellationToken = default)
            => CaptureStreamFrameAsync(scale, quality, maxShortSide, displayId, cancellationToken);
    }

    public interface IDesktopCaptureProvider
    {
        DesktopSessionState CheckSessionState();
        byte[] CapturePreview(double scale, int quality, int maxShortSide);
        byte[] CapturePrimaryScreen(out int width, out int height);

        IReadOnlyList<DisplayInfo> GetDisplays() => Array.Empty<DisplayInfo>();

        void InvalidateDisplayCache() { }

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

        Task<byte[]> CapturePreviewAsync(double scale, int quality, int maxShortSide, string? displayId, bool showCursor, CancellationToken cancellationToken = default)
            => CapturePreviewAsync(scale, quality, maxShortSide, displayId, cancellationToken);
    }
}
