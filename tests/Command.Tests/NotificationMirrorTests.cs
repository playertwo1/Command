using System;
using System.Collections.Generic;
using System.Linq;
using System.Security.Claims;
using Command.Controllers;
using Command.Models;
using Command.Services;
using Microsoft.AspNetCore.Authorization;
using Microsoft.AspNetCore.Http;
using Microsoft.AspNetCore.Mvc;
using Xunit;

namespace Command.Tests
{
    public sealed class NotificationMirrorTests
    {
        private sealed class FakePresenter : INotificationMirrorPresenter
        {
            public List<MirroredNotificationDisplay> Shown { get; } = new();

            public void Show(MirroredNotificationDisplay notification) => Shown.Add(notification);
        }

        private static MirroredNotificationRequest CreateValidRequest(
            DateTimeOffset timestamp,
            string key = "0|com.whatsapp|1|null|10001",
            string packageName = "com.whatsapp",
            string appLabel = "WhatsApp",
            string title = "Alice",
            string text = "Oi, tudo bem?") => new()
            {
                NotificationKey = key,
                PackageName = packageName,
                AppLabel = appLabel,
                Title = title,
                Text = text,
                Timestamp = timestamp,
            };

        [Fact]
        public void Ingest_DisplaysValidNotification_AndSanitizesAndTruncates()
        {
            var now = new DateTimeOffset(2026, 12, 19, 12, 0, 0, TimeSpan.Zero);
            var presenter = new FakePresenter();
            var service = new NotificationMirrorService(presenter, () => now);

            var longBody = "IP 192.168.1.42 path C:\\Users\\rafael\\secret Bearer tok_abc123 " + new string('a', 600);
            var result = service.Ingest(CreateValidRequest(now.AddSeconds(-2), text: longBody), "dev-1");

            Assert.True(result.Accepted);
            Assert.True(result.Displayed);
            Assert.Equal(MirroredNotificationStatus.Displayed, result.Status);
            Assert.Single(presenter.Shown);

            var shown = presenter.Shown[0];
            Assert.Equal("WhatsApp", shown.AppLabel);
            Assert.Equal("Alice", shown.Title);
            Assert.DoesNotContain("192.168.1.42", shown.Text, StringComparison.Ordinal);
            Assert.DoesNotContain("rafael", shown.Text, StringComparison.Ordinal);
            Assert.DoesNotContain("tok_abc123", shown.Text, StringComparison.Ordinal);
            Assert.True(shown.Text.Length <= NotificationMirrorService.MaxBodyLength);
            Assert.EndsWith("…", shown.Text, StringComparison.Ordinal);
        }

        [Fact]
        public void Ingest_DropsNotificationsOlderThan30Seconds()
        {
            var now = new DateTimeOffset(2026, 12, 19, 12, 0, 0, TimeSpan.Zero);
            var presenter = new FakePresenter();
            var service = new NotificationMirrorService(presenter, () => now);

            var stale = service.Ingest(CreateValidRequest(now.AddSeconds(-31)), "dev-1");
            Assert.True(stale.Accepted);
            Assert.False(stale.Displayed);
            Assert.Equal(MirroredNotificationStatus.Stale, stale.Status);
            Assert.Empty(presenter.Shown);

            var borderline = service.Ingest(CreateValidRequest(now.AddSeconds(-30), key: "k2"), "dev-1");
            Assert.True(borderline.Displayed);
            Assert.Single(presenter.Shown);
        }

        [Fact]
        public void Ingest_DeduplicatesRepeatedNotificationKey_WithinWindow()
        {
            var now = new DateTimeOffset(2026, 12, 19, 12, 0, 0, TimeSpan.Zero);
            var presenter = new FakePresenter();
            var service = new NotificationMirrorService(presenter, () => now);

            var first = service.Ingest(CreateValidRequest(now, key: "dup-key"), "dev-1");
            var second = service.Ingest(CreateValidRequest(now.AddSeconds(5), key: "dup-key"), "dev-1");

            Assert.True(first.Displayed);
            Assert.False(second.Displayed);
            Assert.Equal(MirroredNotificationStatus.Duplicate, second.Status);
            Assert.Single(presenter.Shown);

            // After deduplication window expires, the same key can be shown again.
            now = now.AddSeconds(61);
            var third = service.Ingest(CreateValidRequest(now, key: "dup-key"), "dev-1");
            Assert.True(third.Displayed);
            Assert.Equal(2, presenter.Shown.Count);
        }

