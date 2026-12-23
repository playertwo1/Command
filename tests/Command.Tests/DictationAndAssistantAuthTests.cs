using System;
using System.Collections.Generic;
using System.Security.Claims;
using System.Text.Json;
using System.Threading.Tasks;
using Command.Controllers;
using Command.Lib.Input;
using Command.Models;
using Command.Services;
using Microsoft.AspNetCore.Http;
using Microsoft.AspNetCore.Mvc;
using Moq;
using Xunit;

namespace Command.Tests
{
    public sealed class DictationAndAssistantAuthTests
    {
        private sealed class FakeTimeProvider : TimeProvider
        {
            private DateTimeOffset _now;
            public FakeTimeProvider(DateTimeOffset start) => _now = start;
            public void Advance(TimeSpan delta) => _now = _now.Add(delta);
            public override DateTimeOffset GetUtcNow() => _now;
        }

        private static ClaimsPrincipal PairedUser(string deviceId, string? role)
        {
            var claims = new List<Claim> { new("device_id", deviceId) };
            if (role is not null)
                claims.Add(new Claim("device_role", role));
            return new ClaimsPrincipal(new ClaimsIdentity(claims, "PairedDevice"));
        }

        private static ClaimsPrincipal ApiKeyUser() =>
            new(new ClaimsIdentity(new[] { new Claim(ClaimTypes.Name, "ApiKeyUser") }, "ApiKey"));

        private static AssistantController BuildAssistantController(
            OperationIdempotencyStore idempotency,
            ClaimsPrincipal user) =>
            new(new LocalTaskIntentParser(), idempotency)
            {
                ControllerContext = new ControllerContext
                {
                    HttpContext = new DefaultHttpContext { User = user }
                }
            };

        private static DictationController BuildDictationController(
            DictationSessionService service,
            IRemoteInputInjector injector,
            ClaimsPrincipal user) =>
            new(service, injector)
            {
                ControllerContext = new ControllerContext
                {
                    HttpContext = new DefaultHttpContext { User = user }
                }
            };

        [Theory]
        [InlineData("ViewerOnly")]
        [InlineData(null)]
        public void AssistantPlan_ViewerOnlyOrMissingRole_Returns403WithoutTouchingIdempotency(string? role)
        {
            var store = new OperationIdempotencyStore();
            var controller = BuildAssistantController(store, PairedUser("dev-viewer", role));
            var request = new AssistantPlanRequest("req-viewer-1", "pc-1", AssistantInputMode.Task, "Coloque o volume em 30%");

            var result = Assert.IsType<ObjectResult>(controller.Plan(request).Result);
            Assert.Equal(403, result.StatusCode);
            Assert.Contains(CommandErrorCodes.PermissionDenied, JsonSerializer.Serialize(result.Value));
            Assert.False(store.TryGet("pc-1", "dev-viewer", "req-viewer-1", out _));
        }

        [Fact]
        public void AssistantPlan_FullControlAndApiKey_Succeed()
        {
            var store = new OperationIdempotencyStore();

            var fullController = BuildAssistantController(store, PairedUser("dev-full", "FullControl"));
            var fullRes = Assert.IsType<OkObjectResult>(fullController.Plan(
                new AssistantPlanRequest("req-full-1", "pc-1", AssistantInputMode.Task, "volume em 50%")).Result);
            Assert.Equal(200, fullRes.StatusCode);
            Assert.True(store.TryGet("pc-1", "dev-full", "req-full-1", out _));

            var apiKeyController = BuildAssistantController(store, ApiKeyUser());
            var apiKeyRes = Assert.IsType<OkObjectResult>(apiKeyController.Plan(
                new AssistantPlanRequest("req-api-1", "pc-1", AssistantInputMode.Task, "volume em 60%")).Result);
            Assert.Equal(200, apiKeyRes.StatusCode);
            Assert.True(store.TryGet("pc-1", "api_key", "req-api-1", out _));
        }

