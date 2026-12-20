using System;
using System.Collections.Generic;
using System.Threading;
using System.Threading.Tasks;
using Command.Models;
using Command.Services;
using Xunit;

namespace Command.Tests
{
    public sealed class TaskRunnerAndVisualGuardT3T4Tests
    {
        private static TaskPlanProposal SamplePlan(AssistantInputMode mode = AssistantInputMode.Task) =>
            new(
                PlanId: "plan-1",
                PcId: "pc-1",
                Mode: mode,
                SessionGeneration: "g-1",
                ExpiresAtUtc: DateTimeOffset.UtcNow.AddMinutes(5),
                Steps: new[]
                {
                    new TaskPlanStep("s1", "apps.open_authorized", new Dictionary<string, string>(), false, "app_open"),
                    new TaskPlanStep("s2", "audio.volume.set", new Dictionary<string, string> { ["percent"] = "30" }, false, "vol_30")
                });

        [Fact]
        public async Task MultiStepRunner_CompletesSequentially_AndBlocksDictation()
        {
            var runner = new MultiStepTaskRunner();
            var blocked = await runner.ExecuteAsync(
                SamplePlan(AssistantInputMode.Dictation),
                (s, _) => Task.FromResult(new StepExecutionResult(s.StepId, OperationOutcomeState.Completed)));
            Assert.Equal(OperationOutcomeState.Rejected, blocked.FinalState);
            Assert.Equal(CommandErrorCodes.DictationCommandBlocked, blocked.ErrorCode);

            var ok = await runner.ExecuteAsync(
                SamplePlan(),
                (s, _) => Task.FromResult(new StepExecutionResult(s.StepId, OperationOutcomeState.Completed)));
            Assert.Equal(OperationOutcomeState.Completed, ok.FinalState);
            Assert.Equal(2, ok.CompletedSteps);
        }

        [Fact]
        public async Task MultiStepRunner_StopsOnUnknownWithoutRetry_AndPausesOnManualTakeover()
        {
            var runner = new MultiStepTaskRunner();
            var calls = 0;
            var unknown = await runner.ExecuteAsync(
                SamplePlan(),
                (s, _) =>
                {
                    calls++;
                    return Task.FromResult(s.StepId == "s1"
                        ? new StepExecutionResult("s1", OperationOutcomeState.Completed)
                        : new StepExecutionResult("s2", OperationOutcomeState.Unknown, CommandErrorCodes.UnknownOutcome));
                });
            Assert.Equal(OperationOutcomeState.Unknown, unknown.FinalState);
            Assert.Equal(1, unknown.CompletedSteps);
            Assert.Equal(2, calls);

            var paused = await runner.ExecuteAsync(
                SamplePlan(),
                (s, _) => Task.FromResult(new StepExecutionResult(s.StepId, OperationOutcomeState.Completed)),
                isManualTakeoverActive: () => true);
            Assert.Equal(OperationOutcomeState.Paused, paused.FinalState);
            Assert.Equal("MANUAL_TAKEOVER", paused.ErrorCode);
        }

        [Fact]
        public void VisualAssistanceGuard_DisabledByDefault_AndRejectsStaleSceneOrFocus()
        {
            var scene = new VisualSceneToken("hwnd-1", 10, DateTimeOffset.UtcNow);
            var defaultGuard = new VisualAssistanceGuard();
            Assert.False(defaultGuard.IsEnabled);
            Assert.Equal("EXPERIMENTAL_T4_DISABLED", defaultGuard.ValidateBeforeAction(scene, "hwnd-1", 10, false, false, true).ReasonCode);

            var enabled = new VisualAssistanceGuard(isEnabled: true);
            Assert.Equal("STALE_SCENE_GENERATION", enabled.ValidateBeforeAction(scene, "hwnd-1", 11, false, false, true).ReasonCode);
            Assert.Equal("WINDOW_FOCUS_CHANGED", enabled.ValidateBeforeAction(scene, "hwnd-2", 10, false, false, true).ReasonCode);
            Assert.Equal("LOCAL_CONFIRMATION_REQUIRED", enabled.ValidateBeforeAction(scene, "hwnd-1", 10, false, true, false).ReasonCode);
            Assert.True(enabled.ValidateBeforeAction(scene, "hwnd-1", 10, false, true, true).Allowed);
        }
    }
}
