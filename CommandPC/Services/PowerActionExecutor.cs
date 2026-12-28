using System;
using System.Collections.Generic;
using Command.Actions.Providers;
using Command.Interop;
using Command.Lib;
using Command.Models;
using Microsoft.Extensions.Logging;

namespace Command.Services
{
    public partial class PowerActionExecutor
    {
        private readonly IJobHistoryService? _jobHistory;
        private readonly Func<bool>? _lockWorkstationInvoker;
        private readonly Func<bool>? _suspendStateInvoker;
        private readonly Func<bool, bool>? _exitWindowsInvoker;
        private readonly IDisplayPowerAdapter? _displayPowerAdapter;
        private readonly Func<bool> _allowNativeExecution;
        private readonly ILogger? _logger;
        private readonly Func<bool>? _hibernateInvoker;
        private readonly Func<bool>? _logoffInvoker;

        private static readonly HashSet<string> AllowedActions = new(StringComparer.Ordinal)
        {
            "lock", "sleep", "hibernate", "logoff", "shutdown", "restart", "display_off"
        };

        internal static bool IsActionAllowed(string action) => AllowedActions.Contains(action);

        internal static string GetAuditActionType(string action) => action switch
        {
            "lock" => "system.lock_workstation",
            "sleep" => "system.sleep",
            "hibernate" => "system.hibernate",
            "logoff" => "system.logoff",
            "shutdown" => "system.shutdown",
            "display_off" => "system.display_off",
            _ => "system.restart"
        };

        public PowerActionExecutor(
            IJobHistoryService? jobHistory = null,
            Func<bool>? lockWorkstationInvoker = null,
            Func<bool>? suspendStateInvoker = null,
            Func<bool, bool>? exitWindowsInvoker = null,
            IDisplayPowerAdapter? displayPowerAdapter = null,
            Func<bool>? allowNativeExecutionProvider = null,
            ILogger? logger = null,
            Func<bool>? hibernateInvoker = null,
            Func<bool>? logoffInvoker = null)
        {
            _jobHistory = jobHistory;
            _lockWorkstationInvoker = lockWorkstationInvoker;
            _suspendStateInvoker = suspendStateInvoker;
            _exitWindowsInvoker = exitWindowsInvoker;
            _displayPowerAdapter = displayPowerAdapter;
            _allowNativeExecution = allowNativeExecutionProvider ?? (() => false);
            _logger = logger;
            _hibernateInvoker = hibernateInvoker;
            _logoffInvoker = logoffInvoker;
        }

        private void TryUpdateJob(string jobId, string status, string? errorMessage = null)
        {
            try
            {
                _jobHistory?.UpdateJob(jobId, status, errorMessage);
            }
#pragma warning disable CA1031 // Job tracking failure must not change the result of an executed power action
            catch (Exception ex)
            {
                _logger?.LogWarning(ex, "Falha ao atualizar job de histórico {JobId} para {Status}", jobId, status);
            }
#pragma warning restore CA1031
        }

        public PowerActionResultDto ExecutePowerAction(PowerActionRequest request, string? deviceId = null) =>
            ExecutePowerActionInternal(request, deviceId, existingJobId: null);