        [Fact]
        public void DictationRoutes_ViewerOnly_RejectedWith403AcrossAllSessionEndpoints()
        {
            var service = new DictationSessionService();
            var injector = new Mock<IRemoteInputInjector>();

            var ownerSession = service.StartSession("pc-1", "dev-owner", AssistantInputMode.Dictation);
            Assert.True(service.AppendChunk(new(ownerSession.SessionId, "pc-1", 0, 2, true), new byte[] { 1, 2 }).Ok);
            Assert.True(service.SetReviewFocusToken(ownerSession.SessionId, "hwnd-1").Ok);

            var viewer = BuildDictationController(service, injector.Object, PairedUser("dev-viewer", "ViewerOnly"));

            var startRes = Assert.IsType<ObjectResult>(viewer.Start(new StartDictationRequest("pc-1", AssistantInputMode.Dictation)));
            Assert.Equal(403, startRes.StatusCode);
            Assert.Contains(CommandErrorCodes.PermissionDenied, JsonSerializer.Serialize(startRes.Value));

            var chunkRes = Assert.IsType<ObjectResult>(viewer.AppendChunk(
                ownerSession.SessionId,
                new AppendDictationChunkRequest("pc-1", 1, Convert.ToBase64String(new byte[] { 3 }), false)));
            Assert.Equal(403, chunkRes.StatusCode);
            Assert.Contains(CommandErrorCodes.PermissionDenied, JsonSerializer.Serialize(chunkRes.Value));

            var reviewRes = Assert.IsType<ObjectResult>(viewer.Review(
                ownerSession.SessionId,
                new ReviewDictationRequest("hwnd-2")));
            Assert.Equal(403, reviewRes.StatusCode);
            Assert.Contains(CommandErrorCodes.PermissionDenied, JsonSerializer.Serialize(reviewRes.Value));

            var cancelRes = Assert.IsType<ObjectResult>(viewer.Cancel(ownerSession.SessionId));
            Assert.Equal(403, cancelRes.StatusCode);
            Assert.Contains(CommandErrorCodes.PermissionDenied, JsonSerializer.Serialize(cancelRes.Value));

            var commitRes = Assert.IsType<ObjectResult>(viewer.Commit(
                ownerSession.SessionId,
                new CommitDictationRequest("texto indevido", "hwnd-1")));
            Assert.Equal(403, commitRes.StatusCode);
            Assert.Contains(CommandErrorCodes.PermissionDenied, JsonSerializer.Serialize(commitRes.Value));

            // Session state and keyboard input remain untouched
            Assert.Equal(DictationSessionState.AwaitingReview, ownerSession.State);
            Assert.Equal("hwnd-1", ownerSession.ReviewedTargetFocusToken);
            injector.Verify(i => i.SendText(It.IsAny<string>()), Times.Never);
        }

        [Fact]
        public void DictationRoutes_OtherFullControlDevice_RejectedWith403PermissionDenied()
        {
            var service = new DictationSessionService();
            var injector = new Mock<IRemoteInputInjector>();

            var ownerSession = service.StartSession("pc-1", "dev-owner", AssistantInputMode.Dictation);
            Assert.True(service.AppendChunk(new(ownerSession.SessionId, "pc-1", 0, 2, true), new byte[] { 4, 5 }).Ok);
            Assert.True(service.SetReviewFocusToken(ownerSession.SessionId, "hwnd-1").Ok);

            var otherDevice = BuildDictationController(service, injector.Object, PairedUser("dev-other", "FullControl"));

            var chunkRes = Assert.IsType<ObjectResult>(otherDevice.AppendChunk(
                ownerSession.SessionId,
                new AppendDictationChunkRequest("pc-1", 1, Convert.ToBase64String(new byte[] { 6 }), false)));
            Assert.Equal(403, chunkRes.StatusCode);
            Assert.Contains(CommandErrorCodes.PermissionDenied, JsonSerializer.Serialize(chunkRes.Value));

            var reviewRes = Assert.IsType<ObjectResult>(otherDevice.Review(
                ownerSession.SessionId,
                new ReviewDictationRequest("hwnd-2")));
            Assert.Equal(403, reviewRes.StatusCode);
            Assert.Contains(CommandErrorCodes.PermissionDenied, JsonSerializer.Serialize(reviewRes.Value));

            var cancelRes = Assert.IsType<ObjectResult>(otherDevice.Cancel(ownerSession.SessionId));
            Assert.Equal(403, cancelRes.StatusCode);
            Assert.Contains(CommandErrorCodes.PermissionDenied, JsonSerializer.Serialize(cancelRes.Value));

            var commitRes = Assert.IsType<ObjectResult>(otherDevice.Commit(
                ownerSession.SessionId,
                new CommitDictationRequest("roubo", "hwnd-1")));
            Assert.Equal(403, commitRes.StatusCode);
            Assert.Contains(CommandErrorCodes.PermissionDenied, JsonSerializer.Serialize(commitRes.Value));

            Assert.Equal(DictationSessionState.AwaitingReview, ownerSession.State);
            injector.Verify(i => i.SendText(It.IsAny<string>()), Times.Never);
        }

