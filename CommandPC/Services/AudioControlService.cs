using System;
using System.Collections.Generic;
using System.ComponentModel;
using System.Linq;
using Microsoft.Extensions.Logging;
using NAudio.CoreAudioApi;

namespace Command.Services
{
    public class AudioControlService : IAudioControlService
    {
        private readonly Command.Audio.IAudioDeviceEnumerator _enumerator;
        private readonly ILogger<AudioControlService> _logger;

        public AudioControlService(
            Command.Audio.IAudioDeviceEnumerator enumerator,
            ILogger<AudioControlService> logger)
        {
            _enumerator = enumerator;
            _logger = logger;
        }

        public int MuteByProcessName(string processName, bool mute)
        {
            if (string.IsNullOrEmpty(processName)) return 0;
            int affected = 0;

            // try to find sessions by enumerating audio endpoints and their sessions
            // O device e cada sessão são COM: descartar sempre, senão só saem na finalização
            // do GC e empilham esperas de RPC entre apartamentos.
            foreach (var device in _enumerator.EnumerateAudioEndPoints(NAudio.CoreAudioApi.DataFlow.Render, NAudio.CoreAudioApi.DeviceState.Active))
            {
                using (device)
                {
                    try
                    {
                        foreach (var s in device.Sessions)
                        {
                            using (s)
                            {
                                try
                                {
                                    var pid = (int)s.GetProcessID();
                                    using var p = System.Diagnostics.Process.GetProcessById(pid);
                                    if (string.Equals(p.ProcessName, processName, StringComparison.OrdinalIgnoreCase))
                                    {
                                        s.Mute = mute;
                                        affected++;
                                    }
                                }
                                catch (ArgumentException ex)
                                {
                                    // Processo ja encerrou entre a leitura do PID da sessao e o lookup.
                                    _logger.LogDebug(ex, "Processo de sessao de audio ja encerrado durante {Operation} ({ProcessName})", nameof(MuteByProcessName), processName);
                                }
                                catch (InvalidOperationException ex)
                                {
                                    _logger.LogDebug(ex, "Processo de sessao de audio indisponivel durante {Operation} ({ProcessName})", nameof(MuteByProcessName), processName);
                                }
                                catch (Win32Exception ex)
                                {
                                    _logger.LogDebug(ex, "Sem acesso ao processo de sessao de audio durante {Operation} ({ProcessName})", nameof(MuteByProcessName), processName);
                                }
#pragma warning disable CA1031 // Falha em uma sessao NAudio/COM nao impede processamento das demais sessoes
                                catch (Exception ex)
                                {
                                    _logger.LogWarning(ex, "Falha ao alterar mudo de sessao de audio em {Operation} para {ProcessName}", nameof(MuteByProcessName), processName);
                                }
#pragma warning restore CA1031
                            }
                        }
                    }
#pragma warning disable CA1031 // Falha ao enumerar sessoes em um dispositivo NAudio/COM nao interrompe outros dispositivos
                    catch (Exception ex)
                    {
                        _logger.LogWarning(ex, "Falha ao enumerar sessoes de audio em {Operation} para {ProcessName}", nameof(MuteByProcessName), processName);
                    }
#pragma warning restore CA1031
                }
            }

            return affected;
        }

        public bool ToggleMuteByProcessName(string processName)
        {
            var current = GetMuteStateByProcessName(processName);
            var newState = !(current ?? false);
            MuteByProcessName(processName, newState);
            return newState;
        }

