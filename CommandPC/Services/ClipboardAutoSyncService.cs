using System;
using System.Threading;
using System.Threading.Tasks;
using Command.Hubs;
using Command.Models;
using Microsoft.AspNetCore.SignalR;
using Microsoft.Extensions.Hosting;
using Microsoft.Extensions.Logging;

namespace Command.Services
{
    /// <summary>
    /// Escuta alterações da área de transferência do Windows via <see cref="WindowsClipboardService"/>
    /// e transmite <see cref="DeckHub.ClipboardUpdateEvent"/> apenas para clientes móveis conectados
    /// que habilitaram a sincronização automática.
    /// </summary>
    public sealed class ClipboardAutoSyncService : IHostedService, IDisposable
    {
        private readonly WindowsClipboardService? _clipboardService;
        private readonly IHubContext<DeckHub>? _hubContext;
        private readonly ILogger<ClipboardAutoSyncService> _logger;
        private readonly Func<int> _connectedCountProvider;
        private readonly Func<int> _autoSyncSubscriberCountProvider;
        private bool _disposed;

        public ClipboardAutoSyncService(
            IClipboardService clipboardService,
            IHubContext<DeckHub>? hubContext,
            ILogger<ClipboardAutoSyncService> logger,
            Func<int>? connectedCountProvider = null,
            Func<int>? autoSyncSubscriberCountProvider = null)
        {
            _clipboardService = clipboardService as WindowsClipboardService;
            _hubContext = hubContext;
            _logger = logger ?? throw new ArgumentNullException(nameof(logger));
            _connectedCountProvider = connectedCountProvider ?? (() => DeckHub.ConnectedCount);
            _autoSyncSubscriberCountProvider = autoSyncSubscriberCountProvider ?? (() => DeckHub.ClipboardAutoSyncSubscriberCount);
        }

        public Task StartAsync(CancellationToken cancellationToken)
        {
            if (_clipboardService is null)
            {
                return Task.CompletedTask;
            }

            _clipboardService.ShouldProcessLiveUpdates = ShouldBroadcastLiveUpdates;
            _clipboardService.ClipboardChanged += OnClipboardChanged;

            try
            {
                if (!_clipboardService.StartListening())
                {
                    _logger.LogDebug("ClipboardAutoSyncService: listener Win32 não iniciado (ambiente headless ou indisponível).");
                }
            }
#pragma warning disable CA1031 // Headless startup must not fail if Win32 clipboard listener cannot initialize
            catch (Exception ex)
            {
                _logger.LogWarning(ex, "ClipboardAutoSyncService: falha ao iniciar listener da área de transferência.");
            }
#pragma warning restore CA1031

            return Task.CompletedTask;
        }

        public Task StopAsync(CancellationToken cancellationToken)
        {
            if (_clipboardService is not null)
            {
                _clipboardService.ClipboardChanged -= OnClipboardChanged;
                _clipboardService.ShouldProcessLiveUpdates = null;
                _clipboardService.StopListening();
            }

            return Task.CompletedTask;
        }

        public void Dispose()
        {
            if (_disposed)
            {
                return;
            }

            _disposed = true;
            if (_clipboardService is not null)
            {
                _clipboardService.ClipboardChanged -= OnClipboardChanged;
                _clipboardService.ShouldProcessLiveUpdates = null;
                _clipboardService.StopListening();
            }
        }

        private bool ShouldBroadcastLiveUpdates() =>
            _connectedCountProvider() > 0 && _autoSyncSubscriberCountProvider() > 0;

        private void OnClipboardChanged(ClipboardUpdatePayload payload)
        {
            _ = BroadcastUpdateAsync(payload, CancellationToken.None);
        }

        public async Task<bool> BroadcastUpdateAsync(
            ClipboardUpdatePayload payload,
            CancellationToken cancellationToken = default)
        {
            if (payload is null || _hubContext is null)
            {
                return false;
            }

            if (_connectedCountProvider() <= 0 || _autoSyncSubscriberCountProvider() <= 0)
            {
                return false;
            }

            var outbound = string.Equals(payload.Kind, ClipboardKinds.Image, StringComparison.OrdinalIgnoreCase) &&
                !string.IsNullOrEmpty(payload.Text)
                ? payload with { Text = string.Empty }
                : payload;

            try
            {
                await _hubContext.Clients
                    .Group(DeckHub.ClipboardAutoSyncGroupName)
                    .SendAsync(DeckHub.ClipboardUpdateEvent, outbound, cancellationToken)
                    .ConfigureAwait(false);
                return true;
            }
#pragma warning disable CA1031 // Best-effort SignalR broadcast; never log clipboard text content
            catch (Exception ex)
            {
                _logger.LogWarning(ex, "ClipboardAutoSyncService: falha ao transmitir {EventName} ({Kind}, {ByteLength} bytes).",
                    DeckHub.ClipboardUpdateEvent, outbound.Kind, outbound.ByteLength);
                return false;
            }
#pragma warning restore CA1031
        }
    }
}
