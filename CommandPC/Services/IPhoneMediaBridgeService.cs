using System;
using System.Threading;
using System.Threading.Tasks;
using Command.Models;

namespace Command.Services
{
    public interface IPhoneMediaBridgeService
    {
        event Action<PhoneMediaStateDto?>? StateChanged;

        PhoneMediaStateDto? GetCurrentState();

        Task UpdateStateAsync(string connectionId, string? deviceId, PhoneMediaStateDto? state, CancellationToken ct = default);

        Task ClearConnectionAsync(string connectionId, CancellationToken ct = default);

        Task<PhoneMediaCommandResult> SendCommandAsync(string command, string? deviceId = null, CancellationToken ct = default);
    }
}
