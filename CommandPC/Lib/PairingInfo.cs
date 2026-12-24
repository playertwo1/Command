using Command.Auth;
using QRCoder;

namespace Command.Lib
{
    /// <summary>
    /// Monta os dados de pareamento (URI + QR) compartilhados pela janela de bandeja
    /// e pelo modo de diagnóstico --print-pairing.
    /// </summary>
    public static class PairingInfo
    {
        public const int Port = 4787;
        public const int ControlPort = BridgeCertificateProvider.HttpsPort;
        public const int UsbControlPort = BridgeCertificateProvider.UsbControlPort;

        /// <summary>URI atual de pareamento; o app também aceita droiddeck:// de instalações antigas.</summary>
        public static string BuildUri()
        {
            var ip = NetworkInfo.GetLanIp();
            var key = ApiKeyProvider.GetKey();
            return $"command://pair?ip={ip}&port={Port}&key={key}";
        }

        /// <summary>URI unificada de pareamento (HTTP 4787 + HTTPS 4788 com ticket único e pin SHA-256).</summary>
        public static string BuildControlUri() => BuildControlSession().Uri;

        /// <summary>Cria uma sessão rastreável de pareamento e retorna URI + metadados.</summary>
        public static PairingSessionData BuildControlSession(ControlPairingTicketStore? ticketStore = null)
        {
            var ip = NetworkInfo.GetLanIp();
            var tailscaleIp = NetworkInfo.GetTailscaleIp();
            var issued = (ticketStore ?? ControlPairingTicketStore.Shared).IssueSession();
            var certPin = BridgeCertificateProvider.GetSha256Pin();
            var uri = BuildControlUri(ip, issued.Ticket, certPin, Port, ControlPort, tailscaleIp);
            return new PairingSessionData(
                issued.SessionId,
                uri,
                issued.ExpiresAtUtc,
                ip,
                Port,
                ControlPort,
                tailscaleIp,
                issued.Pin,
                FormatShortCertificateCode(certPin));
        }

        /// <summary>Formata o PIN de 6 dígitos em dois blocos legíveis (ex.: "123 456").</summary>
        public static string FormatPin(string? pin)
        {
            var normalized = ControlPairingTicketStore.NormalizePin(pin);
            if (normalized is null) return string.Empty;
            return $"{normalized[..3]} {normalized[3..]}";
        }

        /// <summary>Prefixo curto do SHA-256 do certificado TLS para conferência visual (ex.: "A1B2-C3D4").</summary>
        public static string FormatShortCertificateCode(string? sha256Pin)
        {
            if (string.IsNullOrWhiteSpace(sha256Pin)) return string.Empty;
            var cleaned = sha256Pin.Trim().ToUpperInvariant();
            if (cleaned.Length < 8) return cleaned;
            return $"{cleaned[..4]}-{cleaned[4..8]}";
        }

        internal static string BuildControlUri(
            string ip,
            string ticket,
            string pin,
            int httpPort = Port,
            int controlPort = ControlPort,
            string? tailscaleIp = null)
        {
            var baseUri =
                $"command://control-pair?ip={Uri.EscapeDataString(ip)}&httpPort={httpPort}&port={controlPort}&ticket={Uri.EscapeDataString(ticket)}&pin={Uri.EscapeDataString(pin)}";
            if (!string.IsNullOrWhiteSpace(tailscaleIp))
            {
                return $"{baseUri}&tsIp={Uri.EscapeDataString(tailscaleIp.Trim())}";
            }
            return baseUri;
        }

        public static byte[] BuildQrPng(string uri, int pixelsPerModule = 10)
        {
            var generator = new QRCodeGenerator();
            var data = generator.CreateQrCode(uri, QRCodeGenerator.ECCLevel.Q);
            return new PngByteQRCode(data).GetGraphic(pixelsPerModule);
        }
    }

    public sealed record PairingSessionData(
        string SessionId,
        string Uri,
        DateTimeOffset ExpiresAtUtc,
        string LanIp,
        int HttpPort,
        int HttpsPort,
        string? TailscaleIp = null,
        string Pin = "",
        string CertificateCheckCode = "");
}
