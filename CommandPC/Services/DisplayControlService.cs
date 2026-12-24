using System;
using System.Collections.Generic;
using System.Linq;
using System.Threading.Tasks;
using Command.Hubs;
using Command.Models;
using Microsoft.AspNetCore.SignalR;
using Microsoft.Extensions.Logging;

namespace Command.Services
{
    public interface IDisplayControlService
    {
        bool AllowNativeExecution { get; set; }
        DisplayStateDto GetState(bool canModify = true);
        Task<DisplayControlResultDto> SetBrightnessAsync(SetDisplayBrightnessRequest? request, string? deviceId = null);
        Task<DisplayControlResultDto> SetDisplayModeAsync(SetDisplayModeRequest? request, string? deviceId = null);
    }

    public sealed class DisplayControlService : IDisplayControlService, IDisposable
    {
        public const string StateEvent = "ReceiveDisplayState";

        private readonly IDisplayControlAdapter? _adapter;
        private WindowsDisplayControlAdapter? _ownedNativeAdapter;
        private readonly IJobHistoryService? _jobHistory;
        private readonly IDesktopCaptureProvider? _captureProvider;
        private readonly IHubContext<DeckHub>? _hubContext;
        private readonly ILogger<DisplayControlService>? _logger;
        private readonly object _syncLock = new();

        private readonly List<DisplayMonitorStateDto> _simulatedDisplays = new()
        {
            new DisplayMonitorStateDto
            {
                MonitorId = "wmi:internal-0",
                FriendlyName = "Tela integrada (simulada)",
                IsPrimary = true,
                IsInternal = true,
                ControlMethod = DisplayControlMethods.Wmi,
                SupportsBrightness = true,
                Brightness = 75
            },
            new DisplayMonitorStateDto
            {
                MonitorId = "ddcci:DISPLAY2",
                FriendlyName = "Monitor externo (simulado)",
                IsPrimary = false,
                IsInternal = false,
                ControlMethod = DisplayControlMethods.Ddcci,
                SupportsBrightness = true,
                Brightness = 60
            }
        };
        private string _simulatedMode = DisplayProjectionModes.Extend;

        /// <summary>
        /// Quando falso (padrão em dev/testes), operações de brilho e topologia são simuladas
        /// de forma segura sem tocar em hardware real.
        /// </summary>
        public bool AllowNativeExecution { get; set; } = false;

        public DisplayControlService(
            IDisplayControlAdapter? adapter = null,
            IJobHistoryService? jobHistory = null,
            IDesktopCaptureProvider? captureProvider = null,
            IHubContext<DeckHub>? hubContext = null,
            ILogger<DisplayControlService>? logger = null)
        {
            _adapter = adapter;
            _jobHistory = jobHistory;
            _captureProvider = captureProvider;
            _hubContext = hubContext;
            _logger = logger;
        }

        public DisplayStateDto GetState(bool canModify = true)
        {
            lock (_syncLock)
            {
                return BuildStateLocked(canModify);
            }
        }

        public async Task<DisplayControlResultDto> SetBrightnessAsync(SetDisplayBrightnessRequest? request, string? deviceId = null)
        {
            var now = DateTime.UtcNow;
            if (request == null)
            {
                return new DisplayControlResultDto
                {
                    Success = false,
                    Status = "failed",
                    ErrorCode = "INVALID_REQUEST",
                    ErrorMessage = "Corpo da requisição de brilho é obrigatório.",
                    TimestampUtc = now
                };
            }

            if (request.Brightness < 0 || request.Brightness > 100)
            {
                return new DisplayControlResultDto
                {
                    Success = false,
                    Status = "failed",
                    ErrorCode = "INVALID_BRIGHTNESS",
                    ErrorMessage = "O brilho deve estar entre 0 e 100.",
                    TimestampUtc = now
                };
            }

            string targetId = string.IsNullOrWhiteSpace(request.MonitorId)
                ? string.Empty
                : request.MonitorId.Trim();

            if (string.IsNullOrEmpty(targetId))
            {
                return new DisplayControlResultDto
                {
                    Success = false,
                    Status = "failed",
                    ErrorCode = "UNKNOWN_MONITOR",
                    ErrorMessage = "Monitor inválido ou não informado.",
                    TimestampUtc = now
                };
            }

            DisplayControlResultDto result;
            lock (_syncLock)
            {
                var adapter = ResolveAdapter();
                if (adapter != null)
                {
                    result = ExecuteNativeBrightnessLocked(adapter, targetId, request.Brightness, now);
                }
                else
                {
                    result = ExecuteSimulatedBrightnessLocked(targetId, request.Brightness, now);
                }
            }

            if (result.Success && result.DisplayState != null)
            {
                await BroadcastStateAsync(result.DisplayState).ConfigureAwait(false);
            }

            return result;
        }

