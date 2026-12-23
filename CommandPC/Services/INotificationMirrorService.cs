using System;
using Command.Hubs;
using Command.Models;
using Microsoft.AspNetCore.SignalR;

namespace Command.Services
{
    public interface INotificationMirrorPresenter
    {
        void Show(MirroredNotificationDisplay notification);
        void Dismiss(string notificationKey) { }
    }

    public interface INotificationMirrorService
    {
        bool IsPaused { get; }
        event Action<bool>? PauseChanged;
        void SetPaused(bool paused);
        void AttachHubContext(IHubContext<DeckHub> hubContext);
        MirroredNotificationResult Ingest(MirroredNotificationRequest? request, string sourceId);
        bool DismissFromPhone(string? notificationKey, string sourceId);
    }
}
