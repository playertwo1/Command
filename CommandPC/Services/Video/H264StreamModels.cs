using System;
using System.Buffers.Binary;

namespace Command.Services.Video
{
    public sealed record H264StreamOptions(
        int Fps = 30,
        int BitrateKbps = 4500,
        int MaxShortSide = 720,
        string? DisplayId = null,
        bool ShowCursor = true)
    {
        public const int MinFps = 10;
        public const int MaxFps = 60;
        public const int MinBitrateKbps = 500;
        public const int MaxBitrateKbps = 25000;

        public H264StreamOptions Clamp()
        {
            int fps = Math.Clamp(Fps, 1, MaxFps);
            int bitrate = Math.Clamp(BitrateKbps, MinBitrateKbps, MaxBitrateKbps);
            int shortSide = MaxShortSide <= 0 ? 0 : Math.Clamp(MaxShortSide, 180, 2160);
            string? displayId = string.IsNullOrWhiteSpace(DisplayId) ? null : DisplayId.Trim();
            return new H264StreamOptions(fps, bitrate, shortSide, displayId, ShowCursor);
        }
    }

    [Flags]
    public enum H264PacketFlags : uint
    {
        None = 0,
        KeyFrame = 1 << 0,
        Config = 1 << 1
    }

    public sealed record H264EncodedFrame(
        byte[] AnnexBData,
        bool IsKeyFrame,
        bool IsConfig,
        long TimestampUs,
        int Width,
        int Height);

    public sealed record RawVideoFrame(
        byte[] BgraPixels,
        int Width,
        int Height,
        int Stride,
        long TimestampUs);

    /// <summary>
    /// Enquadramento binário length-prefixed para Access Units H.264 Annex-B sobre WebSocket.
    /// Layout big-endian (16 bytes de cabeçalho + payload Annex-B):
    ///   [0..3]   uint32 payloadLength
    ///   [4..7]   uint32 flags (bit 0 = KeyFrame/IDR, bit 1 = Config/SPS+PPS)
    ///   [8..15]  int64  timestampUs (PTS em microssegundos)
    ///   [16..]   byte[] Annex-B access unit
    /// </summary>
    public static class H264PacketFraming
    {
        public const int HeaderBytes = 16;

        public static byte[] Pack(ReadOnlySpan<byte> annexBPayload, H264PacketFlags flags, long timestampUs)
        {
            var packet = new byte[HeaderBytes + annexBPayload.Length];
            BinaryPrimitives.WriteUInt32BigEndian(packet.AsSpan(0, 4), (uint)annexBPayload.Length);
            BinaryPrimitives.WriteUInt32BigEndian(packet.AsSpan(4, 4), (uint)flags);
            BinaryPrimitives.WriteInt64BigEndian(packet.AsSpan(8, 8), timestampUs);
            annexBPayload.CopyTo(packet.AsSpan(HeaderBytes));
            return packet;
        }

        public static bool TryUnpack(
            ReadOnlySpan<byte> packet,
            out uint payloadLength,
            out H264PacketFlags flags,
            out long timestampUs,
            out ReadOnlySpan<byte> annexBPayload)
        {
            payloadLength = 0;
            flags = H264PacketFlags.None;
            timestampUs = 0;
            annexBPayload = ReadOnlySpan<byte>.Empty;

            if (packet.Length < HeaderBytes)
            {
                return false;
            }

            payloadLength = BinaryPrimitives.ReadUInt32BigEndian(packet.Slice(0, 4));
            if (payloadLength > (uint)(packet.Length - HeaderBytes))
            {
                return false;
            }

            flags = (H264PacketFlags)BinaryPrimitives.ReadUInt32BigEndian(packet.Slice(4, 4));
            timestampUs = BinaryPrimitives.ReadInt64BigEndian(packet.Slice(8, 8));
            annexBPayload = packet.Slice(HeaderBytes, (int)payloadLength);
            return true;
        }

        /// <summary>
        /// Inspeciona NAL units Annex-B (00 00 01 ou 00 00 00 01) para detectar IDR (tipo 5) ou SPS/PPS (tipos 7/8).
        /// </summary>
        public static H264PacketFlags DetectFlags(ReadOnlySpan<byte> annexB)
        {
            var flags = H264PacketFlags.None;
            int i = 0;
            while (i + 3 < annexB.Length)
            {
                int startCodeLen = 0;
                if (annexB[i] == 0x00 && annexB[i + 1] == 0x00)
                {
                    if (annexB[i + 2] == 0x01)
                    {
                        startCodeLen = 3;
                    }
                    else if (i + 3 < annexB.Length && annexB[i + 2] == 0x00 && annexB[i + 3] == 0x01)
                    {
                        startCodeLen = 4;
                    }
                }

                if (startCodeLen > 0)
                {
                    int nalIdx = i + startCodeLen;
                    if (nalIdx < annexB.Length)
                    {
                        int nalType = annexB[nalIdx] & 0x1F;
                        if (nalType == 5)
                        {
                            flags |= H264PacketFlags.KeyFrame;
                        }
                        else if (nalType == 7 || nalType == 8)
                        {
                            flags |= H264PacketFlags.Config;
                        }
                    }

                    i = nalIdx + 1;
                }
                else
                {
                    i++;
                }
            }

            return flags;
        }
    }

    public readonly record struct AdaptiveStepResult(
        bool Changed,
        bool RequestIdr,
        int CurrentFps,
        int CurrentBitrateKbps,
        string? Reason);

