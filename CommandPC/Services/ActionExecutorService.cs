using System;
using System.Collections.Generic;
using System.Linq;
using System.Threading.Tasks;
using Command.Actions;
using Command.Lib;
using Command.Models;
using Microsoft.Extensions.Logging;

namespace Command.Services
{
    /// <summary>
    /// Despacha cada DeckAction para o IActionProvider do seu tipo. Os tipos em si vivem em
    /// Actions/Providers; aqui so ficam a busca pelo tipo e o tratamento de erro.
    /// </summary>
    public class ActionExecutorService
    {
        public const int MaxCallDepth = 10;

        private readonly ILogger<ActionExecutorService> _logger;
        private readonly IReadOnlyList<IActionProvider> _providers;
        private readonly Dictionary<string, IActionProvider> _byType = new(StringComparer.OrdinalIgnoreCase);

        public ActionExecutorService(ILogger<ActionExecutorService> logger, IEnumerable<IActionProvider> providers)
        {
            _logger = logger;
            _providers = providers.ToList();
            foreach (var p in _providers)
            {
                _byType[p.Type] = p;
                foreach (var alias in p.Aliases) _byType[alias] = p;
            }
        }

        public IReadOnlyList<IActionProvider> Providers => _providers;

        public IEnumerable<IStatefulActionProvider> StatefulProviders => _providers.OfType<IStatefulActionProvider>();

        public IActionProvider? Find(string? type) =>
            type != null && _byType.TryGetValue(type, out var p) ? p : null;

        /// <summary>Schema de todos os tipos, com os campos derivados preenchidos.</summary>
        public List<ActionSchema> DescribeAll() => _providers.Select(p =>
        {
            var schema = p.Describe();
            schema.Type = p.Type;
            schema.Privileged = ActionPolicy.IsPrivileged(new DeckAction { Type = p.Type });
            if (p is IStatefulActionProvider sp) schema.StateEvent = sp.StateEvent;
            return schema;
        }).ToList();

        /// <param name="buttonId">Botao que disparou a acao (nulo em /execute avulso).</param>
        public Task<ActionExecutionResult> ExecuteActionAsync(DeckAction action, string? buttonId = null, bool confirmed = false) =>
            ExecuteActionCoreAsync(action, buttonId, confirmed, depth: 0);

        private async Task<ActionExecutionResult> ExecuteActionCoreAsync(DeckAction action, string? buttonId, bool confirmed, int depth)
        {
            if (depth >= MaxCallDepth)
            {
                _logger.LogWarning("Max action call depth ({MaxDepth}) exceeded for {Type}", MaxCallDepth, action.Type);
                return ActionExecutionResult.Fail(
                    "MAX_CALL_DEPTH_EXCEEDED",
                    L.T("Limite máximo de encadeamento de ações excedido."));
            }

            if (string.Equals(action.Type, "none", StringComparison.OrdinalIgnoreCase))
                return ActionExecutionResult.Ok();

            var provider = Find(action.Type);
            if (provider == null)
            {
                _logger.LogWarning("Unknown action type: {Type}", action.Type);
                var message = string.IsNullOrWhiteSpace(action.Type)
                    ? L.T("Tipo de ação desconhecido.")
                    : L.T("Tipo de ação desconhecido: {type}.", ("type", action.Type));
                return ActionExecutionResult.Fail(ActionExecutionResult.UnknownActionCode, message);
            }

            ActionExecutionResult? chainedFailure = null;
            ActionContext? context = null;
            try
            {
                _logger.LogInformation("Executing action type: {Type}", action.Type);
                context = new ActionContext(action, buttonId, async (next, id, continueOnError) =>
                {
                    var stepResult = await ExecuteActionCoreAsync(next, id, confirmed, depth + 1);
                    if (!stepResult.Success && !continueOnError && chainedFailure == null)
                        chainedFailure = stepResult;
                    return stepResult;
                })
                {
                    Confirmed = confirmed,
                };
                await provider.ExecuteAsync(context);
            }
            catch (ArgumentException ex)
            {
                _logger.LogWarning(ex, "Invalid parameters for action {Type}", action.Type);
                return ActionExecutionResult.Fail(
                    ActionExecutionResult.InvalidParametersCode,
                    ex.Message);
            }
#pragma warning disable CA1031 // Fronteira de execucao de provedores de acao traduz falhas em ActionExecutionResult.Fail
            catch (Exception ex)
            {
                _logger.LogError(ex, "Error executing action {Type}", action.Type);
                return ActionExecutionResult.Fail(
                    ActionExecutionResult.ExecutionFailedCode,
                    L.T("Não foi possível executar a ação."));
            }
#pragma warning restore CA1031

            var effectiveFailure = context?.ReportedFailure ?? chainedFailure;
            if (effectiveFailure != null)
            {
                return ActionExecutionResult.Fail(
                    effectiveFailure.ErrorCode ?? ActionExecutionResult.ExecutionFailedCode,
                    effectiveFailure.ErrorMessage ?? L.T("Não foi possível executar a ação."));
            }

            return ActionExecutionResult.Ok();
        }
    }
}
