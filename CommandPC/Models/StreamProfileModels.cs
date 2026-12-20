using System.Text.Json.Serialization;

namespace Command.Models
{
    [JsonConverter(typeof(JsonStringEnumConverter))]
    public enum StreamQualityProfile
    {
        Economy,
        Balanced,
        Crisp
    }

    public sealed record StreamProfilePreset(
        StreamQualityProfile Id,
        string Label,
        int Fps,
        int Quality,
        double Scale,
        int MaxShortSide);

    public sealed record TransportNegotiationResult(
        string SelectedTransport,
        bool WebRtcEnabled,
        string? FallbackReason,
        StreamProfilePreset ActiveProfile,
        IReadOnlyList<StreamProfilePreset> AvailableProfiles);

    /// <summary>
    /// Perfis otimizados de MJPEG e negociação segura de transporte (U4).
    /// WebRTC permanece desabilitado até benchmark físico comprovar redução >=20% no p95.
    /// </summary>
    public static class StreamProfileCatalog
    {
        public static readonly StreamProfilePreset Economy = new(
            StreamQualityProfile.Economy, "Economia", Fps: 6, Quality: 50, Scale: 0.5, MaxShortSide: 540);

        public static readonly StreamProfilePreset Balanced = new(
            StreamQualityProfile.Balanced, "Equilíbrio", Fps: 10, Quality: 70, Scale: 0.67, MaxShortSide: 720);

        public static readonly StreamProfilePreset Crisp = new(
            StreamQualityProfile.Crisp, "Nitidez", Fps: 15, Quality: 85, Scale: 0.9, MaxShortSide: 1080);

        public static readonly IReadOnlyList<StreamProfilePreset> All = new[] { Economy, Balanced, Crisp };

        public static StreamProfilePreset Resolve(StreamQualityProfile profile) => profile switch
        {
            StreamQualityProfile.Economy => Economy,
            StreamQualityProfile.Crisp => Crisp,
            _ => Balanced
        };

        public static TransportNegotiationResult Negotiate(
            StreamQualityProfile requestedProfile = StreamQualityProfile.Balanced,
            bool clientRequestsWebRtc = false,
            bool hostWebRtcBenchmarked = false)
        {
            var preset = Resolve(requestedProfile);
            if (clientRequestsWebRtc && !hostWebRtcBenchmarked)
            {
                return new TransportNegotiationResult(
                    SelectedTransport: "mjpeg",
                    WebRtcEnabled: false,
                    FallbackReason: "WEBRTC_BENCHMARK_NOT_RUN",
                    ActiveProfile: preset,
                    AvailableProfiles: All);
            }

            return new TransportNegotiationResult(
                SelectedTransport: "mjpeg",
                WebRtcEnabled: false,
                FallbackReason: null,
                ActiveProfile: preset,
                AvailableProfiles: All);
        }
    }
}