    /// <summary>
    /// Controlador adaptativo de bitrate e FPS baseado em backpressure de envio WebSocket
    /// e descarte de frames na fila limitada.
    /// </summary>
    public sealed class AdaptiveBitrateController
    {
        private int _targetFps;
        private int _targetBitrateKbps;
        private int _currentFps;
        private int _currentBitrateKbps;
        private int _consecutiveSlowSends;
        private int _consecutiveHealthySends;

        public AdaptiveBitrateController(int targetFps, int targetBitrateKbps)
        {
            _targetFps = Math.Clamp(targetFps, H264StreamOptions.MinFps, H264StreamOptions.MaxFps);
            _targetBitrateKbps = Math.Clamp(targetBitrateKbps, H264StreamOptions.MinBitrateKbps, H264StreamOptions.MaxBitrateKbps);
            _currentFps = _targetFps;
            _currentBitrateKbps = _targetBitrateKbps;
        }

        public int TargetFps => _targetFps;
        public int TargetBitrateKbps => _targetBitrateKbps;
        public int CurrentFps => _currentFps;
        public int CurrentBitrateKbps => _currentBitrateKbps;

        public void UpdateTargets(int newFps, int newBitrateKbps)
        {
            _targetFps = Math.Clamp(newFps, H264StreamOptions.MinFps, H264StreamOptions.MaxFps);
            _targetBitrateKbps = Math.Clamp(newBitrateKbps, H264StreamOptions.MinBitrateKbps, H264StreamOptions.MaxBitrateKbps);
            _currentFps = _targetFps;
            _currentBitrateKbps = _targetBitrateKbps;
            _consecutiveSlowSends = 0;
            _consecutiveHealthySends = 0;
        }

        /// <summary>
        /// Registra descarte de frame por fila cheia: reduz bitrate (e FPS se necessário) imediatamente
        /// e solicita emissão de keyframe IDR para evitar artefatos no decodificador.
        /// </summary>
        public AdaptiveStepResult RecordFrameDrop()
        {
            _consecutiveHealthySends = 0;
            _consecutiveSlowSends = 0;

            int nextBitrate = Math.Max(H264StreamOptions.MinBitrateKbps, (int)Math.Round(_currentBitrateKbps * 0.75));
            int nextFps = _currentFps;
            if (nextBitrate <= Math.Max(H264StreamOptions.MinBitrateKbps, _targetBitrateKbps / 2) && _currentFps > 15)
            {
                nextFps = Math.Max(15, _currentFps - 10);
            }

            bool changed = nextBitrate != _currentBitrateKbps || nextFps != _currentFps;
            _currentBitrateKbps = nextBitrate;
            _currentFps = nextFps;

            return new AdaptiveStepResult(
                Changed: changed,
                RequestIdr: true,
                CurrentFps: _currentFps,
                CurrentBitrateKbps: _currentBitrateKbps,
                Reason: "frame_drop_backpressure");
        }

        /// <summary>
        /// Registra duração de envio de um frame sobre o WebSocket.
        /// Envios consistentemente lentos reduzem bitrate/FPS; envios saudáveis recuperam gradualmente.
        /// </summary>
        public AdaptiveStepResult RecordSendDuration(TimeSpan sendDuration)
        {
            double frameBudgetMs = 1000.0 / Math.Max(1, _currentFps);
            bool isSlow = sendDuration.TotalMilliseconds > Math.Max(40.0, frameBudgetMs * 1.8);

            if (isSlow)
            {
                _consecutiveHealthySends = 0;
                _consecutiveSlowSends++;

                if (_consecutiveSlowSends >= 3)
                {
                    _consecutiveSlowSends = 0;
                    int nextBitrate = Math.Max(H264StreamOptions.MinBitrateKbps, (int)Math.Round(_currentBitrateKbps * 0.8));
                    int nextFps = _currentFps > 30 ? 30 : (_currentFps > 20 ? 20 : _currentFps);
                    bool changed = nextBitrate != _currentBitrateKbps || nextFps != _currentFps;
                    _currentBitrateKbps = nextBitrate;
                    _currentFps = nextFps;
                    return new AdaptiveStepResult(
                        Changed: changed,
                        RequestIdr: changed,
                        CurrentFps: _currentFps,
                        CurrentBitrateKbps: _currentBitrateKbps,
                        Reason: "websocket_backpressure");
                }

                return new AdaptiveStepResult(false, false, _currentFps, _currentBitrateKbps, null);
            }

            _consecutiveSlowSends = 0;
            _consecutiveHealthySends++;

            int recoveryThreshold = Math.Max(30, _currentFps * 3);
            if (_consecutiveHealthySends >= recoveryThreshold &&
                (_currentBitrateKbps < _targetBitrateKbps || _currentFps < _targetFps))
            {
                _consecutiveHealthySends = 0;
                int nextBitrate = Math.Min(_targetBitrateKbps, (int)Math.Round(_currentBitrateKbps * 1.15) + 100);
                int nextFps = _currentFps < _targetFps ? Math.Min(_targetFps, _currentFps + 5) : _currentFps;
                bool changed = nextBitrate != _currentBitrateKbps || nextFps != _currentFps;
                _currentBitrateKbps = nextBitrate;
                _currentFps = nextFps;
                return new AdaptiveStepResult(
                    Changed: changed,
                    RequestIdr: false,
                    CurrentFps: _currentFps,
                    CurrentBitrateKbps: _currentBitrateKbps,
                    Reason: "network_recovery");
            }

            return new AdaptiveStepResult(false, false, _currentFps, _currentBitrateKbps, null);
        }
    }
}