        public async Task<DisplayControlResultDto> SetDisplayModeAsync(SetDisplayModeRequest? request, string? deviceId = null)
        {
            var now = DateTime.UtcNow;
            if (request == null || !DisplayProjectionModes.TryNormalize(request.Mode, out var normalizedMode))
            {
                return new DisplayControlResultDto
                {
                    Success = false,
                    Status = "failed",
                    ErrorCode = "INVALID_DISPLAY_MODE",
                    ErrorMessage = "Modo de projeção inválido. Use: internal, clone, extend ou external.",
                    TimestampUtc = now
                };
            }

            string reqId = string.IsNullOrWhiteSpace(request.RequestId)
                ? Guid.NewGuid().ToString("N")
                : request.RequestId.Trim();
            CommandJob? job = null;

            if (_jobHistory != null)
            {
                try
                {
                    job = _jobHistory.GetOrCreateJob(reqId, "display.set_mode", normalizedMode, deviceId, out _);
                }
#pragma warning disable CA1031 // Job history failure must not block display topology switch
                catch (Exception ex)
                {
                    _logger?.LogWarning(ex, "DisplayControl: falha ao criar job de histórico para modo {Mode}", normalizedMode);
                }
#pragma warning restore CA1031
            }

            DisplayControlResultDto result;
            lock (_syncLock)
            {
                var adapter = ResolveAdapter();
                if (adapter != null)
                {
                    if (!adapter.HasValidInteractiveSession())
                    {
                        result = new DisplayControlResultDto
                        {
                            Success = false,
                            Status = "failed",
                            JobId = job?.Id,
                            ErrorCode = "NO_INTERACTIVE_SESSION",
                            ErrorMessage = "Nenhuma sessão interativa válida disponível para alterar o modo de projeção.",
                            TimestampUtc = DateTime.UtcNow
                        };
                    }
                    else if (!adapter.TrySetProjectionMode(normalizedMode, out var err))
                    {
                        result = new DisplayControlResultDto
                        {
                            Success = false,
                            Status = "failed",
                            JobId = job?.Id,
                            ErrorCode = "DISPLAY_MODE_FAILED",
                            ErrorMessage = err ?? "Falha ao alterar o modo de projeção.",
                            TimestampUtc = DateTime.UtcNow
                        };
                    }
                    else
                    {
                        _captureProvider?.InvalidateDisplayCache();
                        result = new DisplayControlResultDto
                        {
                            Success = true,
                            Status = "executed",
                            JobId = job?.Id,
                            DisplayState = BuildStateLocked(canModify: true),
                            TimestampUtc = DateTime.UtcNow
                        };
                    }
                }
                else
                {
                    _simulatedMode = normalizedMode;
                    _captureProvider?.InvalidateDisplayCache();
                    result = new DisplayControlResultDto
                    {
                        Success = true,
                        Status = "simulated",
                        JobId = job?.Id,
                        DisplayState = BuildStateLocked(canModify: true),
                        TimestampUtc = DateTime.UtcNow
                    };
                }
            }

            if (job != null)
            {
                TryUpdateJob(job.Id, result.Success ? "succeeded" : "failed", result.ErrorMessage ?? result.ErrorCode);
            }

            if (result.Success && result.DisplayState != null)
            {
                await BroadcastStateAsync(result.DisplayState).ConfigureAwait(false);
            }

            return result;
        }

        private IDisplayControlAdapter? ResolveAdapter()
        {
            if (_adapter != null)
            {
                return _adapter;
            }

            if (AllowNativeExecution && OperatingSystem.IsWindows())
            {
                return _ownedNativeAdapter ??= new WindowsDisplayControlAdapter();
            }

            return null;
        }

        public void Dispose()
        {
            _ownedNativeAdapter?.Dispose();
            _ownedNativeAdapter = null;
        }

