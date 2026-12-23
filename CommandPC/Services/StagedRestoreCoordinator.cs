using System;
using System.Collections.Generic;
using System.Linq;
using System.Text.Json;
using Command.Lib;
using Command.Models;
using Microsoft.Extensions.Logging;

namespace Command.Services
{
    /// <summary>
    /// Coordinates dry-run diff previews, pre-restore safety snapshot creation,
    /// ActionPolicy enforcement, staged restore application, and automatic or
    /// manual rollback across profiles, custom routines, and device permissions.
    /// </summary>
    public class StagedRestoreCoordinator
    {
        private static readonly JsonSerializerOptions CloneJson = new()
        {
            PropertyNamingPolicy = JsonNamingPolicy.CamelCase,
            PropertyNameCaseInsensitive = true,
        };

        private readonly StreamDeckConfigService _deckConfig;
        private readonly IRoutineService _routineService;
        private readonly ISecurityPolicyService _securityPolicyService;
        private readonly LocalBackupCatalogService _catalog;
        private readonly ILogger<StagedRestoreCoordinator> _logger;
        private readonly object _restoreLock = new();

        public StagedRestoreCoordinator(
            StreamDeckConfigService deckConfig,
            IRoutineService routineService,
            ISecurityPolicyService securityPolicyService,
            LocalBackupCatalogService catalog,
            ILogger<StagedRestoreCoordinator> logger)
        {
            _deckConfig = deckConfig ?? throw new ArgumentNullException(nameof(deckConfig));
            _routineService = routineService ?? throw new ArgumentNullException(nameof(routineService));
            _securityPolicyService = securityPolicyService ?? throw new ArgumentNullException(nameof(securityPolicyService));
            _catalog = catalog ?? throw new ArgumentNullException(nameof(catalog));
            _logger = logger ?? throw new ArgumentNullException(nameof(logger));
        }

