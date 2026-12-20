using System;
using Command.Models;

namespace Command.Services
{
    public interface INotificationMirrorPresenter
    {
        void Show(MirroredNotificationDisplay notification);
    }

    public interface INotificationMirrorService
    {
        bool IsPaused { get; }
        event Action<bool>? PauseChanged;
        void SetPaused(bool paused);
        MirroredNotificationResult Ingest(MirroredNotificationRequest? request, string sourceId);
    }
}
