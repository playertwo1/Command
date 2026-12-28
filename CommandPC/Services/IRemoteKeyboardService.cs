using System;
using System.Net.WebSockets;
using System.Threading;
using System.Threading.Tasks;
using Command.Models;

namespace Command.Services
{
    public interface IRemoteKeyboardService
    {
        event Action<RemoteKeyboardStatusDto>? StatusChanged;

        RemoteKeyboardStatusDto GetStatus();

        Task HandleWebSocketAsync(WebSocket socket, string? deviceId, CancellationToken cancellationToken);

        Task<RemoteKeyboardSendResultDto> SendEventAsync(RemoteKeyboardEvent evt, CancellationToken cancellationToken = default);
    }
}