        public BackupRestorePreviewDto BuildPreview(
            IReadOnlyList<DeckProfile>? incomingProfiles,
            IReadOnlyList<RoutineDefinitionDto>? incomingRoutines,
            IReadOnlyList<DevicePermissionDto>? incomingPermissions,
            bool isLocalRequest,
            string format = "command",
            int? convertedButtons = null)
        {
            var validProfiles = (incomingProfiles ?? Array.Empty<DeckProfile>())
                .Where(p => p != null && StreamDeckConfigService.IsValidProfileId(p.Id))
                .ToList();
            var validRoutines = (incomingRoutines ?? Array.Empty<RoutineDefinitionDto>())
                .Where(r => r != null && !string.IsNullOrWhiteSpace(r.Id))
                .ToList();
            var validPermissions = (incomingPermissions ?? Array.Empty<DevicePermissionDto>())
                .Where(p => p != null && !string.IsNullOrWhiteSpace(p.DeviceId) && !string.IsNullOrWhiteSpace(p.Role))
                .ToList();

            var addedProfiles = new List<string>();
            var replacedProfiles = new List<string>();
            foreach (var profile in validProfiles)
            {
                var label = string.IsNullOrWhiteSpace(profile.Name) ? profile.Id : profile.Name;
                if (_deckConfig.TryGetProfile(profile.Id, out _))
                {
                    replacedProfiles.Add(label);
                }
                else
                {
                    addedProfiles.Add(label);
                }
            }

            var existingRoutineIds = _routineService
                .GetCustomRoutines()
                .Select(r => r.Id)
                .ToHashSet(StringComparer.OrdinalIgnoreCase);

            int routinesAdded = 0;
            int routinesReplaced = 0;
            foreach (var routine in validRoutines)
            {
                if (existingRoutineIds.Contains(routine.Id)) routinesReplaced++;
                else routinesAdded++;
            }

            int permissionsAdded = 0;
            int permissionsReplaced = 0;
            int permissionsSkippedRemote = 0;
            string? permissionsNotice = null;
            if (isLocalRequest)
            {
                var existingPermissionIds = _securityPolicyService
                    .GetDevicePermissions()
                    .Select(p => p.DeviceId)
                    .ToHashSet(StringComparer.OrdinalIgnoreCase);

                foreach (var perm in validPermissions)
                {
                    if (existingPermissionIds.Contains(perm.DeviceId)) permissionsReplaced++;
                    else permissionsAdded++;
                }
            }
            else if (validPermissions.Count > 0)
            {
                permissionsSkippedRemote = validPermissions.Count;
                permissionsNotice = L.T("Permissões de dispositivos só podem ser restauradas localmente no PC (http://localhost:4787).");
            }

            int privilegedCount = 0;
            int safeButtonCount = 0;
            List<string>? privilegedButtons = null;
            bool canStripPrivileged = false;

            if (!isLocalRequest && validProfiles.Count > 0)
            {
                var (privCount, safeCount, labels) =
                    BackupService.InspectRemoteViolations(validProfiles, FindExistingProfile);
                privilegedCount = privCount;
                safeButtonCount = safeCount;
                if (privCount > 0)
                {
                    canStripPrivileged = true;
                    privilegedButtons = labels.Take(20).ToList();
                }
            }

            var buttons = convertedButtons ?? validProfiles.Sum(p => p.Buttons?.Count ?? 0);

            return new BackupRestorePreviewDto(
                Success: true,
                ProfilesAdded: addedProfiles.Count,
                ProfilesReplaced: replacedProfiles.Count,
                RoutinesAdded: routinesAdded,
                RoutinesReplaced: routinesReplaced,
                PermissionsAdded: permissionsAdded,
                PermissionsReplaced: permissionsReplaced,
                AddedProfileNames: addedProfiles,
                ReplacedProfileNames: replacedProfiles,
                Format: format,
                ConvertedButtons: buttons,
                CanStripPrivileged: canStripPrivileged,
                PrivilegedCount: privilegedCount,
                SafeButtonCount: safeButtonCount,
                PrivilegedButtons: privilegedButtons,
                PermissionsSkippedRemote: permissionsSkippedRemote,
                PermissionsNotice: permissionsNotice);
        }

        public BackupRestorePreviewDto PreviewSnapshot(string snapshotId, bool isLocalRequest)
        {
            var payload = _catalog.ReadSnapshotPayload(snapshotId);
            if (payload == null)
            {
                return new BackupRestorePreviewDto(
                    Success: false,
                    ErrorCode: "SNAPSHOT_NOT_FOUND",
                    ErrorMessage: L.T("Snapshot de backup local não encontrado."));
            }

            return BuildPreview(
                payload.Profiles,
                payload.Routines,
                payload.Permissions,
                isLocalRequest: isLocalRequest,
                format: "local");
        }