        internal PowerActionResultDto ExecutePowerActionInternal(
            PowerActionRequest request,
            string? deviceId = null,
            string? existingJobId = null)
        {
            var now = DateTime.UtcNow;

            // Regra de Segurança: Confirmação Explícita Obrigatória
            if (request == null || !request.Confirmed)
            {
                _logger?.LogWarning("Ação de energia abortada: falta de confirmação explícita.");
                return new PowerActionResultDto
                {
                    Success = false,
                    Action = request?.Action ?? string.Empty,
                    Status = "aborted",
                    ErrorCode = "CONFIRMATION_REQUIRED",
                    ErrorMessage = "Confirmação explícita obrigatória para ações de energia/sessão.",
                    TimestampUtc = now
                };
            }

            string action = request.Action?.Trim().ToLowerInvariant() ?? string.Empty;

            // Allowlist fechada. Nada de shell ou nome de processo.
            if (!AllowedActions.Contains(action))
            {
                _logger?.LogWarning("Ação de energia rejeitada por violar a allowlist estrita.");
                return new PowerActionResultDto
                {
                    Success = false,
                    Action = request.Action ?? string.Empty,
                    Status = "failed",
                    ErrorCode = "ACTION_NOT_ALLOWED",
                    ErrorMessage = "Ação não permitida. Use lock, sleep, hibernate, logoff, shutdown, restart ou display_off.",
                    TimestampUtc = now
                };
            }

            // Registro e auditoria via JobHistoryService. Só o tipo da ação, nunca um comando.
            string reqId = string.IsNullOrWhiteSpace(request.RequestId) ? Guid.NewGuid().ToString("N") : request.RequestId;
            string actionType = GetAuditActionType(action);
            string? jobId = existingJobId;

            if (string.IsNullOrWhiteSpace(jobId) && _jobHistory != null)
            {
                try
                {
                    var job = _jobHistory.GetOrCreateJob(reqId, actionType, Environment.MachineName, deviceId, out _);
                    jobId = job?.Id;
                }
#pragma warning disable CA1031 // Job tracking failure must not block power action execution
                catch (Exception ex)
                {
                    Lib.Log.Warning(ex, "Power: falha ao criar job de historico para {ActionType} ({RequestId})", actionType, reqId);
                }
#pragma warning restore CA1031
            }

            bool executionResult = false;
            string? errorCode = null;
            string? errorMessage = null;
            string? successMessage = null;

            try
            {
                if (action == "lock")
                {
                    executionResult = PerformLockWorkstation();
                }
                else if (action == "sleep")
                {
                    executionResult = PerformSuspendState();
                }
                else if (action == "hibernate")
                {
                    executionResult = PerformHibernate(out errorMessage);
                }
                else if (action == "logoff")
                {
                    executionResult = PerformLogoff(out errorMessage);
                }
                else if (action == "display_off")
                {
                    executionResult = PerformDisplayOff(out errorCode, out errorMessage, out successMessage);
                }
                else
                {
                    executionResult = PerformExitWindows(action == "restart");
                }
            }
#pragma warning disable CA1031 // Power action fault boundary returns structured failure result
            catch (Exception ex)
            {
                _logger?.LogError(ex, "Falha ao executar ação de energia '{Action}'", action);
                executionResult = false;
                errorMessage = ex.Message;
            }
#pragma warning restore CA1031

            if (executionResult)
            {
                if (!string.IsNullOrWhiteSpace(jobId))
                {
                    TryUpdateJob(jobId, "succeeded");
                }

                _logger?.LogInformation("Ação de energia '{Action}' executada com sucesso.", action);
                return new PowerActionResultDto
                {
                    Success = true,
                    Action = action,
                    Status = "succeeded",
                    JobId = jobId,
                    Message = successMessage,
                    TimestampUtc = DateTime.UtcNow
                };
            }
            else
            {
                string err = errorMessage ?? $"Falha ao executar comando de '{action}'.";
                if (!string.IsNullOrWhiteSpace(jobId))
                {
                    TryUpdateJob(jobId, "failed", err);
                }

                return new PowerActionResultDto
                {
                    Success = false,
                    Action = action,
                    Status = "failed",
                    ErrorCode = errorCode ?? "EXECUTION_FAILED",
                    ErrorMessage = err,
                    JobId = jobId,
                    TimestampUtc = DateTime.UtcNow
                };
            }
        }

        private bool PerformLockWorkstation()
        {
            if (_lockWorkstationInvoker != null)
            {
                return _lockWorkstationInvoker();
            }

            if (_allowNativeExecution() && OperatingSystem.IsWindows())
            {
                return User32NativeMethods.LockWorkStation();
            }

            // Simulação segura quando AllowNativeExecution for falso
            _logger?.LogInformation("[Simulação Segura] LockWorkStation invocado com sucesso (AllowNativeExecution=false)");
            return true;
        }

