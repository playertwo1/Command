using System;
using System.IO;
using System.Linq;
using System.Net;
using System.Security.Claims;
using System.Text;
using System.Threading.Tasks;
using Command.Services;
using Microsoft.AspNetCore.Authentication;
using Microsoft.AspNetCore.Http;
using Microsoft.Extensions.DependencyInjection;
using Moq;
using Xunit;

namespace Command.Tests
{
    public class ServerLogDiagnosticsTests
    {
        private static string CreateTempLogFile(string content)
        {
            var path = Path.Combine(Path.GetTempPath(), $"command-log-test-{Guid.NewGuid():N}.log");
            File.WriteAllText(path, content, Encoding.UTF8);
            return path;
        }

        [Fact]
        public void GetRecentLogs_ParsesNLogFormatsAndMultilineStackTraces()
        {
            var content = string.Join(Environment.NewLine, new[]
            {
                "2026-12-22 10:00:01.1234|INFO|Command.Hubs.DeckHub|Client connected from 192.168.1.42|",
                "2026-12-22 10:00:02.5000|WARN|Command.Services.MixerService|Audio device missing|",
                "2026-12-22 10:00:03.9000|ERROR|Command.Program|Unhandled error|System.InvalidOperationException: Boom",
                "   at Command.Program.Main() in C:\\Users\\rafael\\Program.cs:line 42",
                "2026-12-22 10:00:04.0000|ERROR|Fallback layout error|System.TimeoutException: Timed out",
            });
            var path = CreateTempLogFile(content);
            try
            {
                var svc = new ServerLogDiagnosticsService(() => path);
                var result = svc.GetRecentLogs(limit: 50, minLevel: "Info", sanitize: true);

                Assert.True(result.Sanitized);
                Assert.False(result.Truncated);
                Assert.Equal(4, result.TotalMatched);
                Assert.Equal(4, result.Entries.Count);

                Assert.Equal("Info", result.Entries[0].Level);
                Assert.Equal("Command.Hubs.DeckHub", result.Entries[0].Logger);
                Assert.DoesNotContain("192.168.1.42", result.Entries[0].Message);

                Assert.Equal("Warn", result.Entries[1].Level);
                Assert.Equal("Audio device missing", result.Entries[1].Message);

                Assert.Equal("Error", result.Entries[2].Level);
                Assert.Contains("System.InvalidOperationException: Boom", result.Entries[2].Exception);
                Assert.Contains("C:\\Users\\[REDACTED]\\Program.cs:line 42", result.Entries[2].Exception);
                Assert.DoesNotContain("rafael", result.Entries[2].Exception);

                Assert.Equal("Error", result.Entries[3].Level);
                Assert.Equal("Fallback layout error", result.Entries[3].Message);
            }
            finally
            {
                if (File.Exists(path)) File.Delete(path);
            }
        }

        [Fact]
        public void GetRecentLogs_FiltersByMinLevel()
        {
            var content = string.Join(Environment.NewLine, new[]
            {
                "2026-12-22 10:00:01.0000|INFO|Test|Info line|",
                "2026-12-22 10:00:02.0000|WARN|Test|Warn line|",
                "2026-12-22 10:00:03.0000|ERROR|Test|Error line|",
            });
            var path = CreateTempLogFile(content);
            try
            {
                var svc = new ServerLogDiagnosticsService(() => path);

                var warnAndUp = svc.GetRecentLogs(limit: 50, minLevel: "Warn", sanitize: true);
                Assert.Equal(2, warnAndUp.Entries.Count);
                Assert.Equal(new[] { "Warn", "Error" }, warnAndUp.Entries.Select(e => e.Level).ToArray());

                var errorOnly = svc.GetRecentLogs(limit: 50, minLevel: "Error", sanitize: true);
                Assert.Single(errorOnly.Entries);
                Assert.Equal("Error", errorOnly.Entries[0].Level);
            }
            finally
            {
                if (File.Exists(path)) File.Delete(path);
            }
        }

        [Fact]
        public void GetRecentLogs_RedactsSecretsAndPrivateIpsWhenSanitizeTrue()
        {
            var content = "2026-12-22 10:00:05.0000|WARN|Auth|Request from 192.168.1.42 and 10.0.0.8 with Authorization: Bearer super-secret-jwt.token.123 X-API-KEY: my-raw-api-key-999 /hub?access_token=qs-secret-777|";
            var path = CreateTempLogFile(content);
            try
            {
                var svc = new ServerLogDiagnosticsService(() => path);

                var sanitized = svc.GetRecentLogs(limit: 10, sanitize: true);
                var msg = sanitized.Entries.Single().Message;
                Assert.DoesNotContain("super-secret-jwt.token.123", msg);
                Assert.DoesNotContain("my-raw-api-key-999", msg);
                Assert.DoesNotContain("qs-secret-777", msg);
                Assert.DoesNotContain("192.168.1.42", msg);
                Assert.DoesNotContain("10.0.0.8", msg);
                Assert.Contains("[REDACTED_KEY]", msg);

                var raw = svc.GetRecentLogs(limit: 10, sanitize: false);
                Assert.False(raw.Sanitized);
                Assert.Contains("192.168.1.42", raw.Entries.Single().Message);
            }
            finally
            {
                if (File.Exists(path)) File.Delete(path);
            }
        }