        public bool? GetMuteStateByProcessName(string processName)
        {
            if (string.IsNullOrEmpty(processName)) return null;
            foreach (var device in _enumerator.EnumerateAudioEndPoints(NAudio.CoreAudioApi.DataFlow.Render, NAudio.CoreAudioApi.DeviceState.Active))
            {
                using (device)
                {
                    try
                    {
                        foreach (var s in device.Sessions)
                        {
                            using (s)
                            {
                                try
                                {
                                    var pid = (int)s.GetProcessID();
                                    using var p = System.Diagnostics.Process.GetProcessById(pid);
                                    if (string.Equals(p.ProcessName, processName, StringComparison.OrdinalIgnoreCase))
                                    {
                                        return s.Mute;
                                    }
                                }
                                catch (ArgumentException ex)
                                {
                                    // Processo ja encerrou entre a leitura do PID da sessao e o lookup.
                                    _logger.LogDebug(ex, "Processo de sessao de audio ja encerrado durante {Operation} ({ProcessName})", nameof(GetMuteStateByProcessName), processName);
                                }
                                catch (InvalidOperationException ex)
                                {
                                    _logger.LogDebug(ex, "Processo de sessao de audio indisponivel durante {Operation} ({ProcessName})", nameof(GetMuteStateByProcessName), processName);
                                }
                                catch (Win32Exception ex)
                                {
                                    _logger.LogDebug(ex, "Sem acesso ao processo de sessao de audio durante {Operation} ({ProcessName})", nameof(GetMuteStateByProcessName), processName);
                                }
#pragma warning disable CA1031 // Falha em uma sessao NAudio/COM nao impede leitura das demais sessoes
                                catch (Exception ex)
                                {
                                    _logger.LogWarning(ex, "Falha ao consultar mudo de sessao de audio em {Operation} para {ProcessName}", nameof(GetMuteStateByProcessName), processName);
                                }
#pragma warning restore CA1031
                            }
                        }
                    }
#pragma warning disable CA1031 // Falha ao enumerar sessoes em um dispositivo NAudio/COM nao interrompe outros dispositivos
                    catch (Exception ex)
                    {
                        _logger.LogWarning(ex, "Falha ao enumerar sessoes de audio em {Operation} para {ProcessName}", nameof(GetMuteStateByProcessName), processName);
                    }
#pragma warning restore CA1031
                }
            }
            return null;
        }

        public double? GetVolumeByProcessName(string processName)
        {
            if (string.IsNullOrEmpty(processName)) return null;
            foreach (var device in _enumerator.EnumerateAudioEndPoints(DataFlow.Render, DeviceState.Active))
            {
                using (device)
                {
                    try
                    {
                        foreach (var s in device.Sessions)
                        {
                            using (s)
                            {
                                try
                                {
                                    var pid = (int)s.GetProcessID();
                                    using var p = System.Diagnostics.Process.GetProcessById(pid);
                                    if (string.Equals(p.ProcessName, processName, StringComparison.OrdinalIgnoreCase))
                                    {
                                        return Math.Round(Math.Clamp(s.Volume, 0f, 1f) * 100.0, 1);
                                    }
                                }
                                catch (ArgumentException ex)
                                {
                                    _logger.LogDebug(ex, "Processo de sessao de audio ja encerrado durante {Operation} ({ProcessName})", nameof(GetVolumeByProcessName), processName);
                                }
                                catch (InvalidOperationException ex)
                                {
                                    _logger.LogDebug(ex, "Processo de sessao de audio indisponivel durante {Operation} ({ProcessName})", nameof(GetVolumeByProcessName), processName);
                                }
                                catch (Win32Exception ex)
                                {
                                    _logger.LogDebug(ex, "Sem acesso ao processo de sessao de audio durante {Operation} ({ProcessName})", nameof(GetVolumeByProcessName), processName);
                                }
#pragma warning disable CA1031 // Falha em uma sessao NAudio/COM nao impede leitura das demais sessoes
                                catch (Exception ex)
                                {
                                    _logger.LogWarning(ex, "Falha ao consultar volume de sessao de audio em {Operation} para {ProcessName}", nameof(GetVolumeByProcessName), processName);
                                }
#pragma warning restore CA1031
                            }
                        }
                    }
#pragma warning disable CA1031 // Falha ao enumerar sessoes em um dispositivo NAudio/COM nao interrompe outros dispositivos
                    catch (Exception ex)
                    {
                        _logger.LogWarning(ex, "Falha ao enumerar sessoes de audio em {Operation} para {ProcessName}", nameof(GetVolumeByProcessName), processName);
                    }
#pragma warning restore CA1031
                }
            }

            return null;
        }