        private bool PerformSuspendState()
        {
            if (_suspendStateInvoker != null)
            {
                return _suspendStateInvoker();
            }

            if (_allowNativeExecution() && OperatingSystem.IsWindows())
            {
                return PowrprofNativeMethods.SetSuspendState(false, false, false);
            }

            // Simulação segura quando AllowNativeExecution for falso
            _logger?.LogInformation("[Simulação Segura] SetSuspendState invocado com sucesso (AllowNativeExecution=false)");
            return true;
        }

        private bool PerformHibernate(out string? errorMessage)
        {
            errorMessage = null;
            if (_hibernateInvoker != null)
            {
                var ok = _hibernateInvoker();
                if (!ok)
                {
                    errorMessage = "Não foi possível hibernar o PC. Verifique se a hibernação está habilitada no Windows (powercfg /h on).";
                }
                return ok;
            }

            if (_allowNativeExecution() && OperatingSystem.IsWindows())
            {
                var ok = PowrprofNativeMethods.SetSuspendState(true, false, false);
                if (!ok)
                {
                    errorMessage = "Não foi possível hibernar o PC. Verifique se a hibernação está habilitada no Windows (powercfg /h on).";
                }
                return ok;
            }

            // Simulação segura quando AllowNativeExecution for falso
            _logger?.LogInformation("[Simulação Segura] SetSuspendState(hibernate=true) invocado com sucesso (AllowNativeExecution=false)");
            return true;
        }

        private bool PerformLogoff(out string? errorMessage)
        {
            errorMessage = null;
            if (_logoffInvoker != null)
            {
                var ok = _logoffInvoker();
                if (!ok)
                {
                    errorMessage = "Não foi possível encerrar a sessão interativa atual do Windows.";
                }
                return ok;
            }

            if (_allowNativeExecution() && OperatingSystem.IsWindows())
            {
                var ok = WindowsProvider.TryLogoff();
                if (!ok)
                {
                    errorMessage = "Não foi possível encerrar a sessão interativa atual do Windows.";
                }
                return ok;
            }

            // Simulação segura quando AllowNativeExecution for falso
            _logger?.LogInformation("[Simulação Segura] ExitWindowsEx(logoff) invocado com sucesso (AllowNativeExecution=false)");
            return true;
        }

        private bool PerformExitWindows(bool restart)
        {
            if (_exitWindowsInvoker != null)
            {
                return _exitWindowsInvoker(restart);
            }

            if (_allowNativeExecution() && OperatingSystem.IsWindows())
            {
                return WindowsProvider.TryExitWindows(restart);
            }

            // Simulação segura quando AllowNativeExecution for falso. Não chama ExitWindowsEx.
            _logger?.LogInformation(
                "[Simulação Segura] ExitWindowsEx {Mode} (AllowNativeExecution=false)",
                restart ? "restart" : "shutdown");
            return true;
        }

        private bool PerformDisplayOff(
            out string? errorCode,
            out string? errorMessage,
            out string? successMessage)
        {
            errorCode = null;
            errorMessage = null;
            successMessage = null;

            var adapter = _displayPowerAdapter;
            if (adapter == null)
            {
                if (!_allowNativeExecution())
                {
                    _logger?.LogInformation("[Simulação Segura] SC_MONITORPOWER (AllowNativeExecution=false)");
                    successMessage = "Comando para desligar a tela enviado (simulação segura).";
                    return true;
                }

                if (!OperatingSystem.IsWindows())
                {
                    errorCode = "UNSUPPORTED_OS";
                    errorMessage = "Desligamento de tela suportado apenas no Windows.";
                    return false;
                }

                adapter = new WindowsDisplayPowerAdapter();
            }

            if (!adapter.HasValidInteractiveSession())
            {
                errorCode = "NO_INTERACTIVE_SESSION";
                errorMessage = "Nenhuma sessão interativa válida disponível para desligar a tela.";
                return false;
            }

            if (!adapter.TryTurnOffDisplays(out var adapterError))
            {
                errorCode = "EXECUTION_FAILED";
                errorMessage = adapterError ?? "Falha ao enviar comando para desligar a tela.";
                return false;
            }

            successMessage = "Comando para desligar a tela enviado. Entrada do usuário pode reativar a tela; nem todos os monitores confirmam o estado físico.";
            return true;
        }
    }
}
