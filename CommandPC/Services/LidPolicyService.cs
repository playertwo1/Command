using System;
using System.Diagnostics.CodeAnalysis;
using System.IO;
using System.Text.Json;
using Command.Lib;
using Command.Models;
using Microsoft.Extensions.Logging;

namespace Command.Services
{
    public class LidPolicyService
    {
        private readonly IJobHistoryService? _jobHistory;
        private readonly ILidPowerAdapter? _lidPowerAdapter;
        private readonly string _lidStateFilePath;
        private readonly object _lidPolicyLock = new();
        private readonly Func<bool> _allowNativeExecution;
        private readonly ILogger? _logger;

        public LidPolicyService(
            IJobHistoryService? jobHistory = null,
            ILidPowerAdapter? lidPowerAdapter = null,
            string? lidStateFilePath = null,
            Func<bool>? allowNativeExecutionProvider = null,
            ILogger? logger = null)
        {
            _jobHistory = jobHistory;
            _lidPowerAdapter = lidPowerAdapter;
            _lidStateFilePath = string.IsNullOrWhiteSpace(lidStateFilePath)
                ? Path.Combine(AppPaths.LocalDir, "lid-policy-state.json")
                : lidStateFilePath;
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

        public LidPowerPolicyStatusDto GetLidPolicyStatus()
        {
            lock (_lidPolicyLock)
            {
                return BuildCurrentLidPolicyStatus();
            }
        }

        public LidPowerPolicyStatusDto SetLidPolicy(LidPowerPolicyUpdateRequest request, string? deviceId = null)
        {
            var now = DateTime.UtcNow;
            if (request == null || !request.Confirmed)
            {
                var current = GetLidPolicyStatus();
                current.ErrorCode = "CONFIRMATION_REQUIRED";
                current.ErrorMessage = "Confirmação explícita obrigatória para alterar a política da tampa.";
                current.TimestampUtc = now;
                return current;
            }

            lock (_lidPolicyLock)
            {
                string reqId = string.IsNullOrWhiteSpace(request.RequestId)
                    ? Guid.NewGuid().ToString("N")
                    : request.RequestId;
                string actionType = request.KeepAwakeOnAc
                    ? "system.lid_policy_enable"
                    : "system.lid_policy_restore";
                CommandJob? job = null;

                if (_jobHistory != null)
                {
                    try
                    {
                        job = _jobHistory.GetOrCreateJob(reqId, actionType, Environment.MachineName, deviceId, out _);
                    }
#pragma warning disable CA1031 // Job tracking failure must not block lid policy update
                    catch (Exception ex)
                    {
                        Lib.Log.Warning(ex, "Power: falha ao criar job de historico para politica da tampa {ActionType} ({RequestId})", actionType, reqId);
                    }
#pragma warning restore CA1031
                }

                var result = ExecuteLidPolicyUpdateLocked(request.KeepAwakeOnAc);
                result.JobId = job?.Id;
                result.TimestampUtc = DateTime.UtcNow;

                if (job != null)
                {
                    if (string.IsNullOrEmpty(result.ErrorCode))
                    {
                        TryUpdateJob(job.Id, "succeeded");
                    }
                    else
                    {
                        TryUpdateJob(job.Id, "failed", result.ErrorMessage ?? result.ErrorCode);
                    }
                }

                return result;
            }
        }

        private ILidPowerAdapter? ResolveLidAdapter()
        {
            if (_lidPowerAdapter != null)
            {
                return _lidPowerAdapter;
            }

            if (_allowNativeExecution() && OperatingSystem.IsWindows())
            {
                return new WindowsLidPowerAdapter();
            }

            return null;
        }

        private bool TryPrepareLidPolicyContext(
            DateTime now,
            string? unsupportedNoLidErrorCode,
            string noAdapterErrorMessage,
            string permissionDeniedFallbackMessage,
            string noLidFallbackMessage,
            [NotNullWhen(true)] out ILidPowerAdapter? adapter,
            [NotNullWhen(true)] out LidSchemeSnapshot? scheme,
            [NotNullWhen(false)] out LidPowerPolicyStatusDto? failureStatus)
        {
            scheme = null;
            adapter = ResolveLidAdapter();
            if (adapter == null)
            {
                failureStatus = new LidPowerPolicyStatusDto
                {
                    LidPresent = false,
                    CanModify = false,
                    State = "unsupported_no_lid",
                    ErrorCode = unsupportedNoLidErrorCode,
                    ErrorMessage = noAdapterErrorMessage,
                    TimestampUtc = now
                };
                return false;
            }

            var caps = adapter.GetCapabilities();
            if (caps.IsBlockedByPolicy)
            {
                failureStatus = new LidPowerPolicyStatusDto
                {
                    LidPresent = caps.LidPresent,
                    CanModify = false,
                    State = "blocked_by_policy",
                    ErrorCode = "BLOCKED_BY_POLICY",
                    ErrorMessage = caps.ErrorMessage ?? "Alteração bloqueada por política corporativa (GPO).",
                    TimestampUtc = now
                };
                return false;
            }

            if (caps.IsPermissionDenied)
            {
                failureStatus = new LidPowerPolicyStatusDto
                {
                    LidPresent = caps.LidPresent,
                    CanModify = false,
                    State = "permission_denied",
                    ErrorCode = "PERMISSION_DENIED",
                    ErrorMessage = caps.ErrorMessage ?? permissionDeniedFallbackMessage,
                    TimestampUtc = now
                };
                return false;
            }

            if (!caps.LidPresent)
            {
                failureStatus = new LidPowerPolicyStatusDto
                {
                    LidPresent = false,
                    CanModify = false,
                    State = "unsupported_no_lid",
                    ErrorCode = unsupportedNoLidErrorCode,
                    ErrorMessage = caps.ErrorMessage ?? noLidFallbackMessage,
                    TimestampUtc = now
                };
                return false;
            }

            if (!adapter.TryReadActiveScheme(out scheme, out bool readPermDenied, out bool readBlocked, out var readErr) || scheme == null)
            {
                (string state, string errCode) = MapLidPolicyError(readBlocked, readPermDenied);
                failureStatus = new LidPowerPolicyStatusDto
                {
                    LidPresent = true,
                    CanModify = false,
                    State = state,
                    ErrorCode = errCode,
                    ErrorMessage = readErr ?? "Falha ao ler a política de fechamento da tampa.",
                    TimestampUtc = now
                };
                return false;
            }

            failureStatus = null;
            return true;
        }

        private static (string State, string ErrorCode) MapLidPolicyError(bool blockedByPolicy, bool permissionDenied)
        {
            if (blockedByPolicy)
            {
                return ("blocked_by_policy", "BLOCKED_BY_POLICY");
            }

            if (permissionDenied)
            {
                return ("permission_denied", "PERMISSION_DENIED");
            }

            return ("error", "EXECUTION_FAILED");
        }

        private static bool TryApplyAndVerifyLidAction(
            ILidPowerAdapter adapter,
            Guid schemeGuid,
            uint expectedAcActionIndex,
            [NotNullWhen(true)] out LidSchemeSnapshot? readback,
            out bool permissionDenied,
            out bool blockedByPolicy,
            out string? applyError)
        {
            readback = null;
            bool applied = adapter.TryApplyScheme(schemeGuid, out permissionDenied, out blockedByPolicy, out applyError);
            return applied &&
                adapter.TryReadActiveScheme(out readback, out _, out _, out _) &&
                readback != null &&
                readback.SchemeGuid == schemeGuid &&
                readback.AcLidActionIndex == expectedAcActionIndex;
        }

        private static LidPowerPolicyStatusDto CreateLidPolicySchemeStatus(
            LidSchemeSnapshot scheme,
            string state,
            DateTime now,
            bool canModify = true,
            bool keepAwakeOnAc = false,
            bool managedByCommand = false,
            bool canUndo = false,
            uint? previousAcActionIndex = null,
            string? warningMessage = null,
            string? errorCode = null,
            string? errorMessage = null)
        {
            int acIndex = (int)scheme.AcLidActionIndex;
            int dcIndex = (int)scheme.DcLidActionIndex;
            int? previousIndex = previousAcActionIndex.HasValue ? (int)previousAcActionIndex.Value : null;

            return new LidPowerPolicyStatusDto
            {
                LidPresent = true,
                CanModify = canModify,
                State = state,
                ActiveSchemeGuid = scheme.SchemeGuid.ToString("D"),
                ActiveSchemeName = scheme.SchemeName,
                AcActionIndex = acIndex,
                DcActionIndex = dcIndex,
                AcActionLabel = FormatLidActionLabel(acIndex),
                DcActionLabel = FormatLidActionLabel(dcIndex),
                KeepAwakeOnAc = keepAwakeOnAc,
                ManagedByCommand = managedByCommand,
                CanUndo = canUndo,
                PreviousAcActionIndex = previousIndex,
                PreviousAcActionLabel = previousIndex.HasValue ? FormatLidActionLabel(previousIndex.Value) : null,
                WarningMessage = warningMessage,
                ErrorCode = errorCode,
                ErrorMessage = errorMessage,
                TimestampUtc = now
            };
        }

        private LidPowerPolicyStatusDto BuildCurrentLidPolicyStatus()
        {
            var now = DateTime.UtcNow;
            if (!TryPrepareLidPolicyContext(
                now,
                unsupportedNoLidErrorCode: null,
                noAdapterErrorMessage: "Simulação segura ativa sem adaptador de tampa configurado.",
                permissionDeniedFallbackMessage: "Sem permissão nativa para consultar ou alterar a política da tampa.",
                noLidFallbackMessage: "Este computador não possui tampa (desktop ou hardware incompatível).",
                out _,
                out var scheme,
                out var failureStatus))
            {
                return failureStatus;
            }

            var saved = LoadLidPersistedState();
            return EvaluateLidState(scheme, saved, now);
        }

        private LidPowerPolicyStatusDto ExecuteLidPolicyUpdateLocked(bool keepAwakeOnAc)
        {
            var now = DateTime.UtcNow;
            if (!TryPrepareLidPolicyContext(
                now,
                unsupportedNoLidErrorCode: "UNSUPPORTED_NO_LID",
                noAdapterErrorMessage: "Recurso indisponível sem adaptador de energia de tampa.",
                permissionDeniedFallbackMessage: "Sem permissão nativa para alterar a política da tampa.",
                noLidFallbackMessage: "Este computador não possui tampa.",
                out var adapter,
                out var scheme,
                out var failureStatus))
            {
                return failureStatus;
            }

            var saved = LoadLidPersistedState();

            if (keepAwakeOnAc)
            {
                // Idempotente se já estiver ativo pelo Command no plano atual
                if (saved != null &&
                    saved.AppliedByCommand &&
                    saved.SchemeGuid == scheme.SchemeGuid &&
                    scheme.AcLidActionIndex == 0)
                {
                    if (saved.PendingVerification)
                    {
                        saved.PendingVerification = false;
                        SaveLidPersistedState(saved);
                    }
                    return EvaluateLidState(scheme, saved, now);
                }

                // Se já estava "Não fazer nada" externamente, nunca inventar restauração
                if (scheme.AcLidActionIndex == 0 && (saved == null || !saved.AppliedByCommand || saved.SchemeGuid != scheme.SchemeGuid))
                {
                    if (saved != null && saved.SchemeGuid != scheme.SchemeGuid)
                    {
                        // Não sobrescreve nem cria restauração falsa para o plano atual
                    }
                    var dto = EvaluateLidState(scheme, null, now);
                    dto.State = "configured_externally";
                    dto.WarningMessage = "A política 'Não fazer nada' na tomada já estava configurada externamente no Windows.";
                    return dto;
                }

                uint previousAc = scheme.AcLidActionIndex;
                var pendingState = new LidPolicyPersistedState
                {
                    SchemeGuid = scheme.SchemeGuid,
                    PreviousAcIndex = previousAc,
                    AppliedByCommand = true,
                    PendingVerification = true,
                    AppliedAtUtc = now
                };
                SaveLidPersistedState(pendingState);

                if (!adapter.TryWriteAcLidAction(scheme.SchemeGuid, 0, out bool wPerm, out bool wBlock, out var wErr))
                {
                    // Falha antes/na gravação: limpa estado pendente se nada foi gravado
                    if (saved == null)
                    {
                        DeleteLidPersistedState();
                    }
                    else
                    {
                        SaveLidPersistedState(saved);
                    }

                    (string state, string errCode) = MapLidPolicyError(wBlock, wPerm);
                    return CreateLidPolicySchemeStatus(
                        scheme,
                        state,
                        now,
                        canModify: !wBlock && !wPerm,
                        errorCode: errCode,
                        errorMessage: wErr ?? "Falha ao gravar política da tampa.");
                }

                if (!TryApplyAndVerifyLidAction(
                    adapter,
                    scheme.SchemeGuid,
                    0,
                    out var readback,
                    out bool aPerm,
                    out bool aBlock,
                    out var aErr))
                {
                    // Falha pós-gravação: tentar restaurar AC anterior e reler
                    bool rollbackWritten = adapter.TryWriteAcLidAction(scheme.SchemeGuid, previousAc, out _, out _, out _);
                    if (rollbackWritten && TryApplyAndVerifyLidAction(
                        adapter,
                        scheme.SchemeGuid,
                        previousAc,
                        out var rollbackReadback,
                        out _,
                        out _,
                        out _))
                    {
                        DeleteLidPersistedState();
                        var restoredDto = EvaluateLidState(rollbackReadback, null, now);
                        restoredDto.ErrorCode = "EXECUTION_FAILED";
                        restoredDto.ErrorMessage = aErr ?? "Falha ao aplicar ou verificar a política da tampa; a política anterior foi restaurada.";
                        return restoredDto;
                    }

                    return new LidPowerPolicyStatusDto
                    {
                        LidPresent = true,
                        CanModify = !aBlock && !aPerm,
                        State = "error",
                        ActiveSchemeGuid = scheme.SchemeGuid.ToString("D"),
                        ActiveSchemeName = scheme.SchemeName,
                        RequiresLocalIntervention = true,
                        ErrorCode = "RESTORE_FAILED_LOCAL_INTERVENTION",
                        ErrorMessage = "Falha ao verificar a política da tampa e não foi possível confirmar a restauração automática. Verifique as Opções de Energia no Windows.",
                        TimestampUtc = now
                    };
                }

                pendingState.PendingVerification = false;
                SaveLidPersistedState(pendingState);
                return EvaluateLidState(readback, pendingState, now);
            }
            else
            {
                // Desfazer / restaurar política AC anterior
                if (saved == null || !saved.AppliedByCommand)
                {
                    if (scheme.AcLidActionIndex == 0)
                    {
                        var dto = EvaluateLidState(scheme, null, now);
                        dto.ErrorCode = "NOT_MANAGED_BY_COMMAND";
                        dto.ErrorMessage = "A política 'Não fazer nada' foi configurada externamente e não será sobrescrita pelo Command.";
                        return dto;
                    }

                    return EvaluateLidState(scheme, null, now);
                }

                if (saved.SchemeGuid != scheme.SchemeGuid)
                {
                    var dto = EvaluateLidState(scheme, saved, now);
                    dto.ErrorCode = "SCHEME_CHANGED";
                    dto.ErrorMessage = "O plano de energia ativo mudou; o Command não restaurará sobre o plano atual.";
                    return dto;
                }

                if (scheme.AcLidActionIndex != 0)
                {
                    // Alteração externa após aplicação pelo Command
                    DeleteLidPersistedState();
                    var dto = EvaluateLidState(scheme, null, now);
                    dto.State = "modified_externally";
                    dto.WarningMessage = "A política da tampa foi alterada externamente no Windows; nenhuma restauração automática foi aplicada.";
                    dto.ErrorCode = "MODIFIED_EXTERNALLY";
                    dto.ErrorMessage = dto.WarningMessage;
                    return dto;
                }

                uint targetAc = saved.PreviousAcIndex;
                if (!adapter.TryWriteAcLidAction(saved.SchemeGuid, targetAc, out bool wPerm, out bool wBlock, out var wErr))
                {
                    (string state, string errCode) = MapLidPolicyError(wBlock, wPerm);
                    return CreateLidPolicySchemeStatus(
                        scheme,
                        state,
                        now,
                        canModify: !wBlock && !wPerm,
                        keepAwakeOnAc: true,
                        managedByCommand: true,
                        canUndo: true,
                        previousAcActionIndex: targetAc,
                        errorCode: errCode,
                        errorMessage: wErr ?? "Falha ao restaurar política anterior da tampa.");
                }

                if (!TryApplyAndVerifyLidAction(
                    adapter,
                    saved.SchemeGuid,
                    targetAc,
                    out var readback,
                    out _,
                    out _,
                    out _))
                {
                    return new LidPowerPolicyStatusDto
                    {
                        LidPresent = true,
                        CanModify = true,
                        State = "error",
                        ActiveSchemeGuid = scheme.SchemeGuid.ToString("D"),
                        ActiveSchemeName = scheme.SchemeName,
                        RequiresLocalIntervention = true,
                        ErrorCode = "RESTORE_FAILED_LOCAL_INTERVENTION",
                        ErrorMessage = "Não foi possível confirmar a restauração da política da tampa. Verifique as Opções de Energia no Windows.",
                        TimestampUtc = now
                    };
                }

                DeleteLidPersistedState();
                return EvaluateLidState(readback, null, now);
            }
        }

        private static LidPowerPolicyStatusDto EvaluateLidState(
            LidSchemeSnapshot scheme,
            LidPolicyPersistedState? saved,
            DateTime now)
        {
            if (saved != null && saved.AppliedByCommand)
            {
                if (saved.SchemeGuid != scheme.SchemeGuid)
                {
                    return CreateLidPolicySchemeStatus(
                        scheme,
                        "scheme_changed",
                        now,
                        keepAwakeOnAc: scheme.AcLidActionIndex == 0,
                        previousAcActionIndex: saved.PreviousAcIndex,
                        warningMessage: "O plano de energia ativo mudou desde a última alteração do Command. Nenhuma alteração foi aplicada automaticamente ao novo plano.");
                }

                if (scheme.AcLidActionIndex != 0)
                {
                    if (saved.PendingVerification && scheme.AcLidActionIndex == saved.PreviousAcIndex)
                    {
                        return CreateLidPolicySchemeStatus(scheme, "inactive", now);
                    }

                    return CreateLidPolicySchemeStatus(
                        scheme,
                        "modified_externally",
                        now,
                        previousAcActionIndex: saved.PreviousAcIndex,
                        warningMessage: "A política de fechamento da tampa na tomada foi alterada externamente no Windows. Confirme uma nova ação se desejar reativar.");
                }

                return CreateLidPolicySchemeStatus(
                    scheme,
                    "active_by_command",
                    now,
                    keepAwakeOnAc: true,
                    managedByCommand: true,
                    canUndo: true,
                    previousAcActionIndex: saved.PreviousAcIndex);
            }

            if (scheme.AcLidActionIndex == 0)
            {
                return CreateLidPolicySchemeStatus(
                    scheme,
                    "configured_externally",
                    now,
                    keepAwakeOnAc: true);
            }

            return CreateLidPolicySchemeStatus(scheme, "inactive", now);
        }

        private static string FormatLidActionLabel(int index) => index switch
        {
            0 => "Não fazer nada",
            1 => "Suspender",
            2 => "Hibernar",
            3 => "Desligar",
            _ => $"Personalizado ({index})"
        };

        private LidPolicyPersistedState? LoadLidPersistedState()
        {
            try
            {
                if (!File.Exists(_lidStateFilePath))
                {
                    return null;
                }

                string json = File.ReadAllText(_lidStateFilePath);
                if (string.IsNullOrWhiteSpace(json))
                {
                    return null;
                }

                return JsonSerializer.Deserialize<LidPolicyPersistedState>(json);
            }
#pragma warning disable CA1031 // Best-effort lid policy state persistence read
            catch (Exception ex)
            {
                _logger?.LogWarning(ex, "Falha ao ler estado persistido da política da tampa.");
                return null;
            }
#pragma warning restore CA1031
        }

        private void SaveLidPersistedState(LidPolicyPersistedState state)
        {
            string? dir = Path.GetDirectoryName(_lidStateFilePath);
            if (!string.IsNullOrWhiteSpace(dir))
            {
                Directory.CreateDirectory(dir);
            }

            string tempPath = _lidStateFilePath + ".tmp";
            string json = JsonSerializer.Serialize(state);
            File.WriteAllText(tempPath, json);
            File.Move(tempPath, _lidStateFilePath, overwrite: true);
        }

        private void DeleteLidPersistedState()
        {
            try
            {
                if (File.Exists(_lidStateFilePath))
                {
                    File.Delete(_lidStateFilePath);
                }
            }
#pragma warning disable CA1031 // Best-effort lid policy state persistence cleanup
            catch (Exception ex)
            {
                _logger?.LogWarning(ex, "Falha ao remover estado persistido da política da tampa.");
            }
#pragma warning restore CA1031
        }

        private sealed class LidPolicyPersistedState
        {
            public Guid SchemeGuid { get; set; }
            public uint PreviousAcIndex { get; set; }
            public bool AppliedByCommand { get; set; }
            public bool PendingVerification { get; set; }
            public DateTime AppliedAtUtc { get; set; }
        }
    }
}