        public StagedRestoreResult ApplyRestore(
            IEnumerable<DeckProfile>? incomingProfiles,
            IEnumerable<RoutineDefinitionDto>? incomingRoutines,
            IEnumerable<DevicePermissionDto>? incomingPermissions,
            bool isLocalRequest,
            bool stripPrivileged,
            bool createSafetySnapshot = true,
            string? safetyNote = null,
            bool exactRollback = false)
        {
            lock (_restoreLock)
            {
                var profiles = DeepClone((incomingProfiles ?? Array.Empty<DeckProfile>())
                    .Where(p => p != null && StreamDeckConfigService.IsValidProfileId(p.Id))
                    .ToList());
                var routines = DeepClone((incomingRoutines ?? Array.Empty<RoutineDefinitionDto>())
                    .Where(r => r != null)
                    .ToList());
                var permissions = DeepClone((incomingPermissions ?? Array.Empty<DevicePermissionDto>())
                    .Where(p => p != null && !string.IsNullOrWhiteSpace(p.DeviceId) && !string.IsNullOrWhiteSpace(p.Role))
                    .ToList());

                var skippedActions = new List<SkippedImportItem>();
                int strippedPrivileged = 0;

                if (!isLocalRequest && profiles.Count > 0)
                {
                    var hasViolation = profiles.Any(p =>
                        ActionPolicy.FindRemoteViolation(p, FindExistingProfile(p.Id)) != null);

                    if (hasViolation && !stripPrivileged)
                    {
                        var (privilegedCount, safeButtonCount, privilegedLabels) =
                            BackupService.InspectRemoteViolations(profiles, FindExistingProfile);

                        return new StagedRestoreResult(
                            Success: false,
                            RestoredProfilesCount: 0,
                            RestoredRoutinesCount: 0,
                            RestoredPermissionsCount: 0,
                            CanStripPrivileged: true,
                            PrivilegedCount: privilegedCount,
                            SafeButtonCount: safeButtonCount,
                            PrivilegedButtons: privilegedLabels.Take(20).ToList(),
                            ErrorCode: "PRIVILEGED_ACTIONS_BLOCKED",
                            ErrorMessage: L.T("O backup tem botões que abrem programas, enviam atalhos ou fazem requisições. " +
                                              "Importe pelo configurador no PC (http://localhost:4787)."));
                    }

                    if (hasViolation && stripPrivileged)
                    {
                        strippedPrivileged = BackupService.StripPrivilegedForRemote(
                            profiles, FindExistingProfile, skippedActions);

                        // Defensive guarantee: no privileged action may pass after stripping.
                        foreach (var p in profiles)
                        {
                            if (ActionPolicy.FindRemoteViolation(p, FindExistingProfile(p.Id)) != null)
                            {
                                return new StagedRestoreResult(
                                    Success: false,
                                    RestoredProfilesCount: 0,
                                    RestoredRoutinesCount: 0,
                                    RestoredPermissionsCount: 0,
                                    ErrorCode: "PRIVILEGED_ACTIONS_BLOCKED",
                                    ErrorMessage: L.T("O backup tem botões que abrem programas, enviam atalhos ou fazem requisições. " +
                                                      "Importe pelo configurador no PC (http://localhost:4787)."));
                            }
                        }
                    }
                }

                // Capture live state in memory before any mutation for guaranteed rollback.
                var beforeProfiles = _deckConfig.GetProfiles();
                var beforeRoutines = DeepClone(_routineService.GetCustomRoutines().ToList());
                var beforePermissions = _securityPolicyService.GetDevicePermissions().ToList();

                // Persist pre-restore safety snapshot on disk BEFORE any SaveProfile/SaveCustomRoutine/SetDeviceRole.
                string? safetySnapshotId = null;
                if (createSafetySnapshot)
                {
                    var safetyMeta = _catalog.CreateSnapshot(
                        LocalBackupKind.PreRestore,
                        note: safetyNote ?? "Pre-restore safety snapshot",
                        checkDiskSpace: false);
                    safetySnapshotId = safetyMeta?.Id;
                }

                try
                {
                    int restoredProfiles = 0;
                    foreach (var profile in profiles)
                    {
                        _deckConfig.SaveProfile(profile);
                        restoredProfiles++;
                    }

                    if (exactRollback)
                    {
                        var targetProfileIds = profiles
                            .Select(p => p.Id)
                            .ToHashSet(StringComparer.Ordinal);
                        foreach (var current in _deckConfig.GetProfilesSnapshot().ToList())
                        {
                            if (!targetProfileIds.Contains(current.Id))
                            {
                                _deckConfig.DeleteProfile(current.Id);
                            }
                        }
                    }

                    int restoredRoutines = 0;
                    foreach (var routine in routines)
                    {
                        _routineService.SaveCustomRoutine(routine);
                        restoredRoutines++;
                    }

                    if (exactRollback)
                    {
                        var targetRoutineIds = routines
                            .Select(r => r.Id)
                            .ToHashSet(StringComparer.OrdinalIgnoreCase);
                        foreach (var current in _routineService.GetCustomRoutines().ToList())
                        {
                            if (!targetRoutineIds.Contains(current.Id))
                            {
                                _routineService.DeleteCustomRoutine(current.Id);
                            }
                        }
                    }

                    int restoredPermissions = 0;
                    if (isLocalRequest)
                    {
                        foreach (var perm in permissions)
                        {
                            _securityPolicyService.SetDeviceRole(perm.DeviceId, perm.Role);
                            restoredPermissions++;
                        }

                        if (exactRollback)
                        {
                            var targetPermissionIds = permissions
                                .Select(p => p.DeviceId)
                                .ToHashSet(StringComparer.OrdinalIgnoreCase);
                            foreach (var current in _securityPolicyService.GetDevicePermissions().ToList())
                            {
                                if (!targetPermissionIds.Contains(current.DeviceId))
                                {
                                    _securityPolicyService.RemoveDeviceRole(current.DeviceId);
                                }
                            }
                        }
                    }

                    return new StagedRestoreResult(
                        Success: true,
                        RestoredProfilesCount: restoredProfiles,
                        RestoredRoutinesCount: restoredRoutines,
                        RestoredPermissionsCount: restoredPermissions,
                        SafetySnapshotId: safetySnapshotId,
                        RolledBack: false,
                        StrippedPrivilegedCount: strippedPrivileged,
                        SkippedActions: skippedActions.Count > 0 ? skippedActions : null);
                }
#pragma warning disable CA1031 // Staged restore boundary must catch any write failure to roll back live state atomically
                catch (Exception ex)
                {
                    _logger.LogWarning(
                        ex,
                        "Staged restore failed; rolling back live state to pre-restore snapshot {SafetySnapshotId}",
                        safetySnapshotId ?? "(in-memory)");

                    RollbackToCapturedState(beforeProfiles, beforeRoutines, beforePermissions);

                    return new StagedRestoreResult(
                        Success: false,
                        RestoredProfilesCount: 0,
                        RestoredRoutinesCount: 0,
                        RestoredPermissionsCount: 0,
                        SafetySnapshotId: safetySnapshotId,
                        RolledBack: true,
                        ErrorCode: "RESTORE_FAILED_ROLLED_BACK",
                        ErrorMessage: ex.Message);
                }
#pragma warning restore CA1031
            }
        }

