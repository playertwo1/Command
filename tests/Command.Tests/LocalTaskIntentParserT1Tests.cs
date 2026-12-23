using System;
using System.Collections.Generic;
using System.Security.Claims;
using Command.Controllers;
using Command.Models;
using Command.Services;
using Microsoft.AspNetCore.Http;
using Microsoft.AspNetCore.Mvc;
using Xunit;

namespace Command.Tests
{
    public sealed class LocalTaskIntentParserT1Tests
    {
        private readonly LocalTaskIntentParser _parser = new();

        [Fact]
        public void VolumeRequest_ParsesTypedClampedStep()
        {
            var result = _parser.Parse("pc-1", AssistantInputMode.Task, "Coloque o volume em 30%");
            Assert.Equal(OperationOutcomeState.AwaitingConfirmation, result.State);
            var step = Assert.Single(result.Proposal!.Steps);
            Assert.Equal("audio.volume.set", step.ActionId);
            Assert.Equal("30", step.Parameters["percent"]);
        }

        [Fact]
        public void BatteryQuery_DoesNotRequireConfirmationOrVideo()
        {
            var result = _parser.Parse("pc-1", AssistantInputMode.Task, "Quanto de bateria ainda tenho?");
            Assert.Equal(OperationOutcomeState.AwaitingConfirmation, result.State);
            var step = Assert.Single(result.Proposal!.Steps);
            Assert.Equal("sensors.battery.read", step.ActionId);
            Assert.False(step.RequiresConfirmation);
        }

        [Fact]
        public void Negation_NeverGeneratesAction()
        {
            var result = _parser.Parse("pc-1", AssistantInputMode.Task, "Não desligue o computador");
            Assert.Equal(OperationOutcomeState.Rejected, result.State);
            Assert.Equal("NEGATED_INTENT", result.ErrorCode);
            Assert.Null(result.Proposal);
        }

        [Fact]
        public void QuotedDictationRequest_AndDictationMode_AreBlocked()
        {
            var quoted = _parser.Parse("pc-1", AssistantInputMode.Task, "Escreva 'desligue o computador'");
            Assert.Equal(OperationOutcomeState.Rejected, quoted.State);
            Assert.Equal(CommandErrorCodes.DictationCommandBlocked, quoted.ErrorCode);

            var dictation = _parser.Parse("pc-1", AssistantInputMode.Dictation, "desligue o computador");
            Assert.Equal(OperationOutcomeState.Rejected, dictation.State);
            Assert.Equal(CommandErrorCodes.DictationCommandBlocked, dictation.ErrorCode);
        }

        [Fact]
        public void AmbiguousShutdown_AsksClarification()
        {
            var result = _parser.Parse("pc-1", AssistantInputMode.Task, "Desligue");
            Assert.Equal(OperationOutcomeState.AwaitingClarification, result.State);
            Assert.Equal("AMBIGUOUS_TARGET", result.ErrorCode);
            Assert.Contains("tela", result.Candidates!);
            Assert.Contains("computador", result.Candidates!);
        }

        [Fact]
        public void MultipleMatchingBrowsers_AsksWhichOne()
        {
            var apps = new[] { "Microsoft Edge", "Mozilla Firefox", "Spotify" };
            var result = _parser.Parse("pc-1", AssistantInputMode.Task, "Abra o navegador", apps);
            Assert.Equal(OperationOutcomeState.AwaitingClarification, result.State);
            Assert.Equal("AMBIGUOUS_APP", result.ErrorCode);
            Assert.Equal(2, result.Candidates!.Count);

            var single = _parser.Parse("pc-1", AssistantInputMode.Task, "Abra o firefox", apps);
            Assert.Equal(OperationOutcomeState.AwaitingConfirmation, single.State);
            Assert.Equal("Mozilla Firefox", single.Proposal!.Steps[0].Parameters["appName"]);
        }

        [Fact]
        public void AssistantController_DuplicateRequestReplays_DifferentPayloadConflicts()
        {
            var controller = new AssistantController(_parser, new OperationIdempotencyStore())
            {
                ControllerContext = new ControllerContext
                {
                    HttpContext = new DefaultHttpContext
                    {
                        User = new ClaimsPrincipal(new ClaimsIdentity(
                            new[]
                            {
                                new Claim("device_id", "dev-1"),
                                new Claim("device_role", "FullControl")
                            },
                            "PairedDevice"))
                    }
                }
            };

            var req1 = new AssistantPlanRequest("req-t1", "pc-1", AssistantInputMode.Task, "volume em 40%");
            Assert.IsType<OkObjectResult>(controller.Plan(req1).Result);
            // Replay idêntico
            Assert.IsType<OkObjectResult>(controller.Plan(req1).Result);
            // Mesmo requestId com texto diferente => 409 IDEMPOTENCY_CONFLICT
            var reqConflict = req1 with { Text = "desligue o computador" };
            var conflict = Assert.IsType<ConflictObjectResult>(controller.Plan(reqConflict).Result);
            Assert.Contains(CommandErrorCodes.IdempotencyConflict, System.Text.Json.JsonSerializer.Serialize(conflict.Value));
        }
    }
}
