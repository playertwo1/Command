using System;
using System.Drawing;
using System.Threading.Tasks;
using System.Windows.Forms;
using Command.Lib;
using Command.Models;
using Command.Services;

namespace Command
{
    /// <summary>
    /// Janela leve da bandeja do Windows para digitar diretamente no celular Android
    /// quando o teclado remoto (IME) do Command está ativo.
    /// </summary>
    internal sealed class RemoteKeyboardTypingForm : Form
    {
        private readonly IRemoteKeyboardService _service;
        private readonly Label _statusLabel;
        private readonly TextBox _inputBox;

        public RemoteKeyboardTypingForm(IRemoteKeyboardService service)
        {
            _service = service;

            Text = L.Ui("Teclado remoto (digitar no celular)");
            Size = new Size(460, 260);
            MinimumSize = new Size(360, 210);
            StartPosition = FormStartPosition.CenterScreen;
            TopMost = true;
            FormBorderStyle = FormBorderStyle.SizableToolWindow;

            _statusLabel = new Label
            {
                Dock = DockStyle.Top,
                Height = 28,
                Padding = new Padding(8, 6, 8, 0),
                TextAlign = ContentAlignment.MiddleLeft,
            };

            var hintLabel = new Label
            {
                Dock = DockStyle.Top,
                Height = 36,
                Padding = new Padding(8, 2, 8, 4),
                ForeColor = SystemColors.GrayText,
                Text = L.Ui("Digite abaixo para enviar teclas ao celular em tempo real. Ative o Teclado Remoto Command no Android."),
            };

            _inputBox = new TextBox
            {
                Dock = DockStyle.Fill,
                Multiline = true,
                AcceptsReturn = true,
                AcceptsTab = true,
                ScrollBars = ScrollBars.Vertical,
                Font = new Font("Segoe UI", 11f),
            };
            _inputBox.KeyPress += OnInputKeyPress;
            _inputBox.KeyDown += OnInputKeyDown;

            var bottomPanel = new FlowLayoutPanel
            {
                Dock = DockStyle.Bottom,
                Height = 40,
                FlowDirection = FlowDirection.RightToLeft,
                Padding = new Padding(6),
            };

            var closeBtn = new Button
            {
                Text = L.Ui("Fechar"),
                AutoSize = true,
            };
            closeBtn.Click += (_, _) => Close();

            var pasteSendBtn = new Button
            {
                Text = L.Ui("Enviar área de transferência"),
                AutoSize = true,
            };
            pasteSendBtn.Click += async (_, _) => await SendClipboardTextAsync();

            bottomPanel.Controls.Add(closeBtn);
            bottomPanel.Controls.Add(pasteSendBtn);

            Controls.Add(_inputBox);
            Controls.Add(hintLabel);
            Controls.Add(_statusLabel);
            Controls.Add(bottomPanel);

            _service.StatusChanged += OnStatusChanged;
            UpdateStatusUi(_service.GetStatus());
        }

        private void OnStatusChanged(RemoteKeyboardStatusDto status)
        {
            if (IsDisposed || !IsHandleCreated) return;
            try
            {
                BeginInvoke(() => UpdateStatusUi(status));
            }
            catch (ObjectDisposedException) { }
            catch (InvalidOperationException) { }
        }

        private void UpdateStatusUi(RemoteKeyboardStatusDto status)
        {
            if (IsDisposed) return;
            _statusLabel.Text = status.Connected
                ? L.Ui("Teclado remoto conectado ({count})", ("count", status.ActiveConnections))
                : L.Ui("Aguardando conexão do teclado remoto no celular…");
            _statusLabel.ForeColor = status.Connected ? Color.ForestGreen : Color.DarkOrange;
        }

        private void OnInputKeyPress(object? sender, KeyPressEventArgs e)
        {
            if (char.IsControl(e.KeyChar)) return;
            _ = _service.SendEventAsync(new RemoteKeyboardEvent("text", Text: e.KeyChar.ToString()));
        }

        private void OnInputKeyDown(object? sender, KeyEventArgs e)
        {
            string? special = e.KeyCode switch
            {
                Keys.Back => "backspace",
                Keys.Enter => "enter",
                Keys.Tab => "tab",
                Keys.Escape => "escape",
                Keys.Left => "left",
                Keys.Right => "right",
                Keys.Up => "up",
                Keys.Down => "down",
                Keys.Home => "home",
                Keys.End => "end",
                Keys.Delete => "delete",
                Keys.A when e.Control => "select_all",
                Keys.C when e.Control => "copy",
                Keys.V when e.Control => "paste",
                Keys.X when e.Control => "cut",
                _ => null,
            };

            if (special == null) return;

            var eventType = special is "backspace" or "enter" ? special : "key";
            _ = _service.SendEventAsync(new RemoteKeyboardEvent(
                Type: eventType,
                Key: eventType == "key" ? special : null,
                Shift: e.Shift,
                Ctrl: e.Control,
                Alt: e.Alt));
        }

        private async Task SendClipboardTextAsync()
        {
            if (!Clipboard.ContainsText()) return;
            var text = Clipboard.GetText();
            if (string.IsNullOrEmpty(text)) return;
            if (text.Length > RemoteKeyboardService.MaxTextLength)
                text = text[..RemoteKeyboardService.MaxTextLength];
            await _service.SendEventAsync(new RemoteKeyboardEvent("text", Text: text));
        }

        protected override void Dispose(bool disposing)
        {
            if (disposing)
            {
                _service.StatusChanged -= OnStatusChanged;
            }
            base.Dispose(disposing);
        }
    }
}
