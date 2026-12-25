using System;
using System.Collections.Generic;
using System.Runtime.InteropServices;
using Command.Actions.Providers;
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

        private static readonly HashSet<string> AllowedActions = new(StringComparer.Ordinal)
        {
            "lock", "sleep", "shutdown", "restart", "display_off"
        };

        public PowerActionExecutor(
            IJobHistoryService? jobHistory = null,
            Func<bool>? lockWorkstationInvoker = null,
            Func<bool>? suspendStateInvoker = null,
            Func<bool, bool>? exitWindowsInvoker = null,
            IDisplayPowerAdapter? displayPowerAdapter = null,
            Func<bool>? allowNativeExecutionProvider = null,
            ILogger? logger = null)
        {
            _jobHistory = jobHistory;
            _lockWorkstationInvoker = lockWorkstationInvoker;
            _suspendStateInvoker = suspendStateInvoker;
            _exitWindowsInvoker = exitWindowsInvoker;
            _displayPowerAdapter = displayPowerAdapter;
            _allowNativeExecution = allowNativeExecutionProvider ?? (() => false);
            _logger = logger;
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

        public PowerActionResultDto ExecutePowerAction(PowerActionRequest request, string? deviceId = null)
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

            // Allowlist fechada. Nada de shell, hibernação ou nome de processo.
            if (!AllowedActions.Contains(action))
            {
                _logger?.LogWarning("Ação de energia rejeitada por violar a allowlist estrita.");
                return new PowerActionResultDto
                {
                    Success = false,
                    Action = request.Action ?? string.Empty,
                    Status = "failed",
                    ErrorCode = "ACTION_NOT_ALLOWED",
                    ErrorMessage = "Ação não permitida. Use lock, sleep, shutdown, restart ou display_off.",
                    TimestampUtc = now
                };
            }

            // Registro e auditoria via JobHistoryService. Só o tipo da ação, nunca um comando.
            string reqId = string.IsNullOrWhiteSpace(request.RequestId) ? Guid.NewGuid().ToString("N") : request.RequestId;
            string actionType = action switch
            {
                "lock" => "system.lock_workstation",
                "sleep" => "system.sleep",
                "shutdown" => "system.shutdown",
                "display_off" => "system.display_off",
                _ => "system.restart"
            };
            CommandJob? job = null;

            if (_jobHistory != null)
            {
                try
                {
                    job = _jobHistory.GetOrCreateJob(reqId, actionType, Environment.MachineName, deviceId, out _);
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
                if (job != null)
                {
                    TryUpdateJob(job.Id, "succeeded");
                }

                _logger?.LogInformation("Ação de energia '{Action}' executada com sucesso.", action);
                return new PowerActionResultDto
                {
                    Success = true,
                    Action = action,
                    Status = "succeeded",
                    JobId = job?.Id,
                    Message = successMessage,
                    TimestampUtc = DateTime.UtcNow
                };
            }
            else
            {
                string err = errorMessage ?? $"Falha ao executar comando de '{action}'.";
                if (job != null)
                {
                    TryUpdateJob(job.Id, "failed", err);
                }

                return new PowerActionResultDto
                {
                    Success = false,
                    Action = action,
                    Status = "failed",
                    ErrorCode = errorCode ?? "EXECUTION_FAILED",
                    ErrorMessage = err,
                    JobId = job?.Id,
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
                return LockWorkStationNative();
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
                return SetSuspendStateNative(false, false, false);
            }

            // Simulação segura quando AllowNativeExecution for falso
            _logger?.LogInformation("[Simulação Segura] SetSuspendState invocado com sucesso (AllowNativeExecution=false)");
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

        [LibraryImport("user32.dll", EntryPoint = "LockWorkStation", SetLastError = true)]
        [return: MarshalAs(UnmanagedType.Bool)]
        private static partial bool LockWorkStationNative();

        [LibraryImport("Powrprof.dll", EntryPoint = "SetSuspendState", SetLastError = true)]
        [return: MarshalAs(UnmanagedType.Bool)]
        private static partial bool SetSuspendStateNative(
            [MarshalAs(UnmanagedType.Bool)] bool hibernate,
            [MarshalAs(UnmanagedType.Bool)] bool forceCritical,
            [MarshalAs(UnmanagedType.Bool)] bool disableWakeEvent);
    }
}