        private DisplayStateDto BuildStateLocked(bool canModify)
        {
            var now = DateTime.UtcNow;
            var adapter = ResolveAdapter();
            if (adapter == null)
            {
                return new DisplayStateDto
                {
                    Displays = _simulatedDisplays.Select(CloneDisplay).ToList(),
                    ProjectionMode = _simulatedMode,
                    SupportedModes = DisplayProjectionModes.AllowedModes,
                    CanModify = canModify,
                    State = "ready",
                    TimestampUtc = now
                };
            }

            if (!adapter.HasValidInteractiveSession())
            {
                return new DisplayStateDto
                {
                    Displays = Array.Empty<DisplayMonitorStateDto>(),
                    ProjectionMode = DisplayProjectionModes.Unknown,
                    SupportedModes = DisplayProjectionModes.AllowedModes,
                    CanModify = false,
                    State = "no_interactive_session",
                    ErrorCode = "NO_INTERACTIVE_SESSION",
                    ErrorMessage = "Nenhuma sessão interativa ativa disponível no PC.",
                    TimestampUtc = now
                };
            }

            var displays = adapter.GetDisplays();
            var mode = adapter.GetProjectionMode();

            return new DisplayStateDto
            {
                Displays = displays,
                ProjectionMode = string.IsNullOrWhiteSpace(mode) ? DisplayProjectionModes.Unknown : mode,
                SupportedModes = DisplayProjectionModes.AllowedModes,
                CanModify = canModify,
                State = "ready",
                TimestampUtc = now
            };
        }

        private DisplayControlResultDto ExecuteNativeBrightnessLocked(
            IDisplayControlAdapter adapter,
            string targetId,
            int brightness,
            DateTime now)
        {
            if (!adapter.HasValidInteractiveSession())
            {
                return new DisplayControlResultDto
                {
                    Success = false,
                    Status = "failed",
                    ErrorCode = "NO_INTERACTIVE_SESSION",
                    ErrorMessage = "Nenhuma sessão interativa válida disponível para ajustar o brilho.",
                    TimestampUtc = now
                };
            }

            var currentDisplays = adapter.GetDisplays();
            if (string.Equals(targetId, "all", StringComparison.OrdinalIgnoreCase))
            {
                var controllable = currentDisplays.Where(d => d.SupportsBrightness).ToList();
                if (controllable.Count == 0)
                {
                    return new DisplayControlResultDto
                    {
                        Success = false,
                        Status = "failed",
                        ErrorCode = "BRIGHTNESS_UNSUPPORTED",
                        ErrorMessage = "Nenhum monitor conectado suporta ajuste de brilho por WMI ou DDC/CI.",
                        TimestampUtc = now
                    };
                }

                string? lastError = null;
                int updatedCount = 0;
                foreach (var display in controllable)
                {
                    if (adapter.TrySetBrightness(display.MonitorId, brightness, out _, out var err))
                    {
                        updatedCount++;
                    }
                    else
                    {
                        lastError = err;
                    }
                }

                if (updatedCount == 0)
                {
                    return new DisplayControlResultDto
                    {
                        Success = false,
                        Status = "failed",
                        ErrorCode = "BRIGHTNESS_FAILED",
                        ErrorMessage = lastError ?? "Falha ao ajustar o brilho dos monitores.",
                        TimestampUtc = now
                    };
                }

                return new DisplayControlResultDto
                {
                    Success = true,
                    Status = "executed",
                    DisplayState = BuildStateLocked(canModify: true),
                    TimestampUtc = DateTime.UtcNow
                };
            }

            var matched = currentDisplays.FirstOrDefault(
                d => string.Equals(d.MonitorId, targetId, StringComparison.OrdinalIgnoreCase));

            if (matched == null)
            {
                return new DisplayControlResultDto
                {
                    Success = false,
                    Status = "failed",
                    ErrorCode = "UNKNOWN_MONITOR",
                    ErrorMessage = $"Monitor '{targetId}' não encontrado.",
                    TimestampUtc = now
                };
            }

            if (!matched.SupportsBrightness)
            {
                return new DisplayControlResultDto
                {
                    Success = false,
                    Status = "failed",
                    ErrorCode = "BRIGHTNESS_UNSUPPORTED",
                    ErrorMessage = matched.UnsupportedReason ?? "Este monitor não suporta ajuste de brilho.",
                    TimestampUtc = now
                };
            }

            if (!adapter.TrySetBrightness(matched.MonitorId, brightness, out _, out var setError))
            {
                return new DisplayControlResultDto
                {
                    Success = false,
                    Status = "failed",
                    ErrorCode = "BRIGHTNESS_FAILED",
                    ErrorMessage = setError ?? "Falha ao ajustar o brilho do monitor.",
                    TimestampUtc = now
                };
            }

            return new DisplayControlResultDto
            {
                Success = true,
                Status = "executed",
                DisplayState = BuildStateLocked(canModify: true),
                TimestampUtc = DateTime.UtcNow
            };
        }

