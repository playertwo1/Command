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
        private readonly ConnectedDeviceRegistry? _deviceRegistry;
        private readonly ListBox _list = new() { Location = new Point(12, 12), Size = new Size(516, 210) };
        private readonly Button _ringSelected = new() { Location = new Point(12, 230), Size = new Size(145, 28) };
        private readonly Button _revokeSelected = new() { Location = new Point(165, 230), Size = new Size(175, 28) };
        private readonly Button _revokeAll = new() { Location = new Point(348, 230), Size = new Size(180, 28) };
        private readonly Label _emptyHint = new() { Location = new Point(12, 266), Size = new Size(516, 40) };
        private IReadOnlyList<DeviceCredentialRecord> _items = Array.Empty<DeviceCredentialRecord>();

        public frmPairedDevices(
            PairedDeviceCredentialStore store,
            IRemoteControlSessionService? sessionService = null,
            ConnectedDeviceRegistry? deviceRegistry = null)
        {
            _store = store ?? throw new ArgumentNullException(nameof(store));
            _sessionService = sessionService;
            _deviceRegistry = deviceRegistry;

            Text = L.Ui("Command — Dispositivos pareados");
            FormBorderStyle = FormBorderStyle.FixedDialog;
            MaximizeBox = false;
            MinimizeBox = false;
            StartPosition = FormStartPosition.CenterScreen;
            ClientSize = new Size(540, 354);

            _list.SelectedIndexChanged += (_, _) => UpdateButtons();

            _ringSelected.Text = L.Ui("Tocar celular");
            _ringSelected.Click += (_, _) => RingSelected();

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
                _ringSelected,
                _revokeSelected,
                _revokeAll,
                _emptyHint,
                close,
            });

            if (_deviceRegistry is not null)
            {
                _deviceRegistry.StateChanged += OnDeviceRegistryStateChanged;
            }

            Reload();
        }

        protected override void OnFormClosed(FormClosedEventArgs e)
        {
            if (_deviceRegistry is not null)
            {
                _deviceRegistry.StateChanged -= OnDeviceRegistryStateChanged;
            }
            base.OnFormClosed(e);
        }

        private void OnDeviceRegistryStateChanged()
        {
            if (IsDisposed || !IsHandleCreated) return;
            try
            {
                BeginInvoke(Reload);
            }
#pragma warning disable CA1031 // Best-effort WinForms marshal; dialog may be closing
            catch (Exception ex)
            {
                Lib.Log.Debug(ex, "frmPairedDevices: falha ao atualizar lista apos StateChanged");
            }
#pragma warning restore CA1031
        }

        private void Reload()
        {
            var selectedDeviceId = _list.SelectedIndex >= 0 && _list.SelectedIndex < _items.Count
                ? _items[_list.SelectedIndex].DeviceId
                : null;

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
                var restoreIndex = -1;
                for (var i = 0; i < _items.Count; i++)
                {
                    var record = _items[i];
                    var isSessionActive = activeDeviceId is not null &&
                        string.Equals(activeDeviceId, record.DeviceId, StringComparison.OrdinalIgnoreCase);
                    var connectedState = _deviceRegistry?.GetDeviceState(record.DeviceId);
                    _list.Items.Add(FormatDeviceListItem(record, isSessionActive, connectedState));
                    if (selectedDeviceId is not null &&
                        string.Equals(selectedDeviceId, record.DeviceId, StringComparison.OrdinalIgnoreCase))
                    {
                        restoreIndex = i;
                    }
                }

                if (restoreIndex >= 0)
                {
                    _list.SelectedIndex = restoreIndex;
                }
            }

            UpdateButtons();
        }

        private void UpdateButtons()
        {
            var hasItems = _items.Count > 0;
            var hasSelection = hasItems && _list.SelectedIndex >= 0 && _list.SelectedIndex < _items.Count;
            _ringSelected.Enabled = hasSelection;
            _revokeSelected.Enabled = hasSelection;
            _revokeAll.Enabled = hasItems;
        }

        private async void RingSelected()
        {
            if (_list.SelectedIndex < 0 || _list.SelectedIndex >= _items.Count) return;

            var target = _items[_list.SelectedIndex];
            var displayName = PairedDeviceCredentialStore.FormatDisplayName(target);
            _ringSelected.Enabled = false;
            try
            {
                var sent = _deviceRegistry is not null &&
                    await _deviceRegistry.RingDeviceAsync(target.DeviceId);

                if (IsDisposed) return;

                if (sent)
                {
                    MessageBox.Show(
                        this,
                        L.Ui("Alarme enviado para \"{name}\".", ("name", displayName)),
                        Text,
                        MessageBoxButtons.OK,
                        MessageBoxIcon.Information);
                }
                else
                {
                    MessageBox.Show(
                        this,
                        L.Ui("\"{name}\" está offline no momento. Conecte o app Command no celular para tocar o alarme.", ("name", displayName)),
                        Text,
                        MessageBoxButtons.OK,
                        MessageBoxIcon.Warning);
                }
            }
#pragma warning disable CA1031 // UI click boundary for async SignalR ring dispatch
            catch (Exception ex)
            {
                Lib.Log.Warning(ex, "frmPairedDevices: falha ao enviar RingDevice");
                if (!IsDisposed)
                {
                    MessageBox.Show(
                        this,
                        L.Ui("Não foi possível tocar \"{name}\": {error}", ("name", displayName), ("error", ex.Message)),
                        Text,
                        MessageBoxButtons.OK,
                        MessageBoxIcon.Warning);
                }
            }
#pragma warning restore CA1031
            finally
            {
                if (!IsDisposed) UpdateButtons();
            }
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

        internal static string FormatDeviceListItem(
            DeviceCredentialRecord record,
            bool isSessionActive,
            ConnectedDeviceState? connectedState = null)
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
            var batteryPart = string.Empty;
            if (connectedState is not null && connectedState.ActiveConnections > 0)
            {
                batteryPart = connectedState.Battery is { } battery
                    ? battery.IsCharging
                        ? $"  ·  {L.Ui("Bateria: {percent}% (carregando)", ("percent", battery.Percent))}"
                        : $"  ·  {L.Ui("Bateria: {percent}%", ("percent", battery.Percent))}"
                    : $"  ·  [{L.Ui("Conectado")}]";
            }

            return $"{displayName}{platformPart}  —  {roleLabel}  ·  {seenText}{batteryPart}{activePart}";
        }
    }
}