        [Fact]
        public void DictationHttpLifecycle_StartChunksReviewCommit_InjectsLiteralTextWithoutEnter()
        {
            var service = new DictationSessionService();
            var injector = new Mock<IRemoteInputInjector>();
            var controller = BuildDictationController(service, injector.Object, PairedUser("dev-1", "FullControl"));

            // 1. Start
            var startOk = Assert.IsType<OkObjectResult>(controller.Start(
                new StartDictationRequest("pc-1", AssistantInputMode.Dictation)));
            using var startDoc = JsonDocument.Parse(JsonSerializer.Serialize(startOk.Value));
            var sessionId = startDoc.RootElement.GetProperty("sessionId").GetString()!;
            Assert.False(string.IsNullOrWhiteSpace(sessionId));

            // Review while still Recording => 409 Conflict (INVALID_SESSION_STATE)
            var prematureReview = Assert.IsType<ConflictObjectResult>(controller.Review(
                sessionId,
                new ReviewDictationRequest("notepad-hwnd-1")));
            Assert.Contains("INVALID_SESSION_STATE", JsonSerializer.Serialize(prematureReview.Value));

            // 2. Stream chunk 0 (non-final)
            var chunk0Ok = Assert.IsType<OkObjectResult>(controller.AppendChunk(
                sessionId,
                new AppendDictationChunkRequest("pc-1", 0, Convert.ToBase64String(new byte[] { 10, 20, 30 }), IsFinal: false)));
            Assert.Equal(200, chunk0Ok.StatusCode);

            // 3. Stream chunk 1 (final -> transitions to AwaitingReview)
            var chunk1Ok = Assert.IsType<OkObjectResult>(controller.AppendChunk(
                sessionId,
                new AppendDictationChunkRequest("pc-1", 1, Convert.ToBase64String(new byte[] { 40, 50 }), IsFinal: true)));
            Assert.Equal(200, chunk1Ok.StatusCode);
            Assert.Equal(DictationSessionState.AwaitingReview, service.GetSession(sessionId)!.State);

            // 4. Register review focus token
            var reviewOk = Assert.IsType<OkObjectResult>(controller.Review(
                sessionId,
                new ReviewDictationRequest("notepad-hwnd-1")));
            Assert.Equal(200, reviewOk.StatusCode);

            // 5. Commit with matching focus token -> 200 OK, literal text injected, enterSent=false, audio cleared
            var commitOk = Assert.IsType<OkObjectResult>(controller.Commit(
                sessionId,
                new CommitDictationRequest("olá mundo literal", "notepad-hwnd-1", IsProtectedField: false)));
            Assert.Equal(200, commitOk.StatusCode);
            using var commitDoc = JsonDocument.Parse(JsonSerializer.Serialize(commitOk.Value));
            Assert.False(commitDoc.RootElement.GetProperty("enterSent").GetBoolean());

            injector.Verify(i => i.SendText("olá mundo literal"), Times.Once);
            injector.Verify(i => i.SendKey(It.IsAny<string>()), Times.Never);
            Assert.Equal(0, service.GetSession(sessionId)!.BufferedChunkCount);
            Assert.Equal(DictationSessionState.Committed, service.GetSession(sessionId)!.State);
        }