        [Fact]
        public void GetRecentLogs_ClampsLimitToMax500AndCapsPayloadBytes()
        {
            var sb = new StringBuilder();
            var bigChunk = new string('A', 600);
            for (var i = 0; i < 600; i++)
            {
                sb.AppendLine($"2026-12-22 10:00:00.0000|INFO|Stress|Entry {i} {bigChunk}|");
            }

            var path = CreateTempLogFile(sb.ToString());
            try
            {
                var svc = new ServerLogDiagnosticsService(() => path);
                var result = svc.GetRecentLogs(limit: 9999, sanitize: true);

                Assert.Equal(600, result.TotalMatched);
                Assert.True(result.Truncated);
                Assert.True(result.Entries.Count <= ServerLogDiagnosticsService.MaxLimit);
                // Should keep the tail (most recent entry last)
                Assert.Contains("Entry 599", result.Entries[^1].Message);
            }
            finally
            {
                if (File.Exists(path)) File.Delete(path);
            }
        }

        [Fact]
        public void GetRecentLogs_ReadsWhileAnotherWriterHoldsSharedWriteHandle()
        {
            var path = Path.Combine(Path.GetTempPath(), $"command-log-shared-{Guid.NewGuid():N}.log");
            try
            {
                using var writerStream = new FileStream(path, FileMode.Create, FileAccess.Write, FileShare.ReadWrite | FileShare.Delete);
                using var writer = new StreamWriter(writerStream, Encoding.UTF8) { AutoFlush = true };
                writer.WriteLine("2026-12-22 10:00:01.0000|ERROR|Live|Concurrent write line|");

                var svc = new ServerLogDiagnosticsService(() => path);
                var result = svc.GetRecentLogs(limit: 10, sanitize: true);

                Assert.Single(result.Entries);
                Assert.Equal("Concurrent write line", result.Entries[0].Message);
            }
            finally
            {
                if (File.Exists(path)) File.Delete(path);
            }
        }

        [Fact]
        public async Task AuthorizeDiagnosticsAccessAsync_EnforcesAuthAndLoopbackOriginGuards()
        {
            static DefaultHttpContext CreateContext(IPAddress remoteIp, bool pairedAuthSucceeds, string? secFetchSite = null, string? origin = null)
            {
                var authService = new Mock<IAuthenticationService>();
                authService
                    .Setup(s => s.AuthenticateAsync(It.IsAny<HttpContext>(), "PairedDevice"))
                    .ReturnsAsync(pairedAuthSucceeds
                        ? AuthenticateResult.Success(new AuthenticationTicket(
                            new ClaimsPrincipal(new ClaimsIdentity(new[] { new Claim(ClaimTypes.NameIdentifier, "dev-1") }, "PairedDevice")),
                            "PairedDevice"))
                        : AuthenticateResult.NoResult());

                var services = new ServiceCollection();
                services.AddSingleton(authService.Object);

                var ctx = new DefaultHttpContext
                {
                    RequestServices = services.BuildServiceProvider(),
                };
                ctx.Connection.RemoteIpAddress = remoteIp;
                if (secFetchSite != null) ctx.Request.Headers["Sec-Fetch-Site"] = secFetchSite;
                if (origin != null) ctx.Request.Headers["Origin"] = origin;
                return ctx;
            }

            // 1. Unauthenticated remote client -> 401
            var remoteUnauth = await Program.AuthorizeDiagnosticsAccessAsync(
                CreateContext(IPAddress.Parse("192.168.1.99"), pairedAuthSucceeds: false));
            Assert.Equal(401, Assert.IsAssignableFrom<IStatusCodeHttpResult>(remoteUnauth).StatusCode);

            // 2. Cross-site loopback -> 403
            var crossSiteLoopback = await Program.AuthorizeDiagnosticsAccessAsync(
                CreateContext(IPAddress.Loopback, pairedAuthSucceeds: false, secFetchSite: "cross-site"));
            Assert.Equal(403, Assert.IsAssignableFrom<IStatusCodeHttpResult>(crossSiteLoopback).StatusCode);

            // 3. External origin loopback -> 403
            var externalOriginLoopback = await Program.AuthorizeDiagnosticsAccessAsync(
                CreateContext(IPAddress.Loopback, pairedAuthSucceeds: false, origin: "https://evil.example"));
            Assert.Equal(403, Assert.IsAssignableFrom<IStatusCodeHttpResult>(externalOriginLoopback).StatusCode);

            // 4. Same-origin loopback -> allowed (null)
            var sameOriginLoopback = await Program.AuthorizeDiagnosticsAccessAsync(
                CreateContext(IPAddress.Loopback, pairedAuthSucceeds: false, secFetchSite: "same-origin", origin: "http://127.0.0.1:4787"));
            Assert.Null(sameOriginLoopback);

            // 5. Authenticated PairedDevice remote client -> allowed (null)
            var pairedRemote = await Program.AuthorizeDiagnosticsAccessAsync(
                CreateContext(IPAddress.Parse("192.168.1.99"), pairedAuthSucceeds: true));
            Assert.Null(pairedRemote);
        }
    }
}
