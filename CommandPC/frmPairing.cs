using System;
using System.Drawing;
using System.IO;
using System.Windows.Forms;
using Command.Auth;
using Command.Lib;

namespace Command
{
    /// <summary>
    /// Janela unificada de pareamento: exibe um único QR temporário (2 minutos) com contagem regressiva
    /// e botão para atualizar o código sem fechar a janela.
    /// </summary>
    public class frmPairing : Form
    {
        private readonly Func<PairingSessionData> _sessionFactory;
        private readonly ControlPairingTicketStore _ticketStore;
        private readonly TimeProvider _timeProvider;
        private readonly PairingDialogState _state = new();
        private readonly PictureBox _qrPicture;
        private readonly Label _pinLabel;
        private readonly Label _certCheckLabel;
        private readonly Label _countdownLabel;
        private readonly Label _infoLabel;
        private readonly Button _copyButton;
        private readonly Button _refreshButton;
        private readonly System.Windows.Forms.Timer _countdownTimer;

        internal string CurrentUri { get; private set; } = string.Empty;
        internal string CurrentPin { get; private set; } = string.Empty;
        internal string CurrentCertificateCheckCode { get; private set; } = string.Empty;
        internal string? ActiveSessionId => _state.ActiveSessionId;
        internal bool IsPaired => _state.IsPaired;

        public frmPairing() : this(
            () => PairingInfo.BuildControlSession(ControlPairingTicketStore.Shared),
            ControlPairingTicketStore.Shared,
            TimeProvider.System)
        {
        }

        internal frmPairing(Func<string> uriFactory, TimeProvider timeProvider)
            : this(
                () => new PairingSessionData(
                    string.Empty,
                    uriFactory(),
                    timeProvider.GetUtcNow().Add(ControlPairingTicketStore.TicketLifetime),
                    NetworkInfo.GetLanIp(),
                    PairingInfo.Port,
                    PairingInfo.ControlPort),
                ControlPairingTicketStore.Shared,
                timeProvider)
        {
        }

        internal frmPairing(
            Func<PairingSessionData> sessionFactory,
            ControlPairingTicketStore ticketStore,
            TimeProvider timeProvider)
        {
            _sessionFactory = sessionFactory;
            _ticketStore = ticketStore;
            _timeProvider = timeProvider;

            Text = L.Ui("Command — Parear dispositivo");
            FormBorderStyle = FormBorderStyle.FixedDialog;
            MaximizeBox = false;
            MinimizeBox = false;
            StartPosition = FormStartPosition.CenterScreen;
            ClientSize = new Size(380, 595);

            var instructionLabel = new Label
            {
                Text = L.Ui("Escaneie este QR no app Command ou use o PIN abaixo para parear sem câmera."),
                Location = new Point(16, 12),
                Size = new Size(348, 40),
                TextAlign = ContentAlignment.MiddleCenter,
            };

            _qrPicture = new PictureBox
            {
                Location = new Point(60, 58),
                Size = new Size(260, 260),
                SizeMode = PictureBoxSizeMode.Zoom,
            };

            _pinLabel = new Label
            {
                Location = new Point(16, 326),
                Size = new Size(348, 36),
                TextAlign = ContentAlignment.MiddleCenter,
                Font = new Font(FontFamily.GenericMonospace, 16f, FontStyle.Bold),
            };

            _certCheckLabel = new Label
            {
                Location = new Point(16, 366),
                Size = new Size(348, 26),
                TextAlign = ContentAlignment.MiddleCenter,
                ForeColor = SystemColors.GrayText,
            };

            _countdownLabel = new Label
            {
                Location = new Point(16, 400),
                Size = new Size(348, 36),
                TextAlign = ContentAlignment.MiddleCenter,
                Font = new Font(Font, FontStyle.Bold),
            };

            _infoLabel = new Label
            {
                Location = new Point(16, 442),
                Size = new Size(348, 48),
                TextAlign = ContentAlignment.MiddleCenter,
            };

            _copyButton = new Button
            {
                Text = L.Ui("Copiar código"),
                Location = new Point(16, 536),
                Size = new Size(116, 34),
            };
            _copyButton.Click += (_, _) => CopyPairingCode();

            _refreshButton = new Button
            {
                Text = L.Ui("Atualizar QR"),
                Location = new Point(142, 536),
                Size = new Size(122, 34),
            };
            _refreshButton.Click += (_, _) => RefreshQr();

            var closeButton = new Button
            {
                Text = L.Ui("Fechar"),
                Location = new Point(274, 536),
                Size = new Size(90, 34),
            };
            closeButton.Click += (_, _) => Close();
            AcceptButton = closeButton;

            _countdownTimer = new System.Windows.Forms.Timer { Interval = 1000 };
            _countdownTimer.Tick += (_, _) => UpdateCountdownLabel();

            _ticketStore.PairingCompleted += OnPairingCompleted;

            FormClosed += (_, _) =>
            {
                _ticketStore.PairingCompleted -= OnPairingCompleted;
                _countdownTimer.Stop();
                _countdownTimer.Dispose();
                DisposeCurrentQrImage();
            };

            Controls.Add(instructionLabel);
            Controls.Add(_qrPicture);
            Controls.Add(_pinLabel);
            Controls.Add(_certCheckLabel);
            Controls.Add(_countdownLabel);
            Controls.Add(_infoLabel);
            Controls.Add(_copyButton);
            Controls.Add(_refreshButton);
            Controls.Add(closeButton);

            RefreshQr();
        }