        [Fact]
        public void DictationRoutes_ApiKeyAdmin_CanStartAndCancelPairedDeviceSession()
        {
            var service = new DictationSessionService();
            var injector = new Mock<IRemoteInputInjector>();

            var pairedSession = service.StartSession("pc-1", "dev-1", AssistantInputMode.Dictation);
            var apiController = BuildDictationController(service, injector.Object, ApiKeyUser());

            var cancelOk = Assert.IsType<OkObjectResult>(apiController.Cancel(pairedSession.SessionId));
            Assert.Equal(200, cancelOk.StatusCode);
            Assert.Equal(DictationSessionState.Cancelled, pairedSession.State);

            var startOk = Assert.IsType<OkObjectResult>(apiController.Start(
                new StartDictationRequest("pc-1", AssistantInputMode.Dictation)));
            Assert.Equal(200, startOk.StatusCode);
        }

        [Fact]
        public void DictationChunks_InvalidBase64AndOutOfOrderAndOversized_ReturnExpectedErrors()
        {
            var service = new DictationSessionService(new DictationSessionLimits(MaxTotalBytes: 4));
            var injector = new Mock<IRemoteInputInjector>();
            var controller = BuildDictationController(service, injector.Object, PairedUser("dev-1", "FullControl"));

            var session = service.StartSession("pc-1", "dev-1", AssistantInputMode.Dictation);

            var badBase64 = Assert.IsType<BadRequestObjectResult>(controller.AppendChunk(
                session.SessionId,
                new AppendDictationChunkRequest("pc-1", 0, "!@#!", false)));
            Assert.Contains("INVALID_AUDIO_ENCODING", JsonSerializer.Serialize(badBase64.Value));

            var outOfOrder = Assert.IsType<ConflictObjectResult>(controller.AppendChunk(
                session.SessionId,
                new AppendDictationChunkRequest("pc-1", 2, Convert.ToBase64String(new byte[] { 1, 2 }), false)));
            Assert.Contains("OUT_OF_ORDER_CHUNK", JsonSerializer.Serialize(outOfOrder.Value));

            var oversized = Assert.IsType<ObjectResult>(controller.AppendChunk(
                session.SessionId,
                new AppendDictationChunkRequest("pc-1", 0, Convert.ToBase64String(new byte[] { 1, 2, 3, 4, 5 }), false)));
            Assert.Equal(413, oversized.StatusCode);
            Assert.Contains("AUDIO_LIMIT_EXCEEDED", JsonSerializer.Serialize(oversized.Value));
        }

        [Fact]
        public void DictationSessionService_EvictsExpiredActiveAndTerminalSessionsAndZeroesAudio()
        {
            var clock = new FakeTimeProvider(new DateTimeOffset(2026, 12, 21, 10, 0, 0, TimeSpan.Zero));
            var service = new DictationSessionService(
                time: clock,
                activeSessionTtl: TimeSpan.FromSeconds(30),
                terminalSessionTtl: TimeSpan.FromSeconds(15),
                maxSessions: 16);

            var abandoned = service.StartSession("pc-1", "dev-1", AssistantInputMode.Dictation);
            var rawAudio = new byte[] { 7, 8, 9, 10 };
            Assert.True(service.AppendChunk(new(abandoned.SessionId, "pc-1", 0, 4, false), rawAudio).Ok);
            Assert.Equal(1, abandoned.BufferedChunkCount);

            var cancelled = service.StartSession("pc-1", "dev-2", AssistantInputMode.Dictation);
            Assert.True(service.CancelSession(cancelled.SessionId).Ok);
            Assert.Equal(2, service.SessionCount);

            // After 16s: terminal session evicted, active session still present
            clock.Advance(TimeSpan.FromSeconds(16));
            Assert.Equal(1, service.PruneExpired());
            Assert.Null(service.GetSession(cancelled.SessionId));
            Assert.NotNull(service.GetSession(abandoned.SessionId));
            Assert.Equal(1, service.SessionCount);

            // After +15s (31s total): abandoned active session evicted and audio zeroed
            clock.Advance(TimeSpan.FromSeconds(15));
            Assert.Equal(1, service.PruneExpired());
            Assert.Null(service.GetSession(abandoned.SessionId));
            Assert.Equal(0, service.SessionCount);
            Assert.Equal(0, abandoned.BufferedChunkCount);
            Assert.All(rawAudio, b => Assert.Equal(0, b));
        }

