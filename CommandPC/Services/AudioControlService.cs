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
    }
}
