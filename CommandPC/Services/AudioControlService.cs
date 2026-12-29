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

            TraverseProcessSessions(
                nameof(MuteByProcessName),
                processName,
                s =>
                {
                    s.Mute = mute;
                    affected++;
                    return true;
                });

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
            bool? muteState = null;

            TraverseProcessSessions(
                nameof(GetMuteStateByProcessName),
                processName,
                s =>
                {
                    muteState = s.Mute;
                    return false;
                });

            return muteState;
        }

        public double? GetVolumeByProcessName(string processName)
        {
            if (string.IsNullOrEmpty(processName)) return null;
            double? volume = null;

            TraverseProcessSessions(
                nameof(GetVolumeByProcessName),
                processName,
                s =>
                {
                    volume = Math.Round(Math.Clamp(s.Volume, 0f, 1f) * 100.0, 1);
                    return false;
                });

            return volume;
        }

        public int SetVolumeByProcessName(string processName, double volumePercent)
        {
            if (string.IsNullOrEmpty(processName) || !double.IsFinite(volumePercent)) return 0;
            var scalar = (float)(Math.Clamp(volumePercent, 0.0, 100.0) / 100.0);
            int affected = 0;

            TraverseProcessSessions(
                nameof(SetVolumeByProcessName),
                processName,
                s =>
                {
                    s.Volume = scalar;
                    if (scalar > 0f && s.Mute)
                    {
                        s.Mute = false;
                    }
                    affected++;
                    return true;
                });

            return affected;
        }

        public IReadOnlyList<string> GetActiveAudioProcessNames()
        {
            var names = new SortedSet<string>(StringComparer.OrdinalIgnoreCase);

            TraverseRenderSessions(
                nameof(GetActiveAudioProcessNames),
                targetProcessName: null,
                skipSystemSounds: true,
                skipNonPositivePid: true,
                (s, p) =>
                {
                    if (!string.IsNullOrWhiteSpace(p.ProcessName))
                    {
                        names.Add(p.ProcessName);
                    }
                    return true;
                });

            return names.ToList();
        }

        private void TraverseProcessSessions(
            string operation,
            string processName,
            Func<Command.Audio.IAudioSession, bool> onMatch)
        {
            TraverseRenderSessions(
                operation,
                targetProcessName: processName,
                skipSystemSounds: false,
                skipNonPositivePid: false,
                (session, process) =>
                {
                    if (!string.Equals(process.ProcessName, processName, StringComparison.OrdinalIgnoreCase))
                    {
                        return true;
                    }

                    return onMatch(session);
                });
        }

        private void TraverseRenderSessions(
            string operation,
            string? targetProcessName,
            bool skipSystemSounds,
            bool skipNonPositivePid,
            Func<Command.Audio.IAudioSession, System.Diagnostics.Process, bool> onSession)
        {
            // O device e cada sessão são COM: descartar sempre, senão só saem na finalização
            // do GC e empilham esperas de RPC entre apartamentos.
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
                                if (skipSystemSounds && s.IsSystemSoundsSession) continue;
                                try
                                {
                                    var pid = (int)s.GetProcessID();
                                    if (skipNonPositivePid && pid <= 0) continue;
                                    using var p = System.Diagnostics.Process.GetProcessById(pid);
                                    if (!onSession(s, p))
                                    {
                                        return;
                                    }
                                }
                                catch (ArgumentException ex)
                                {
                                    // Processo ja encerrou entre a leitura do PID da sessao e o lookup.
                                    if (targetProcessName != null)
                                    {
                                        _logger.LogDebug(ex, "Processo de sessao de audio ja encerrado durante {Operation} ({ProcessName})", operation, targetProcessName);
                                    }
                                    else
                                    {
                                        _logger.LogDebug(ex, "Processo de sessao de audio ja encerrado durante {Operation}", operation);
                                    }
                                }
                                catch (InvalidOperationException ex)
                                {
                                    if (targetProcessName != null)
                                    {
                                        _logger.LogDebug(ex, "Processo de sessao de audio indisponivel durante {Operation} ({ProcessName})", operation, targetProcessName);
                                    }
                                    else
                                    {
                                        _logger.LogDebug(ex, "Processo de sessao de audio indisponivel durante {Operation}", operation);
                                    }
                                }
                                catch (Win32Exception ex)
                                {
                                    if (targetProcessName != null)
                                    {
                                        _logger.LogDebug(ex, "Sem acesso ao processo de sessao de audio durante {Operation} ({ProcessName})", operation, targetProcessName);
                                    }
                                    else
                                    {
                                        _logger.LogDebug(ex, "Sem acesso ao processo de sessao de audio durante {Operation}", operation);
                                    }
                                }
#pragma warning disable CA1031 // Falha em uma sessao NAudio/COM nao impede processamento das demais sessoes
                                catch (Exception ex)
                                {
                                    if (targetProcessName != null)
                                    {
                                        _logger.LogWarning(ex, "Falha ao processar sessao de audio em {Operation} para {ProcessName}", operation, targetProcessName);
                                    }
                                    else
                                    {
                                        _logger.LogWarning(ex, "Falha ao processar sessao de audio em {Operation}", operation);
                                    }
                                }
#pragma warning restore CA1031
                            }
                        }
                    }
#pragma warning disable CA1031 // Falha ao enumerar sessoes em um dispositivo NAudio/COM nao interrompe outros dispositivos
                    catch (Exception ex)
                    {
                        if (targetProcessName != null)
                        {
                            _logger.LogWarning(ex, "Falha ao enumerar sessoes de audio em {Operation} para {ProcessName}", operation, targetProcessName);
                        }
                        else
                        {
                            _logger.LogWarning(ex, "Falha ao enumerar sessoes de audio em {Operation}", operation);
                        }
                    }
#pragma warning restore CA1031
                }
            }
        }
    }
}
