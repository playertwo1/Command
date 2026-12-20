using System;
using System.Collections.Generic;
using System.Threading;
using System.Threading.Tasks;
using Command.Models;

namespace Command.Services
{
    public sealed record StepExecutionResult(
        string StepId,
        OperationOutcomeState State,
        string? ErrorCode = null);

    public sealed record MultiStepRunResult(
        string PlanId,
        OperationOutcomeState FinalState,
        int CompletedSteps,
        int TotalSteps,
        IReadOnlyList<StepExecutionResult> Steps,
        string? ErrorCode = null);

    /// <summary>
    /// Executor sequencial de tarefas de múltiplas etapas (T3).
    /// Bloqueia modo Dictation, para em cancelamento/falha/resultado Unknown sem retry automático,
    /// reporta estado Partial quando parte do plano já foi executada e aceita tomada manual.
    /// </summary>
    public sealed class MultiStepTaskRunner
    {
        private readonly TimeProvider _time;

        public MultiStepTaskRunner(TimeProvider? time = null)
        {
            _time = time ?? TimeProvider.System;
        }

        public async Task<MultiStepRunResult> ExecuteAsync(
            TaskPlanProposal proposal,
            Func<TaskPlanStep, CancellationToken, Task<StepExecutionResult>> stepExecutor,
            CancellationToken cancellationToken = default,
            Func<bool>? isManualTakeoverActive = null)
        {
            ArgumentNullException.ThrowIfNull(proposal);
            ArgumentNullException.ThrowIfNull(stepExecutor);

            if (proposal.Mode == AssistantInputMode.Dictation)
            {
                return new MultiStepRunResult(
                    proposal.PlanId,
                    OperationOutcomeState.Rejected,
                    0,
                    proposal.Steps.Count,
                    Array.Empty<StepExecutionResult>(),
                    CommandErrorCodes.DictationCommandBlocked);
            }

            if (!proposal.IsValidForExecution(_time.GetUtcNow()))
            {
                return new MultiStepRunResult(
                    proposal.PlanId,
                    OperationOutcomeState.Rejected,
                    0,
                    proposal.Steps.Count,
                    Array.Empty<StepExecutionResult>(),
                    CommandErrorCodes.OperationExpired);
            }

            var results = new List<StepExecutionResult>(proposal.Steps.Count);
            var completed = 0;

            foreach (var step in proposal.Steps)
            {
                if (cancellationToken.IsCancellationRequested)
                {
                    return new MultiStepRunResult(
                        proposal.PlanId,
                        completed > 0 ? OperationOutcomeState.Partial : OperationOutcomeState.Cancelled,
                        completed,
                        proposal.Steps.Count,
                        results,
                        "USER_CANCELLED");
                }

                if (isManualTakeoverActive?.Invoke() == true)
                {
                    return new MultiStepRunResult(
                        proposal.PlanId,
                        OperationOutcomeState.Paused,
                        completed,
                        proposal.Steps.Count,
                        results,
                        "MANUAL_TAKEOVER");
                }

                var stepResult = await stepExecutor(step, cancellationToken).ConfigureAwait(false);
                results.Add(stepResult);

                if (stepResult.State == OperationOutcomeState.Completed)
                {
                    completed++;
                    continue;
                }

                // Nunca repete automaticamente uma etapa com falha ou resultado desconhecido.
                var finalState = stepResult.State == OperationOutcomeState.Unknown
                    ? OperationOutcomeState.Unknown
                    : (completed > 0 ? OperationOutcomeState.Partial : stepResult.State);

                return new MultiStepRunResult(
                    proposal.PlanId,
                    finalState,
                    completed,
                    proposal.Steps.Count,
                    results,
                    stepResult.ErrorCode);
            }

            return new MultiStepRunResult(
                proposal.PlanId,
                OperationOutcomeState.Completed,
                completed,
                proposal.Steps.Count,
                results);
        }
    }
}