        public StagedRestoreResult RestoreFromSnapshot(
            string snapshotId,
            bool isLocalRequest,
            bool stripPrivileged,
            bool createSafetySnapshot = true)
        {
            var payload = _catalog.ReadSnapshotPayload(snapshotId);
            if (payload == null)
            {
                return new StagedRestoreResult(
                    Success: false,
                    RestoredProfilesCount: 0,
                    RestoredRoutinesCount: 0,
                    RestoredPermissionsCount: 0,
                    ErrorCode: "SNAPSHOT_NOT_FOUND",
                    ErrorMessage: L.T("Snapshot de backup local não encontrado."));
            }

            return ApplyRestore(
                payload.Profiles,
                payload.Routines,
                payload.Permissions,
                isLocalRequest: isLocalRequest,
                stripPrivileged: stripPrivileged,
                createSafetySnapshot: createSafetySnapshot,
                safetyNote: $"Before restoring snapshot {snapshotId}",
                exactRollback: false);
        }

        public StagedRestoreResult RollbackToSnapshot(
            string? snapshotId,
            bool isLocalRequest,
            bool stripPrivileged)
        {
            var targetId = string.IsNullOrWhiteSpace(snapshotId)
                ? _catalog.GetCatalog().LatestSafetySnapshotId
                : snapshotId.Trim();

            if (string.IsNullOrWhiteSpace(targetId))
            {
                return new StagedRestoreResult(
                    Success: false,
                    RestoredProfilesCount: 0,
                    RestoredRoutinesCount: 0,
                    RestoredPermissionsCount: 0,
                    ErrorCode: "SNAPSHOT_NOT_FOUND",
                    ErrorMessage: L.T("Nenhum ponto de segurança disponível para reversão."));
            }

            var payload = _catalog.ReadSnapshotPayload(targetId);
            if (payload == null)
            {
                return new StagedRestoreResult(
                    Success: false,
                    RestoredProfilesCount: 0,
                    RestoredRoutinesCount: 0,
                    RestoredPermissionsCount: 0,
                    ErrorCode: "SNAPSHOT_NOT_FOUND",
                    ErrorMessage: L.T("Snapshot de backup local não encontrado."));
            }

            return ApplyRestore(
                payload.Profiles,
                payload.Routines,
                payload.Permissions,
                isLocalRequest: isLocalRequest,
                stripPrivileged: stripPrivileged,
                createSafetySnapshot: false,
                exactRollback: true);
        }