        [Fact]
        public void DictationSessionService_MaxCapacityEviction_BoundsMemoryAndPrefersTerminalSessions()
        {
            var clock = new FakeTimeProvider(new DateTimeOffset(2026, 12, 21, 10, 0, 0, TimeSpan.Zero));
            var service = new DictationSessionService(
                time: clock,
                activeSessionTtl: TimeSpan.FromMinutes(10),
                terminalSessionTtl: TimeSpan.FromMinutes(10),
                maxSessions: 3);

            var s1 = service.StartSession("pc-1", "dev-1", AssistantInputMode.Dictation);
            var s1Audio = new byte[] { 1, 2, 3 };
            Assert.True(service.AppendChunk(new(s1.SessionId, "pc-1", 0, 3, false), s1Audio).Ok);

            clock.Advance(TimeSpan.FromSeconds(1));
            var s2 = service.StartSession("pc-1", "dev-2", AssistantInputMode.Dictation);
            Assert.True(service.CancelSession(s2.SessionId).Ok);

            clock.Advance(TimeSpan.FromSeconds(1));
            var s3 = service.StartSession("pc-1", "dev-3", AssistantInputMode.Dictation);
            Assert.Equal(3, service.SessionCount);

            // Starting s4 should evict terminal s2 first, preserving active s1 and s3
            clock.Advance(TimeSpan.FromSeconds(1));
            var s4 = service.StartSession("pc-1", "dev-4", AssistantInputMode.Dictation);
            Assert.Equal(3, service.SessionCount);
            Assert.Null(service.GetSession(s2.SessionId));
            Assert.NotNull(service.GetSession(s1.SessionId));
            Assert.NotNull(service.GetSession(s3.SessionId));
            Assert.NotNull(service.GetSession(s4.SessionId));

            // Starting s5 with all active sessions evicts oldest active (s1) and zeroes its audio
            clock.Advance(TimeSpan.FromSeconds(1));
            var s5 = service.StartSession("pc-1", "dev-5", AssistantInputMode.Dictation);
            Assert.Equal(3, service.SessionCount);
            Assert.Null(service.GetSession(s1.SessionId));
            Assert.Equal(0, s1.BufferedChunkCount);
            Assert.All(s1Audio, b => Assert.Equal(0, b));
            Assert.NotNull(service.GetSession(s5.SessionId));
        }

        [Fact]
        public async Task DictationSessionService_ConcurrentChunkCancelAndPrune_IsThreadSafe()
        {
            var clock = new FakeTimeProvider(new DateTimeOffset(2026, 12, 21, 10, 0, 0, TimeSpan.Zero));
            var service = new DictationSessionService(
                time: clock,
                activeSessionTtl: TimeSpan.FromMinutes(5),
                terminalSessionTtl: TimeSpan.FromMinutes(5),
                maxSessions: 8);

            var session = service.StartSession("pc-1", "dev-1", AssistantInputMode.Dictation);

            var tasks = new List<Task>();
            for (var i = 0; i < 20; i++)
            {
                var seq = i;
                tasks.Add(Task.Run(() => service.AppendChunk(
                    new DictationAudioChunkHeader(session.SessionId, "pc-1", seq, 4, false),
                    new byte[] { 1, 2, 3, 4 })));
            }

            tasks.Add(Task.Run(() => service.CancelSession(session.SessionId)));
            tasks.Add(Task.Run(() => service.PruneExpired()));

            await Task.WhenAll(tasks);

            Assert.Equal(DictationSessionState.Cancelled, session.State);
            Assert.Equal(0, session.BufferedChunkCount);
        }
    }
}
