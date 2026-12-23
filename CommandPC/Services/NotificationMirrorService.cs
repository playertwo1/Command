using System;
using System.Collections.Generic;
using System.Security;
using System.Security.Cryptography;
using System.Text;
using System.Threading.Tasks;
using Command.Hubs;
using Command.Models;
using Microsoft.AspNetCore.SignalR;
using Windows.Data.Xml.Dom;
using Windows.UI.Notifications;

namespace Command.Services
{
    public sealed record ToastInteractionEvent(
        string SourceDeviceId,
        NotificationActionFeedbackDto Feedback);

    /// <summary>
    /// Exibe notificações espelhadas usando Windows 10/11 Toast nativo com suporte a
    /// resposta rápida inline, botões de ação e sincronização bidirecional de dispensa,
    /// com fallback para NotifyIcon.ShowBalloonTip na bandeja.
    /// Nunca grava título, corpo ou texto de resposta em disco ou logs.
    /// </summary>
    public sealed class WindowsToastNotificationPresenter : INotificationMirrorPresenter
    {
        private const string AppUserModelId = "Command";
        internal const string ToastGroup = "command_mirror";

        private readonly Action<ToastInteractionEvent>? _onInteraction;

        public WindowsToastNotificationPresenter(Action<ToastInteractionEvent>? onInteraction = null)
        {
            _onInteraction = onInteraction;
        }

        public static string ComputeToastTag(string notificationKey)
        {
            if (string.IsNullOrWhiteSpace(notificationKey))
            {
                return "empty";
            }

            var hash = SHA256.HashData(Encoding.UTF8.GetBytes(notificationKey.Trim()));
            return Convert.ToHexString(hash)[..32].ToLowerInvariant();
        }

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

        public void Dismiss(string notificationKey)
        {
            if (string.IsNullOrWhiteSpace(notificationKey))
            {
                return;
            }

            try
            {
                var tag = ComputeToastTag(notificationKey);
                ToastNotificationManager.History.Remove(tag, ToastGroup, AppUserModelId);
            }
#pragma warning disable CA1031 // WinRT Toast History APIs may fail in unpackaged or headless sessions
            catch (Exception ex)
            {
                Lib.Log.Debug($"NotificationMirror: WinRT toast dismiss unavailable ({ex.GetType().Name}).");
            }
#pragma warning restore CA1031
        }

