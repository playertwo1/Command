using System.IO;
using System.Threading;
using System.Threading.Tasks;

namespace Command.Services
{
    public interface IScreenStreamService
    {
        bool IsStreamingActive { get; }
        Task WriteStreamAsync(Stream outputStream, int fps, int quality, double scale, CancellationToken cancellationToken, int maxShortSide = 0);
        Task WriteStreamAsync(Stream outputStream, int fps, int quality, double scale, CancellationToken cancellationToken, int maxShortSide, string? displayId)
            => WriteStreamAsync(outputStream, fps, quality, scale, cancellationToken, maxShortSide);
    }
}