        private void RollbackToCapturedState(
            List<DeckProfile> beforeProfiles,
            List<RoutineDefinitionDto> beforeRoutines,
            List<DevicePermissionDto> beforePermissions)
        {
            try
            {
                var beforeProfileIds = beforeProfiles
                    .Select(p => p.Id)
                    .ToHashSet(StringComparer.Ordinal);

                foreach (var profile in beforeProfiles)
                {
                    _deckConfig.SaveProfile(profile);
                }

                foreach (var current in _deckConfig.GetProfilesSnapshot().ToList())
                {
                    if (!beforeProfileIds.Contains(current.Id))
                    {
                        _deckConfig.DeleteProfile(current.Id);
                    }
                }
            }
#pragma warning disable CA1031 // Best-effort rollback of profiles must not prevent routine/permission rollback
            catch (Exception ex)
            {
                _logger.LogError(ex, "Error while rolling back deck profiles");
            }
#pragma warning restore CA1031

            try
            {
                var beforeRoutineIds = beforeRoutines
                    .Select(r => r.Id)
                    .ToHashSet(StringComparer.OrdinalIgnoreCase);

                foreach (var routine in beforeRoutines)
                {
                    _routineService.SaveCustomRoutine(routine);
                }

                foreach (var current in _routineService.GetCustomRoutines().ToList())
                {
                    if (!beforeRoutineIds.Contains(current.Id))
                    {
                        _routineService.DeleteCustomRoutine(current.Id);
                    }
                }
            }
#pragma warning disable CA1031 // Best-effort rollback of routines must not prevent permission rollback
            catch (Exception ex)
            {
                _logger.LogError(ex, "Error while rolling back custom routines");
            }
#pragma warning restore CA1031

            try
            {
                var beforePermissionIds = beforePermissions
                    .Select(p => p.DeviceId)
                    .ToHashSet(StringComparer.OrdinalIgnoreCase);

                foreach (var perm in beforePermissions)
                {
                    _securityPolicyService.SetDeviceRole(perm.DeviceId, perm.Role);
                }

                foreach (var current in _securityPolicyService.GetDevicePermissions().ToList())
                {
                    if (!beforePermissionIds.Contains(current.DeviceId))
                    {
                        _securityPolicyService.RemoveDeviceRole(current.DeviceId);
                    }
                }
            }
#pragma warning disable CA1031 // Best-effort rollback of device roles
            catch (Exception ex)
            {
                _logger.LogError(ex, "Error while rolling back device permissions");
            }
#pragma warning restore CA1031
        }

        private DeckProfile? FindExistingProfile(string id) =>
            _deckConfig.TryGetProfile(id, out var existing) ? existing : null;

        private static T DeepClone<T>(T value) =>
            JsonSerializer.Deserialize<T>(JsonSerializer.SerializeToUtf8Bytes(value, CloneJson), CloneJson)!;
    }
}