        internal void RefreshQr()
        {
            var session = _sessionFactory();
            CurrentUri = session.Uri;
            CurrentPin = session.Pin;
            CurrentCertificateCheckCode = session.CertificateCheckCode;
            _state.StartSession(session.SessionId, session.ExpiresAtUtc);
            SetQrImage(CurrentUri);

            var formattedPin = PairingInfo.FormatPin(session.Pin);
            _pinLabel.Text = string.IsNullOrEmpty(formattedPin)
                ? string.Empty
                : L.Ui("PIN: {pin}", ("pin", formattedPin));

            _certCheckLabel.Text = string.IsNullOrEmpty(session.CertificateCheckCode)
                ? string.Empty
                : L.Ui("Verificação: {code}", ("code", session.CertificateCheckCode));

            var hostLine = L.Ui("HTTPS: {ip}:{httpsPort}  ·  HTTP: {httpPort}",
                ("ip", session.LanIp),
                ("httpsPort", session.HttpsPort),
                ("httpPort", session.HttpPort));
            _infoLabel.Text = string.IsNullOrWhiteSpace(session.TailscaleIp)
                ? hostLine
                : $"{hostLine}\nTailscale: {session.TailscaleIp}:{session.HttpsPort}";

            _copyButton.Text = L.Ui("Copiar código");
            _copyButton.Enabled = !string.IsNullOrWhiteSpace(CurrentUri);
            _refreshButton.Enabled = true;
            UpdateCountdownLabel();
            _countdownTimer.Start();
        }

        internal bool CopyPairingCode()
        {
            if (string.IsNullOrWhiteSpace(CurrentUri)) return false;
            try
            {
                Clipboard.SetText(CurrentUri);
                _copyButton.Text = L.Ui("Copiado!");
                return true;
            }
            catch (System.Runtime.InteropServices.ExternalException ex)
            {
                Log.Warning(ex, "Falha ao copiar URI de pareamento para a área de transferência.");
                return false;
            }
        }

        internal void UpdateCountdownLabel()
        {
            var status = _state.EvaluateCountdown(_timeProvider.GetUtcNow());
            ApplyStatus(status);
        }

        private void OnPairingCompleted(PairingCompletedEvent evt)
        {
            if (IsDisposed || !IsHandleCreated) return;
            try
            {
                BeginInvoke(() => ApplyPairingCompleted(evt));
            }
            catch (Exception ex) when (ex is ObjectDisposedException or InvalidOperationException)
            {
                // Ignore if the form is closing while the event is being marshaled.
            }
        }

