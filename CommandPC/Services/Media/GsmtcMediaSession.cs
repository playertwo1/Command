using System;
using System.Runtime.InteropServices;
using System.Threading.Tasks;
using Windows.Media.Control;

namespace Command.Services
{
    /// <summary>Adaptador do GSMTC para <see cref="IMediaSession"/>.</summary>
    internal sealed class GsmtcMediaSession : IMediaSession
    {
        internal const int RPC_E_WRONG_THREAD = unchecked((int)0x8001010E);

        private readonly GlobalSystemMediaTransportControlsSession _s;
        public GsmtcMediaSession(GlobalSystemMediaTransportControlsSession s) => _s = s;

        public GlobalSystemMediaTransportControlsSession Raw => _s;
        public string Id => _s.SourceAppUserModelId;
        public bool IsPlaying => CheckIsPlaying(_s);

        public double DurationSeconds
        {
            get
            {
                try
                {
                    var endTime = _s.GetTimelineProperties().EndTime.TotalSeconds;
                    return double.IsFinite(endTime) && endTime > 0 ? endTime : 0.0;
                }
                catch (COMException ex) when (ex.HResult == RPC_E_WRONG_THREAD) { throw; }
#pragma warning disable CA1031 // Timeline do SMTC indisponível devolve 0 em vez de derrubar a leitura
                catch
                {
                    return 0.0;
                }
#pragma warning restore CA1031
            }
        }

        public Task<bool> SendAsync(string command) => command switch
        {
            MediaCommands.Play => _s.TryPlayAsync().AsTask(),
            MediaCommands.Pause => _s.TryPauseAsync().AsTask(),
            MediaCommands.Toggle => _s.TryTogglePlayPauseAsync().AsTask(),
            MediaCommands.Next => _s.TrySkipNextAsync().AsTask(),
            MediaCommands.Previous => _s.TrySkipPreviousAsync().AsTask(),
            MediaCommands.Stop => _s.TryStopAsync().AsTask(),
            _ => Task.FromResult(false)
        };

        public Task<bool> SeekAsync(double positionSeconds)
        {
            var clamped = Math.Max(0.0, positionSeconds);
            var duration = DurationSeconds;
            if (duration > 0)
                clamped = Math.Min(clamped, duration);
            return _s.TryChangePlaybackPositionAsync(TimeSpan.FromSeconds(clamped).Ticks).AsTask();
        }

        public double PositionSeconds
        {
            get
            {
                try
                {
                    var pos = _s.GetTimelineProperties().Position.TotalSeconds;
                    return double.IsFinite(pos) && pos > 0 ? pos : 0.0;
                }
                catch (COMException ex) when (ex.HResult == RPC_E_WRONG_THREAD) { throw; }
#pragma warning disable CA1031 // Timeline do SMTC indisponível devolve 0
                catch
                {
                    return 0.0;
                }
#pragma warning restore CA1031
            }
        }

        public bool? IsShuffleActive
        {
            get
            {
                try
                {
                    return _s.GetPlaybackInfo().IsShuffleActive;
                }
                catch (COMException ex) when (ex.HResult == RPC_E_WRONG_THREAD) { throw; }
#pragma warning disable CA1031 // PlaybackInfo indisponível devolve null
                catch
                {
                    return null;
                }
#pragma warning restore CA1031
            }
        }

        public string? RepeatMode
        {
            get
            {
                try
                {
                    return _s.GetPlaybackInfo().AutoRepeatMode?.ToString();
                }
                catch (COMException ex) when (ex.HResult == RPC_E_WRONG_THREAD) { throw; }
#pragma warning disable CA1031 // PlaybackInfo indisponível devolve null
                catch
                {
                    return null;
                }
#pragma warning restore CA1031
            }
        }

        public Task<bool> SetShuffleAsync(bool enabled) =>
            _s.TryChangeShuffleActiveAsync(enabled).AsTask();

        public Task<bool> SetRepeatModeAsync(string mode)
        {
            var target = mode switch
            {
                "None" => Windows.Media.MediaPlaybackAutoRepeatMode.None,
                "Track" => Windows.Media.MediaPlaybackAutoRepeatMode.Track,
                "List" => Windows.Media.MediaPlaybackAutoRepeatMode.List,
                _ => (Windows.Media.MediaPlaybackAutoRepeatMode?)null
            };
            if (!target.HasValue) return Task.FromResult(false);
            return _s.TryChangeAutoRepeatModeAsync(target.Value).AsTask();
        }

        internal static string SafeId(GlobalSystemMediaTransportControlsSession s)
        {
            try { return s.SourceAppUserModelId; }
#pragma warning disable CA1031 // WinRT media session may already be disposed
            catch (Exception ex)
            {
                Lib.Log.Debug(ex, "Midia: falha ao ler SourceAppUserModelId da sessao");
                return "?";
            }
#pragma warning restore CA1031
        }

        internal static bool CheckIsPlaying(GlobalSystemMediaTransportControlsSession s)
        {
            try
            {
                return s.GetPlaybackInfo().PlaybackStatus ==
                       GlobalSystemMediaTransportControlsSessionPlaybackStatus.Playing;
            }
#pragma warning disable CA1031 // WinRT media session may close between enumeration and inspection
            catch (Exception ex)
            {
                // A sessão pode morrer entre o GetSessions() e a leitura.
                Lib.Log.Debug(ex, "Midia: falha ao verificar estado de reproducao da sessao");
                return false;
            }
#pragma warning restore CA1031
        }
    }
}