        public int SetVolumeByProcessName(string processName, double volumePercent)
        {
            if (string.IsNullOrEmpty(processName) || !double.IsFinite(volumePercent)) return 0;
            var scalar = (float)(Math.Clamp(volumePercent, 0.0, 100.0) / 100.0);
            int affected = 0;

            foreach (var device in _enumerator.EnumerateAudioEndPoints(DataFlow.Render, DeviceState.Active))
            {
                using (device)
                {
                    try
                    {
                        foreach (var s in device.Sessions)
                        {
                            using (s)
                            {
                                try
                                {
                                    var pid = (int)s.GetProcessID();
                                    using var p = System.Diagnostics.Process.GetProcessById(pid);
                                    if (string.Equals(p.ProcessName, processName, StringComparison.OrdinalIgnoreCase))
                                    {
                                        s.Volume = scalar;
                                        if (scalar > 0f && s.Mute)
                                        {
                                            s.Mute = false;
                                        }
                                        affected++;
                                    }
                                }
                                catch (ArgumentException ex)
                                {
                                    _logger.LogDebug(ex, "Processo de sessao de audio ja encerrado durante {Operation} ({ProcessName})", nameof(SetVolumeByProcessName), processName);
                                }
                                catch (InvalidOperationException ex)
                                {
                                    _logger.LogDebug(ex, "Processo de sessao de audio indisponivel durante {Operation} ({ProcessName})", nameof(SetVolumeByProcessName), processName);
                                }
                                catch (Win32Exception ex)
                                {
                                    _logger.LogDebug(ex, "Sem acesso ao processo de sessao de audio durante {Operation} ({ProcessName})", nameof(SetVolumeByProcessName), processName);
                                }
#pragma warning disable CA1031 // Falha em uma sessao NAudio/COM nao impede processamento das demais sessoes
                                catch (Exception ex)
                                {
                                    _logger.LogWarning(ex, "Falha ao alterar volume de sessao de audio em {Operation} para {ProcessName}", nameof(SetVolumeByProcessName), processName);
                                }
#pragma warning restore CA1031
                            }
                        }
                    }
#pragma warning disable CA1031 // Falha ao enumerar sessoes em um dispositivo NAudio/COM nao interrompe outros dispositivos
                    catch (Exception ex)
                    {
                        _logger.LogWarning(ex, "Falha ao enumerar sessoes de audio em {Operation} para {ProcessName}", nameof(SetVolumeByProcessName), processName);
                    }
#pragma warning restore CA1031
                }
            }

            return affected;
        }

        public IReadOnlyList<string> GetActiveAudioProcessNames()
        {
            var names = new SortedSet<string>(StringComparer.OrdinalIgnoreCase);

            foreach (var device in _enumerator.EnumerateAudioEndPoints(DataFlow.Render, DeviceState.Active))
            {
                using (device)
                {
                    try
                    {
                        foreach (var s in device.Sessions)
                        {
                            using (s)
                            {
                                if (s.IsSystemSoundsSession) continue;
                                try
                                {
                                    var pid = (int)s.GetProcessID();
                                    if (pid <= 0) continue;
                                    using var p = System.Diagnostics.Process.GetProcessById(pid);
                                    if (!string.IsNullOrWhiteSpace(p.ProcessName))
                                    {
                                        names.Add(p.ProcessName);
                                    }
                                }
                                catch (ArgumentException ex)
                                {
                                    _logger.LogDebug(ex, "Processo de sessao de audio ja encerrado durante {Operation}", nameof(GetActiveAudioProcessNames));
                                }
                                catch (InvalidOperationException ex)
                                {
                                    _logger.LogDebug(ex, "Processo de sessao de audio indisponivel durante {Operation}", nameof(GetActiveAudioProcessNames));
                                }
                                catch (Win32Exception ex)
                                {
                                    _logger.LogDebug(ex, "Sem acesso ao processo de sessao de audio durante {Operation}", nameof(GetActiveAudioProcessNames));
                                }
#pragma warning disable CA1031 // Falha em uma sessao NAudio/COM nao impede enumeracao das demais sessoes
                                catch (Exception ex)
                                {
                                    _logger.LogWarning(ex, "Falha ao listar sessao de audio em {Operation}", nameof(GetActiveAudioProcessNames));
                                }
#pragma warning restore CA1031
                            }
                        }
                    }
#pragma warning disable CA1031 // Falha ao enumerar sessoes em um dispositivo NAudio/COM nao interrompe outros dispositivos
                    catch (Exception ex)
                    {
                        _logger.LogWarning(ex, "Falha ao enumerar sessoes de audio em {Operation}", nameof(GetActiveAudioProcessNames));
                    }
#pragma warning restore CA1031
                }
            }

            return names.ToList();
        }
    }
}