        private bool TryShowNativeToast(MirroredNotificationDisplay notification)
        {
            try
            {
                var xmlString = BuildToastXml(notification);
                var xml = new XmlDocument();
                xml.LoadXml(xmlString);
                var toast = new ToastNotification(xml)
                {
                    ExpirationTime = DateTimeOffset.UtcNow.AddMinutes(5),
                    Group = ToastGroup,
                };
                if (!string.IsNullOrWhiteSpace(notification.NotificationKey))
                {
                    toast.Tag = ComputeToastTag(notification.NotificationKey);
                }

                var notificationKey = notification.NotificationKey;
                var sourceDeviceId = notification.SourceDeviceId;

                toast.Activated += (_, rawArgs) =>
                {
                    if (string.IsNullOrWhiteSpace(notificationKey))
                    {
                        return;
                    }

                    if (rawArgs is not ToastActivatedEventArgs activatedArgs)
                    {
                        return;
                    }

                    var userInput = activatedArgs.GetType().GetProperty("UserInput")?.GetValue(activatedArgs)
                        as IDictionary<string, object>;
                    var parsed = ParseActivation(notificationKey, activatedArgs.Arguments, userInput);
                    if (parsed is not null)
                    {
                        _onInteraction?.Invoke(new ToastInteractionEvent(sourceDeviceId, parsed));
                    }
                };

                toast.Dismissed += (_, dismissArgs) =>
                {
                    if (string.IsNullOrWhiteSpace(notificationKey))
                    {
                        return;
                    }

                    // Ignora TimedOut e ApplicationHidden para não dispensar no celular
                    // quando o toast apenas expirou na tela ou foi substituído.
                    if (dismissArgs.Reason != ToastDismissalReason.UserCanceled)
                    {
                        return;
                    }

                    _onInteraction?.Invoke(new ToastInteractionEvent(
                        sourceDeviceId,
                        new NotificationActionFeedbackDto(notificationKey, "dismiss")));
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

        internal static NotificationActionFeedbackDto? ParseActivation(
            string notificationKey,
            string? arguments,
            IDictionary<string, object>? userInput)
        {
            if (string.IsNullOrWhiteSpace(arguments))
            {
                return null;
            }

            if (string.Equals(arguments, "act=reply", StringComparison.Ordinal))
            {
                if (userInput is not null &&
                    userInput.TryGetValue("replyText", out var rawReply) &&
                    rawReply is string replyText &&
                    !string.IsNullOrWhiteSpace(replyText))
                {
                    return new NotificationActionFeedbackDto(notificationKey, "reply", ReplyText: replyText.Trim());
                }

                return null;
            }

            const string actionPrefix = "act=action&idx=";
            if (arguments.StartsWith(actionPrefix, StringComparison.Ordinal) &&
                int.TryParse(arguments[actionPrefix.Length..], out var index) &&
                index >= 0)
            {
                return new NotificationActionFeedbackDto(notificationKey, "action", ActionIndex: index);
            }

            return null;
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

            var actionsXml = BuildActionsXml(notification);
            return $"<toast><visual><binding template=\"ToastGeneric\">{string.Concat(lines)}</binding></visual>{actionsXml}</toast>";
        }

        private static string BuildActionsXml(MirroredNotificationDisplay notification)
        {
            var parts = new List<string>();
            int actionButtons = 0;

            if (notification.CanReply)
            {
                var placeholder = SecurityElement.Escape(
                    string.IsNullOrWhiteSpace(notification.ReplyPlaceholder)
                        ? Lib.L.Ui("Responder…")
                        : notification.ReplyPlaceholder) ?? string.Empty;
                var replyLabel = SecurityElement.Escape(Lib.L.Ui("Responder")) ?? "Reply";
                parts.Add($"<input id=\"replyText\" type=\"text\" placeHolderContent=\"{placeholder}\" />");
                parts.Add($"<action content=\"{replyLabel}\" activationType=\"foreground\" arguments=\"act=reply\" hint-inputId=\"replyText\" />");
                actionButtons++;
            }

            if (notification.Actions is not null)
            {
                foreach (var action in notification.Actions)
                {
                    if (actionButtons >= 3)
                    {
                        break;
                    }

                    if (action.HasRemoteInput || string.IsNullOrWhiteSpace(action.Title))
                    {
                        continue;
                    }

                    var escapedTitle = SecurityElement.Escape(action.Title) ?? string.Empty;
                    if (string.IsNullOrWhiteSpace(escapedTitle))
                    {
                        continue;
                    }

                    parts.Add($"<action content=\"{escapedTitle}\" activationType=\"foreground\" arguments=\"act=action&amp;idx={action.Index}\" />");
                    actionButtons++;
                }
            }

            if (parts.Count == 0)
            {
                return string.Empty;
            }

            return $"<actions>{string.Concat(parts)}</actions>";
        }
    }

    /// <summary>
    /// Serviço de ingestão de notificações espelhadas do Android:
    /// aplica pausa da bandeja, janela máxima de 30s, deduplicação por notificationKey,
    /// rate limiting, sanitização/truncagem e retorno bidirecional (reply/action/dismiss)
    /// sem nunca persistir ou logar o conteúdo.
    /// </summary>
    public sealed class NotificationMirrorService : INotificationMirrorService
    {
        public const string NotificationActionEvent = "ReceiveNotificationAction";
        public static readonly TimeSpan MaxNotificationAge = TimeSpan.FromSeconds(30);
        public static readonly TimeSpan DeduplicationWindow = TimeSpan.FromSeconds(60);
        public static readonly TimeSpan RateLimitWindow = TimeSpan.FromSeconds(10);
        public const int MaxNotificationsPerWindow = 10;
        public const int MaxAppLabelLength = 80;
        public const int MaxTitleLength = 120;
        public const int MaxBodyLength = 500;
        public const int MaxActionLabelLength = 40;
        public const int MaxActionsCount = 3;
        private const int MaxTrackedKeys = 512;

        public static NotificationMirrorService Shared { get; } = new();

        private readonly INotificationMirrorPresenter _presenter;
        private readonly Func<DateTimeOffset> _clock;
        private readonly object _sync = new();
        private readonly Dictionary<string, DateTimeOffset> _recentKeys = new(StringComparer.Ordinal);
        private readonly Dictionary<string, Queue<DateTimeOffset>> _rateWindows = new(StringComparer.Ordinal);
        private IHubContext<DeckHub>? _hubContext;
        private bool _isPaused;

        public NotificationMirrorService(
            INotificationMirrorPresenter? presenter = null,
            Func<DateTimeOffset>? clock = null)
        {
            _presenter = presenter ?? new WindowsToastNotificationPresenter(HandleToastInteraction);
            _clock = clock ?? (() => DateTimeOffset.UtcNow);
        }

        public void AttachHubContext(IHubContext<DeckHub> hubContext)
        {
            lock (_sync)
            {
                _hubContext = hubContext;
            }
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

            var sanitizedActions = SanitizeActions(request.Actions);
            var canReply = request.CanReply || HasRemoteInputAction(sanitizedActions);
            var safePlaceholder = string.IsNullOrWhiteSpace(request.ReplyPlaceholder)
                ? null
                : Truncate(SensitiveTextSanitizer.SanitizeText(request.ReplyPlaceholder.Trim()), MaxAppLabelLength);

            var display = new MirroredNotificationDisplay(
                appLabel,
                safeTitle,
                safeText,
                NotificationKey: key,
                SourceDeviceId: normalizedSource,
                Actions: sanitizedActions,
                CanReply: canReply,
                ReplyPlaceholder: safePlaceholder);
            _presenter.Show(display);

            Lib.Log.Debug($"NotificationMirror: displayed package={packageName}");
            return new MirroredNotificationResult(true, true, MirroredNotificationStatus.Displayed);
        }

        public bool DismissFromPhone(string? notificationKey, string sourceId)
        {
            var key = notificationKey?.Trim() ?? string.Empty;
            if (string.IsNullOrEmpty(key))
            {
                return false;
            }

            lock (_sync)
            {
                _recentKeys.Remove(key);
            }

            _presenter.Dismiss(key);
            Lib.Log.Debug($"NotificationMirror: dismissed from phone source={sourceId}");
            return true;
        }

        internal void HandleToastInteraction(ToastInteractionEvent interaction)
        {
            if (interaction is null || string.IsNullOrWhiteSpace(interaction.Feedback.NotificationKey))
            {
                return;
            }

            IHubContext<DeckHub>? hub;
            lock (_sync)
            {
                hub = _hubContext;
            }

            if (hub is null)
            {
                return;
            }

            var targetGroup = !string.IsNullOrWhiteSpace(interaction.SourceDeviceId) &&
                              !string.Equals(interaction.SourceDeviceId, "api_key", StringComparison.OrdinalIgnoreCase) &&
                              !string.Equals(interaction.SourceDeviceId, "default", StringComparison.OrdinalIgnoreCase)
                ? DeckHub.DeviceGroupName(interaction.SourceDeviceId)
                : DeckHub.MobileClientsGroupName;

            // Nunca loga ReplyText ou conteúdo da notificação.
            Lib.Log.Debug($"NotificationMirror: dispatching {interaction.Feedback.ActionType} to group={targetGroup}");
            _ = DispatchInteractionAsync(hub, targetGroup, interaction.Feedback);
        }

        private static async Task DispatchInteractionAsync(
            IHubContext<DeckHub> hub,
            string targetGroup,
            NotificationActionFeedbackDto feedback)
        {
            try
            {
                await hub.Clients.Group(targetGroup).SendAsync(NotificationActionEvent, feedback);
            }
#pragma warning disable CA1031 // Best-effort SignalR dispatch back to mobile device
            catch (Exception ex)
            {
                Lib.Log.Debug($"NotificationMirror: failed to dispatch {feedback.ActionType} ({ex.GetType().Name}).");
            }
#pragma warning restore CA1031
        }

        private static List<MirroredNotificationActionDto>? SanitizeActions(List<MirroredNotificationActionDto>? actions)
        {
            if (actions is null || actions.Count == 0)
            {
                return null;
            }

            var result = new List<MirroredNotificationActionDto>(Math.Min(actions.Count, MaxActionsCount));
            foreach (var action in actions)
            {
                if (result.Count >= MaxActionsCount)
                {
                    break;
                }

                if (action is null || action.Index < 0)
                {
                    continue;
                }

                var title = Truncate(SensitiveTextSanitizer.SanitizeText(action.Title?.Trim() ?? string.Empty), MaxActionLabelLength);
                if (string.IsNullOrEmpty(title) && !action.HasRemoteInput)
                {
                    continue;
                }

                result.Add(new MirroredNotificationActionDto
                {
                    Index = action.Index,
                    Title = title,
                    HasRemoteInput = action.HasRemoteInput,
                    ReplyPlaceholder = string.IsNullOrWhiteSpace(action.ReplyPlaceholder)
                        ? null
                        : Truncate(SensitiveTextSanitizer.SanitizeText(action.ReplyPlaceholder.Trim()), MaxAppLabelLength),
                });
            }

            return result.Count == 0 ? null : result;
        }

        private static bool HasRemoteInputAction(List<MirroredNotificationActionDto>? actions)
        {
            if (actions is null) return false;
            foreach (var a in actions)
            {
                if (a.HasRemoteInput) return true;
            }
            return false;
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