        internal void ApplyPairingCompleted(PairingCompletedEvent evt)
        {
            if (IsDisposed) return;
            var status = _state.TryHandleCompleted(evt);
            if (status is null) return;
            ApplyStatus(status.Value);
        }

        private void ApplyStatus(PairingDialogStatus status)
        {
            _countdownLabel.Text = status.Text;
            _countdownLabel.ForeColor = status.Kind switch
            {
                PairingSessionStatus.Paired => Color.ForestGreen,
                PairingSessionStatus.Expired => Color.Firebrick,
                _ => SystemColors.ControlText,
            };
            if (status.StopTimer)
            {
                _countdownTimer.Stop();
            }
            _refreshButton.Enabled = true;
        }

        internal static string FormatPairedStatus() => PairingDialogState.FormatPairedStatus();

        internal static (string Text, bool Expired) FormatCountdownStatus(TimeSpan remaining) =>
            PairingDialogState.FormatCountdownStatus(remaining);

        private void SetQrImage(string uri)
        {
            DisposeCurrentQrImage();
            try
            {
                // Bitmap must outlive the stream passed to its constructor.
                using var stream = new MemoryStream(PairingInfo.BuildQrPng(uri));
                using var qr = new Bitmap(stream);
                _qrPicture.Image = new Bitmap(qr);
            }
#pragma warning disable CA1031 // QR code rendering boundary logs error without crashing dialog
            catch (Exception ex)
            {
                Log.Error($"Falha ao gerar QR de pareamento: {ex.Message}");
            }
#pragma warning restore CA1031
        }

        private void DisposeCurrentQrImage()
        {
            var image = _qrPicture.Image;
            _qrPicture.Image = null;
#pragma warning disable CA1031 // Best-effort GDI+ image disposal on dialog cleanup
            try { image?.Dispose(); } catch { }
#pragma warning restore CA1031
        }
    }

    internal readonly record struct PairingDialogStatus(
        string Text,
        PairingSessionStatus Kind,
        bool StopTimer);

    internal sealed class PairingDialogState
    {
        public string? ActiveSessionId { get; private set; }
        public DateTimeOffset ExpiresAtUtc { get; private set; }
        public bool IsPaired { get; private set; }

        public void StartSession(string? sessionId, DateTimeOffset expiresAtUtc)
        {
            ActiveSessionId = sessionId;
            ExpiresAtUtc = expiresAtUtc;
            IsPaired = false;
        }

        public static string FormatPairedStatus() => L.Ui("Dispositivo pareado com sucesso!");

        public static (string Text, bool Expired) FormatCountdownStatus(TimeSpan remaining)
        {
            if (remaining <= TimeSpan.Zero)
            {
                return (L.Ui("QR expirado. Clique em Atualizar QR para gerar um novo código."), true);
            }

            var totalSeconds = (int)Math.Ceiling(remaining.TotalSeconds);
            var minutes = totalSeconds / 60;
            var seconds = totalSeconds % 60;
            return (L.Ui("Expira em {remaining}", ("remaining", $"{minutes:00}:{seconds:00}")), false);
        }

        public PairingDialogStatus? TryHandleCompleted(PairingCompletedEvent evt)
        {
            if (IsPaired) return null;
            if (string.IsNullOrEmpty(ActiveSessionId) ||
                !string.Equals(ActiveSessionId, evt.SessionId, StringComparison.Ordinal))
            {
                return null;
            }

            IsPaired = true;
            return new PairingDialogStatus(
                FormatPairedStatus(),
                PairingSessionStatus.Paired,
                StopTimer: true);
        }

        public PairingDialogStatus EvaluateCountdown(DateTimeOffset nowUtc)
        {
            if (IsPaired)
            {
                return new PairingDialogStatus(
                    FormatPairedStatus(),
                    PairingSessionStatus.Paired,
                    StopTimer: true);
            }

            var (text, expired) = FormatCountdownStatus(ExpiresAtUtc - nowUtc);
            return new PairingDialogStatus(
                text,
                expired ? PairingSessionStatus.Expired : PairingSessionStatus.Pending,
                StopTimer: expired);
        }
    }
}
