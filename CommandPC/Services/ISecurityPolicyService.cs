using System;
using System.Collections.Generic;
using Command.Models;

namespace Command.Services
{
    public interface ISecurityPolicyService
    {
        bool ScriptsEnabled => false;
        event Action<bool>? ScriptsEnabledChanged
        {
            add { }
            remove { }
        }
        void SetScriptsEnabled(bool enabled, string? actor = null) { }
        IReadOnlyList<DevicePermissionDto> GetDevicePermissions();
        DevicePermissionDto SetDeviceRole(string deviceId, string role);
        bool RemoveDeviceRole(string deviceId) => false;
        bool CanExecuteMutation(string? deviceId, string actionType, out string? denialReason);
        void RecordAudit(string deviceId, string actionType, bool allowed, string reason) { }
        IReadOnlyList<SecurityAuditEntryDto> GetAuditLog(int limit = 100);
    }
}
