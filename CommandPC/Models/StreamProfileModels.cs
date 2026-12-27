using System.Text.Json.Serialization;

namespace Command.Models
{
    [JsonConverter(typeof(JsonStringEnumConverter))]
    public enum StreamQualityProfile
    {
        Economy,
        Balanced,
        Crisp,
        Smooth30,
        Fluid60
    }

    public sealed record StreamProfilePreset(
        StreamQualityProfile Id,
        string Label,
        int Fps,
        int Quality,
        double Scale,
        int MaxShortSide,
        int BitrateKbps = 0,
        string Codec = "mjpeg");

    public sealed record TransportNegotiationResult(
        string SelectedTransport,
        bool WebRtcEnabled,
        string? FallbackReason,
        StreamProfilePreset ActiveProfile,
        IReadOnlyList<StreamProfilePreset> AvailableProfiles,
        bool H264Enabled = false,
        IReadOnlyList<string>? SupportedTransports = null,
        string? H264Endpoint = null);

    /// <summary>
    /// Perfis adaptativos de streaming (MJPEG + H.264 sobre WebSocket) e negociação segura de transporte.
    /// WebRTC permanece desabilitado até benchmark físico comprovar redução >=20% no p95.
    /// </summary>
    public static class StreamProfileCatalog
    {
        public static readonly StreamProfilePreset Economy = new(
            StreamQualityProfile.Economy, "Economia", Fps: 6, Quality: 50, Scale: 0.5, MaxShortSide: 540, BitrateKbps: 1200, Codec: "mjpeg");

        public static readonly StreamProfilePreset Balanced = new(
            StreamQualityProfile.Balanced, "Equilíbrio", Fps: 10, Quality: 70, Scale: 0.67, MaxShortSide: 720, BitrateKbps: 2500, Codec: "mjpeg");

        public static readonly StreamProfilePreset Crisp = new(
            StreamQualityProfile.Crisp, "Nitidez", Fps: 15, Quality: 85, Scale: 0.9, MaxShortSide: 1080, BitrateKbps: 4000, Codec: "mjpeg");

        public static readonly StreamProfilePreset Smooth30 = new(
            StreamQualityProfile.Smooth30, "Suave (30 FPS)", Fps: 30, Quality: 80, Scale: 1.0, MaxShortSide: 720, BitrateKbps: 4500, Codec: "h264");

        public static readonly StreamProfilePreset Fluid60 = new(
            StreamQualityProfile.Fluid60, "Fluido (60 FPS)", Fps: 60, Quality: 80, Scale: 1.0, MaxShortSide: 1080, BitrateKbps: 8000, Codec: "h264");

        public static readonly IReadOnlyList<StreamProfilePreset> MjpegProfiles = new[] { Economy, Balanced, Crisp };

        public static readonly IReadOnlyList<StreamProfilePreset> All = new[] { Economy, Balanced, Crisp, Smooth30, Fluid60 };

        public static StreamProfilePreset Resolve(StreamQualityProfile profile) => profile switch
        {
            StreamQualityProfile.Economy => Economy,
            StreamQualityProfile.Crisp => Crisp,
            StreamQualityProfile.Smooth30 => Smooth30,
            StreamQualityProfile.Fluid60 => Fluid60,
            _ => Balanced
        };

        public static TransportNegotiationResult Negotiate(
            StreamQualityProfile requestedProfile = StreamQualityProfile.Balanced,
            bool clientRequestsWebRtc = false,
            bool hostWebRtcBenchmarked = false,
            bool clientSupportsH264 = false,
            bool hostH264Available = false)
        {
            var preset = Resolve(requestedProfile);
            var supportedTransports = hostH264Available
                ? new[] { "ws-h264", "mjpeg" }
                : new[] { "mjpeg" };

            if (clientRequestsWebRtc && !hostWebRtcBenchmarked)
            {
                return new TransportNegotiationResult(
                    SelectedTransport: "mjpeg",
                    WebRtcEnabled: false,
                    FallbackReason: "WEBRTC_BENCHMARK_NOT_RUN",
                    ActiveProfile: preset,
                    AvailableProfiles: MjpegProfiles,
                    H264Enabled: hostH264Available,
                    SupportedTransports: supportedTransports,
                    H264Endpoint: hostH264Available ? "/api/v1/stream/h264" : null);
            }

            if (clientSupportsH264 && hostH264Available)
            {
                return new TransportNegotiationResult(
                    SelectedTransport: "ws-h264",
                    WebRtcEnabled: false,
                    FallbackReason: null,
                    ActiveProfile: preset,
                    AvailableProfiles: All,
                    H264Enabled: true,
                    SupportedTransports: supportedTransports,
                    H264Endpoint: "/api/v1/stream/h264");
            }

            string? fallbackReason = clientSupportsH264 && !hostH264Available
                ? "H264_ENCODER_UNAVAILABLE"
                : null;

            var mjpegActive = preset.Codec == "h264" ? Crisp : preset;

            return new TransportNegotiationResult(
                SelectedTransport: "mjpeg",
                WebRtcEnabled: false,
                FallbackReason: fallbackReason,
                ActiveProfile: mjpegActive,
                AvailableProfiles: MjpegProfiles,
                H264Enabled: false,
                SupportedTransports: supportedTransports,
                H264Endpoint: null);
        }
    }
}
