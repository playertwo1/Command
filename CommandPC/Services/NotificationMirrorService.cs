using System;
using System.Collections.Generic;
using System.Security;
using Command.Models;
using Windows.Data.Xml.Dom;
using Windows.UI.Notifications;

namespace Command.Services
{
    /// <summary>
    /// Exibe notificações espelhadas usando Windows 10/11 Toast nativo com fallback para
    /// NotifyIcon.ShowBalloonTip na bandeja. Nunca grava título ou corpo em disco ou logs.
    /// </summary>
    public sealed class WindowsToastNotificationPresenter : INotificationMirrorPresenter
    {
        private const string AppUserModelId = "Command";

        public void Show(MirroredNotificationDisplay notification)
        {
            if (notification is null)
            {
                return;
            }

            if (TryShowNativeToast(notification))
            {
                return;
            }

            var balloonTitle = string.IsNullOrWhiteSpace(notification.Title)
                ? notification.AppLabel
                : $"{notification.AppLabel} — {notification.Title}";
            var balloonText = string.IsNullOrWhiteSpace(notification.Text)
                ? notification.Title
                : notification.Text;

            Program.FrmPrincipal?.ShowMirroredNotificationBalloon(balloonTitle, balloonText);
        }

        private static bool TryShowNativeToast(MirroredNotificationDisplay notification)
        {
            try
            {
                var xmlString = BuildToastXml(notification);
                var xml = new XmlDocument();
                xml.LoadXml(xmlString);
                var toast = new ToastNotification(xml)
                {
                    ExpirationTime = DateTimeOffset.UtcNow.AddMinutes(5),
                };
                ToastNotificationManager.CreateToastNotifier(AppUserModelId).Show(toast);
                return true;
            }
#pragma warning disable CA1031 // WinRT toast APIs may throw COMException/Exception in unpackaged or headless sessions; fall back to tray balloon
            catch (Exception ex)
            {
                Lib.Log.Debug($"NotificationMirror: WinRT toast unavailable ({ex.GetType().Name}); falling back to tray balloon.");
                return false;
            }
#pragma warning restore CA1031
        }

        internal static string BuildToastXml(MirroredNotificationDisplay notification)
        {
            var appLabel = SecurityElement.Escape(notification.AppLabel) ?? string.Empty;
            var title = SecurityElement.Escape(notification.Title) ?? string.Empty;
            var text = SecurityElement.Escape(notification.Text) ?? string.Empty;

            var lines = new List<string>(3);
            if (!string.IsNullOrWhiteSpace(appLabel))
            {
                lines.Add($"<text>{appLabel}</text>");
            }
            if (!string.IsNullOrWhiteSpace(title))
            {
                lines.Add($"<text>{title}</text>");
            }
            if (!string.IsNullOrWhiteSpace(text))
            {
                lines.Add($"<text>{text}</text>");
            }

            return $"<toast><visual><binding template=\"ToastGeneric\">{string.Concat(lines)}</binding></visual></toast>";
        }
    }

    /// <summary>
    /// Serviço de ingestão de notificações espelhadas do Android:
    /// aplica pausa da bandeja, janela máxima de 30s, deduplicação por notificationKey,
    /// rate limiting e sanitização/truncagem sem nunca persistir ou logar o conteúdo.
    /// </summary>
    public sealed class NotificationMirrorService : INotificationMirrorService
    {
        public static readonly TimeSpan MaxNotificationAge = TimeSpan.FromSeconds(30);
        public static readonly TimeSpan DeduplicationWindow = TimeSpan.FromSeconds(60);
        public static readonly TimeSpan RateLimitWindow = TimeSpan.FromSeconds(10);
        public const int MaxNotificationsPerWindow = 10;
        public const int MaxAppLabelLength = 80;
        public const int MaxTitleLength = 120;
        public const int MaxBodyLength = 500;
        private const int MaxTrackedKeys = 512;

        public static NotificationMirrorService Shared { get; } = new();

        private readonly INotificationMirrorPresenter _presenter;
        private readonly Func<DateTimeOffset> _clock;
        private readonly object _sync = new();
        private readonly Dictionary<string, DateTimeOffset> _recentKeys = new(StringComparer.Ordinal);
        private readonly Dictionary<string, Queue<DateTimeOffset>> _rateWindows = new(StringComparer.Ordinal);
        private bool _isPaused;

        public NotificationMirrorService(
            INotificationMirrorPresenter? presenter = null,
            Func<DateTimeOffset>? clock = null)
        {
            _presenter = presenter ?? new WindowsToastNotificationPresenter();
            _clock = clock ?? (() => DateTimeOffset.UtcNow);
        }

        public bool IsPaused
        {
            get
            {
                lock (_sync)
                {
                    return _isPaused;
                }
            }
        }

        public event Action<bool>? PauseChanged;

        public void SetPaused(bool paused)
        {
            bool changed;
            lock (_sync)
            {
                changed = _isPaused != paused;
                _isPaused = paused;
            }

            if (changed)
            {
                Lib.Log.Info(paused
                    ? "NotificationMirror: paused from tray."
                    : "NotificationMirror: resumed from tray.");
                PauseChanged?.Invoke(paused);
            }
        }

