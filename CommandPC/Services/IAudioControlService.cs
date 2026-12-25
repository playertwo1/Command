namespace Command.Services
{
    public interface IAudioControlService
    {
        /// <summary>
        /// Mute the audio sessions belonging to processes with the given process name (without .exe), returns number of sessions affected.
        /// </summary>
        int MuteByProcessName(string processName, bool mute);

        /// <summary>
        /// Toggle mute state for processes with given name. Returns new mute state (true if muted).
        /// </summary>
        bool ToggleMuteByProcessName(string processName);

        /// <summary>
        /// Get mute state for first matching process session, or null if none.
        /// </summary>
        bool? GetMuteStateByProcessName(string processName);

        /// <summary>
        /// Get volume percentage (0-100) for first matching process session, or null if none.
        /// </summary>
        double? GetVolumeByProcessName(string processName);

        /// <summary>
        /// Set volume percentage (0-100, clamped) on all audio sessions belonging to the process.
        /// Returns number of sessions affected.
        /// </summary>
        int SetVolumeByProcessName(string processName, double volumePercent);

        /// <summary>
        /// Returns distinct active render audio session process names (without .exe), sorted alphabetically.
        /// </summary>
        System.Collections.Generic.IReadOnlyList<string> GetActiveAudioProcessNames();
    }
}