        private DisplayControlResultDto ExecuteSimulatedBrightnessLocked(string targetId, int brightness, DateTime now)
        {
            if (string.Equals(targetId, "all", StringComparison.OrdinalIgnoreCase))
            {
                var controllable = _simulatedDisplays.Where(d => d.SupportsBrightness).ToList();
                if (controllable.Count == 0)
                {
                    return new DisplayControlResultDto
                    {
                        Success = false,
                        Status = "failed",
                        ErrorCode = "BRIGHTNESS_UNSUPPORTED",
                        ErrorMessage = "Nenhum monitor suporta ajuste de brilho.",
                        TimestampUtc = now
                    };
                }

                foreach (var display in controllable)
                {
                    display.Brightness = brightness;
                }

                return new DisplayControlResultDto
                {
                    Success = true,
                    Status = "simulated",
                    DisplayState = BuildStateLocked(canModify: true),
                    TimestampUtc = DateTime.UtcNow
                };
            }

            var matched = _simulatedDisplays.FirstOrDefault(
                d => string.Equals(d.MonitorId, targetId, StringComparison.OrdinalIgnoreCase));

            if (matched == null)
            {
                return new DisplayControlResultDto
                {
                    Success = false,
                    Status = "failed",
                    ErrorCode = "UNKNOWN_MONITOR",
                    ErrorMessage = $"Monitor '{targetId}' não encontrado.",
                    TimestampUtc = now
                };
            }

            if (!matched.SupportsBrightness)
            {
                return new DisplayControlResultDto
                {
                    Success = false,
                    Status = "failed",
                    ErrorCode = "BRIGHTNESS_UNSUPPORTED",
                    ErrorMessage = matched.UnsupportedReason ?? "Este monitor não suporta ajuste de brilho.",
                    TimestampUtc = now
                };
            }

            matched.Brightness = brightness;
            return new DisplayControlResultDto
            {
                Success = true,
                Status = "simulated",
                DisplayState = BuildStateLocked(canModify: true),
                TimestampUtc = DateTime.UtcNow
            };
        }

        private async Task BroadcastStateAsync(DisplayStateDto state)
        {
            if (_hubContext == null)
            {
                return;
            }

            try
            {
                await _hubContext.Clients.All.SendAsync(StateEvent, state).ConfigureAwait(false);
            }
#pragma warning disable CA1031 // Best-effort SignalR display state broadcast
            catch (Exception ex)
            {
                _logger?.LogDebug(ex, "DisplayControl: falha ao transmitir estado via SignalR");
            }
#pragma warning restore CA1031
        }

        private void TryUpdateJob(string jobId, string status, string? errorMessage = null)
        {
            try
            {
                _jobHistory?.UpdateJob(jobId, status, errorMessage);
            }
#pragma warning disable CA1031 // Job history update failure must not alter operation result
            catch (Exception ex)
            {
                _logger?.LogWarning(ex, "DisplayControl: falha ao atualizar job {JobId} para {Status}", jobId, status);
            }
#pragma warning restore CA1031
        }

        private static DisplayMonitorStateDto CloneDisplay(DisplayMonitorStateDto source) => new()
        {
            MonitorId = source.MonitorId,
            FriendlyName = source.FriendlyName,
            IsPrimary = source.IsPrimary,
            IsInternal = source.IsInternal,
            ControlMethod = source.ControlMethod,
            SupportsBrightness = source.SupportsBrightness,
            Brightness = source.Brightness,
            UnsupportedReason = source.UnsupportedReason
        };
    }
}