        public MirroredNotificationResult Ingest(MirroredNotificationRequest? request, string sourceId)
        {
            if (request is null)
            {
                return new MirroredNotificationResult(false, false, MirroredNotificationStatus.Invalid, "Payload is required.");
            }

            var key = request.NotificationKey?.Trim() ?? string.Empty;
            var packageName = request.PackageName?.Trim() ?? string.Empty;
            var rawTitle = request.Title?.Trim() ?? string.Empty;
            var rawText = request.Text?.Trim() ?? string.Empty;

            if (string.IsNullOrEmpty(key) ||
                string.IsNullOrEmpty(packageName) ||
                request.Timestamp == default ||
                (string.IsNullOrEmpty(rawTitle) && string.IsNullOrEmpty(rawText)))
            {
                return new MirroredNotificationResult(false, false, MirroredNotificationStatus.Invalid, "Missing required notification fields.");
            }

            var now = _clock();
            var normalizedSource = string.IsNullOrWhiteSpace(sourceId) ? "default" : sourceId.Trim();

            lock (_sync)
            {
                if (_isPaused)
                {
                    Lib.Log.Debug($"NotificationMirror: suppressed (paused) package={packageName}");
                    return new MirroredNotificationResult(true, false, MirroredNotificationStatus.Paused, "Mirroring is paused on Windows.");
                }

                var age = now - request.Timestamp;
                if (age > MaxNotificationAge)
                {
                    Lib.Log.Debug($"NotificationMirror: dropped stale notification package={packageName}");
                    return new MirroredNotificationResult(true, false, MirroredNotificationStatus.Stale, "Notification older than 30 seconds.");
                }

                PruneExpiredKeys(now);
                if (_recentKeys.TryGetValue(key, out var seenAt) && now - seenAt < DeduplicationWindow)
                {
                    Lib.Log.Debug($"NotificationMirror: dropped duplicate package={packageName}");
                    return new MirroredNotificationResult(true, false, MirroredNotificationStatus.Duplicate, "Duplicate notification key.");
                }

                if (IsRateLimited(normalizedSource, now))
                {
                    Lib.Log.Debug($"NotificationMirror: rate limited source={normalizedSource} package={packageName}");
                    return new MirroredNotificationResult(false, false, MirroredNotificationStatus.RateLimited, "Rate limit exceeded.");
                }

                if (_recentKeys.Count >= MaxTrackedKeys)
                {
                    _recentKeys.Clear();
                }

                _recentKeys[key] = now;
                RecordRateWindowHit(normalizedSource, now);
            }

            var appLabel = Truncate(
                SensitiveTextSanitizer.SanitizeText(
                    string.IsNullOrWhiteSpace(request.AppLabel) ? packageName : request.AppLabel.Trim()),
                MaxAppLabelLength);
            var safeTitle = Truncate(SensitiveTextSanitizer.SanitizeText(rawTitle), MaxTitleLength);
            var safeText = Truncate(SensitiveTextSanitizer.SanitizeText(rawText), MaxBodyLength);

            var display = new MirroredNotificationDisplay(appLabel, safeTitle, safeText);
            _presenter.Show(display);

            Lib.Log.Debug($"NotificationMirror: displayed package={packageName}");
            return new MirroredNotificationResult(true, true, MirroredNotificationStatus.Displayed);
        }

        private void PruneExpiredKeys(DateTimeOffset now)
        {
            if (_recentKeys.Count == 0)
            {
                return;
            }

            List<string>? expired = null;
            foreach (var kvp in _recentKeys)
            {
                if (now - kvp.Value >= DeduplicationWindow)
                {
                    expired ??= new List<string>();
                    expired.Add(kvp.Key);
                }
            }

            if (expired is not null)
            {
                foreach (var key in expired)
                {
                    _recentKeys.Remove(key);
                }
            }
        }

        private bool IsRateLimited(string sourceId, DateTimeOffset now)
        {
            if (!_rateWindows.TryGetValue(sourceId, out var timestamps))
            {
                return false;
            }

            while (timestamps.Count > 0 && now - timestamps.Peek() >= RateLimitWindow)
            {
                timestamps.Dequeue();
            }

            return timestamps.Count >= MaxNotificationsPerWindow;
        }

        private void RecordRateWindowHit(string sourceId, DateTimeOffset now)
        {
            if (!_rateWindows.TryGetValue(sourceId, out var timestamps))
            {
                timestamps = new Queue<DateTimeOffset>();
                _rateWindows[sourceId] = timestamps;
            }

            timestamps.Enqueue(now);
        }

        internal static string Truncate(string value, int maxLength)
        {
            if (string.IsNullOrEmpty(value) || value.Length <= maxLength)
            {
                return value;
            }

            if (maxLength <= 1)
            {
                return value[..maxLength];
            }

            return string.Concat(value.AsSpan(0, maxLength - 1), "…");
        }
    }
}
