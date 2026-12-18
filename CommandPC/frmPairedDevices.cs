using System;
using System.Collections.Generic;
using System.Drawing;
using System.Globalization;
using System.Windows.Forms;
using Command.Auth;
using Command.Lib;
using Command.Services;

namespace Command
{
    /// <summary>Lista os dispositivos pareados e permite revogar um dispositivo ou todos.</summary>
    public class frmPairedDevices : Form
    {
        private readonly PairedDeviceCredentialStore _store;
        private readonly IRemoteControlSessionService? _sessionService;
        private readonly ListBox _list = new() { Location = new Point(12, 12), Size = new Size(516, 210) };
        private readonly Button _revokeSelected = new() { Location = new Point(12, 230), Size = new Size(165, 28) };
        private readonly Button _revokeAll = new() { Location = new Point(185, 230), Size = new Size(140, 28) };
        private readonly Label _emptyHint = new() { Location = new Point(12, 266), Size = new Size(516, 40) };
        private IReadOnlyList<DeviceCredentialRecord> _items = Array.Empty<DeviceCredentialRecord>();

        public frmPairedDevices(
            PairedDeviceCredentialStore store,
            IRemoteControlSessionService? sessionService = null)
        {
            _store = store ?? throw new ArgumentNullException(nameof(store));
            _sessionService = sessionService;

            Text = L.Ui("Command — Dispositivos pareados");
            FormBorderStyle = FormBorderStyle.FixedDialog;
            MaximizeBox = false;
            MinimizeBox = false;
            StartPosition = FormStartPosition.CenterScreen;
            ClientSize = new Size(540, 354);

            _list.SelectedIndexChanged += (_, _) => UpdateButtons();

            _revokeSelected.Text = L.Ui("Revogar selecionado");
            _revokeSelected.Click += (_, _) => RevokeSelected();

            _revokeAll.Text = L.Ui("Revogar todos");
            _revokeAll.Click += (_, _) => RevokeAllDevices();

            _emptyHint.Text = L.Ui("Revogar um dispositivo invalida a credencial e encerra a sessão ativa sem desconectar outros aparelhos. Revogar todos limpa todas as credenciais pareadas.");
            _emptyHint.ForeColor = SystemColors.GrayText;

            var close = new Button { Text = L.Ui("Fechar"), Location = new Point(448, 314), Size = new Size(80, 28) };
            close.Click += (_, _) => Close();
            AcceptButton = close;
            CancelButton = close;

            Controls.AddRange(new Control[]
            {
                _list,
                _revokeSelected,
                _revokeAll,
                _emptyHint,
                close,
            });

            Reload();
        }

        private void Reload()
        {
            _items = _store.List();
            var activeDeviceId = _sessionService?.ActiveSession?.DeviceId;

            _list.Items.Clear();
            if (_items.Count == 0)
            {
                _list.Items.Add(L.Ui("Nenhum dispositivo pareado."));
                _list.Enabled = false;
            }
            else
            {
                _list.Enabled = true;
                foreach (var record in _items)
                {
                    var isSessionActive = activeDeviceId is not null &&
                        string.Equals(activeDeviceId, record.DeviceId, StringComparison.OrdinalIgnoreCase);
                    _list.Items.Add(FormatDeviceListItem(record, isSessionActive));
                }
            }

            UpdateButtons();
        }

        private void UpdateButtons()
        {
            var hasItems = _items.Count > 0;
            _revokeSelected.Enabled = hasItems && _list.SelectedIndex >= 0 && _list.SelectedIndex < _items.Count;
            _revokeAll.Enabled = hasItems;
        }

        private void RevokeSelected()
        {
            if (_list.SelectedIndex < 0 || _list.SelectedIndex >= _items.Count) return;

            var target = _items[_list.SelectedIndex];
            var displayName = PairedDeviceCredentialStore.FormatDisplayName(target);
            var confirm = MessageBox.Show(
                this,
                L.Ui("Revogar o acesso de \"{name}\"? O dispositivo perderá imediatamente a autorização e qualquer sessão remota ativa será encerrada.", ("name", displayName)),
                Text,
                MessageBoxButtons.YesNo,
                MessageBoxIcon.Warning,
                MessageBoxDefaultButton.Button2);

            if (confirm != DialogResult.Yes) return;

            if (_store.Revoke(target.DeviceId))
            {
                _sessionService?.TryEndSession(target.DeviceId, "DeviceRevoked");
            }

            Reload();
        }

        private void RevokeAllDevices()
        {
            if (_items.Count == 0) return;

            var confirm = MessageBox.Show(
                this,
                L.Ui("Revogar todos os {count} dispositivos pareados? Todos precisarão parear novamente via QR e qualquer sessão remota ativa será encerrada.", ("count", _items.Count)),
                Text,
                MessageBoxButtons.YesNo,
                MessageBoxIcon.Warning,
                MessageBoxDefaultButton.Button2);

            if (confirm != DialogResult.Yes) return;

            _store.RevokeAll();
            _sessionService?.ForceEndSession("AllDevicesRevoked");
            Reload();
        }

        internal static string FormatDeviceListItem(DeviceCredentialRecord record, bool isSessionActive)
        {
            ArgumentNullException.ThrowIfNull(record);

            var displayName = PairedDeviceCredentialStore.FormatDisplayName(record);
            var platformPart = string.IsNullOrWhiteSpace(record.Platform) ? string.Empty : $" ({record.Platform.Trim()})";
            var roleLabel = string.Equals(record.Role, "ViewerOnly", StringComparison.OrdinalIgnoreCase)
                ? L.Ui("Somente visualização")
                : L.Ui("Controle total");
            var seenText = record.LastSeenAtUtc.HasValue
                ? L.Ui("Visto: {time}", ("time", record.LastSeenAtUtc.Value.ToLocalTime().ToString("yyyy-MM-dd HH:mm", CultureInfo.InvariantCulture)))
                : L.Ui("Pareado: {time}", ("time", record.CreatedAtUtc.ToLocalTime().ToString("yyyy-MM-dd HH:mm", CultureInfo.InvariantCulture)));
            var activePart = isSessionActive ? $"  ·  [{L.Ui("Sessão ativa")}]" : string.Empty;

            return $"{displayName}{platformPart}  —  {roleLabel}  ·  {seenText}{activePart}";
        }
    }
}