        [Fact]
        public void Ingest_EnforcesRateLimitPerSource()
        {
            var now = new DateTimeOffset(2026, 12, 19, 12, 0, 0, TimeSpan.Zero);
            var presenter = new FakePresenter();
            var service = new NotificationMirrorService(presenter, () => now);

            for (int i = 0; i < NotificationMirrorService.MaxNotificationsPerWindow; i++)
            {
                var r = service.Ingest(CreateValidRequest(now, key: $"k-{i}"), "dev-1");
                Assert.True(r.Displayed);
            }

            var blocked = service.Ingest(CreateValidRequest(now, key: "k-overflow"), "dev-1");
            Assert.False(blocked.Accepted);
            Assert.False(blocked.Displayed);
            Assert.Equal(MirroredNotificationStatus.RateLimited, blocked.Status);
            Assert.Equal(NotificationMirrorService.MaxNotificationsPerWindow, presenter.Shown.Count);

            // After rate limit window passes, new notifications are allowed again.
            now = now.AddSeconds(11);
            var resumed = service.Ingest(CreateValidRequest(now, key: "k-after"), "dev-1");
            Assert.True(resumed.Displayed);
        }

        [Fact]
        public void Ingest_SuppressesWhenPaused_AndResumesWhenUnpaused()
        {
            var now = new DateTimeOffset(2026, 12, 19, 12, 0, 0, TimeSpan.Zero);
            var presenter = new FakePresenter();
            var service = new NotificationMirrorService(presenter, () => now);

            bool? observedPause = null;
            service.PauseChanged += paused => observedPause = paused;

            service.SetPaused(true);
            Assert.True(service.IsPaused);
            Assert.True(observedPause);

            var suppressed = service.Ingest(CreateValidRequest(now, key: "k-paused"), "dev-1");
            Assert.True(suppressed.Accepted);
            Assert.False(suppressed.Displayed);
            Assert.Equal(MirroredNotificationStatus.Paused, suppressed.Status);
            Assert.Empty(presenter.Shown);

            service.SetPaused(false);
            Assert.False(service.IsPaused);
            Assert.False(observedPause);

            var displayed = service.Ingest(CreateValidRequest(now, key: "k-paused"), "dev-1");
            Assert.True(displayed.Displayed);
            Assert.Single(presenter.Shown);
        }

        [Fact]
        public void BuildToastXml_EscapesXmlSpecialCharacters()
        {
            var xml = WindowsToastNotificationPresenter.BuildToastXml(
                new MirroredNotificationDisplay("Chat & <App>", "A > B", "Use \"quotes\" & 'apostrophes'"));

            Assert.Contains("Chat &amp; &lt;App&gt;", xml, StringComparison.Ordinal);
            Assert.Contains("A &gt; B", xml, StringComparison.Ordinal);
            Assert.Contains("&quot;quotes&quot;", xml, StringComparison.Ordinal);
            Assert.Contains("&apos;apostrophes&apos;", xml, StringComparison.Ordinal);
        }

        [Fact]
        public void Controller_MapsInvalidTo400_RateLimitedTo429_AndRequiresAuth()
        {
            // Verify controller and action do NOT opt out of the FallbackPolicy (PairedDevice / ApiKey).
            var controllerType = typeof(NotificationsMirrorController);
            Assert.Empty(controllerType.GetCustomAttributes(typeof(AllowAnonymousAttribute), inherit: true));
            var mirrorMethod = controllerType.GetMethod(nameof(NotificationsMirrorController.Mirror))!;
            Assert.Empty(mirrorMethod.GetCustomAttributes(typeof(AllowAnonymousAttribute), inherit: true));

            var now = new DateTimeOffset(2026, 12, 19, 12, 0, 0, TimeSpan.Zero);
            var presenter = new FakePresenter();
            var service = new NotificationMirrorService(presenter, () => now);
            var controller = new NotificationsMirrorController(service)
            {
                ControllerContext = new ControllerContext
                {
                    HttpContext = new DefaultHttpContext
                    {
                        User = new ClaimsPrincipal(new ClaimsIdentity(new[] { new Claim("device_id", "dev-42") }, "PairedDevice")),
                    },
                },
            };

            var bad = controller.Mirror(new MirroredNotificationRequest());
            Assert.IsType<BadRequestObjectResult>(bad.Result);

            for (int i = 0; i < NotificationMirrorService.MaxNotificationsPerWindow; i++)
            {
                var ok = controller.Mirror(CreateValidRequest(now, key: $"ctrl-{i}"));
                Assert.IsType<OkObjectResult>(ok.Result);
            }

            var limited = controller.Mirror(CreateValidRequest(now, key: "ctrl-limit"));
            var statusResult = Assert.IsType<ObjectResult>(limited.Result);
            Assert.Equal(StatusCodes.Status429TooManyRequests, statusResult.StatusCode);

            var status = controller.GetStatus();
            var statusOk = Assert.IsType<OkObjectResult>(status.Result);
            var dto = Assert.IsType<NotificationMirrorStateDto>(statusOk.Value);
            Assert.False(dto.IsPaused);
        }
    }
}
