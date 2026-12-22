using System;
using System.Drawing;
using System.Threading.Tasks;
using System.Windows.Forms;
using Command.Lib;
using Command.Services;

namespace Command
{
    /// <summary>
    /// Janela leve de diagnostico de rede da Bridge (sem exigir privilegios de administrador
    /// para visualizar o estado; elevacao UAC ocorre somente ao clicar em Corrigir firewall).
    /// </summary>
    public sealed class frmNetworkDiagnostics : Form
    {
        private readonly INetworkDiagnosticsService _service;
        private readonly Action? _onFirewallUpdated;

        private readonly Label _overallLabel = new()
        {
            Location = new Point(12, 12),
            Size = new Size(556, 22),
            Font = new Font(SystemFonts.DefaultFont, FontStyle.Bold),
        };

        private readonly ListView _checksList = new()
        {
            Location = new Point(12, 40),
            Size = new Size(556, 195),
            View = View.Details,
            FullRowSelect = true,
            GridLines = true,
        };

        private readonly ListView _adaptersList = new()
        {
            Location = new Point(12, 260),
            Size = new Size(556, 125),
            View = View.Details,
            FullRowSelect = true,
            GridLines = true,
        };

        private readonly Button _refreshButton = new() { Location = new Point(12, 398), Size = new Size(96, 30) };
        private readonly Button _fixFirewallButton = new() { Location = new Point(116, 398), Size = new Size(184, 30) };
        private readonly Button _copySummaryButton = new() { Location = new Point(308, 398), Size = new Size(172, 30) };
        private readonly Button _closeButton = new() { Location = new Point(488, 398), Size = new Size(80, 30) };

        private NetworkDiagnosticsReport? _lastReport;

        public frmNetworkDiagnostics(INetworkDiagnosticsService service, Action? onFirewallUpdated = null)
        {
            _service = service;
            _onFirewallUpdated = onFirewallUpdated;

            Text = L.Ui("Command — Diagnóstico de rede");
            FormBorderStyle = FormBorderStyle.FixedDialog;
            MaximizeBox = false;
            MinimizeBox = false;
            StartPosition = FormStartPosition.CenterScreen;
            ClientSize = new Size(580, 442);

            _overallLabel.Text = L.Ui("Executando diagnóstico de rede…");

            _checksList.Columns.Add(L.Ui("Status"), 72);
            _checksList.Columns.Add(L.Ui("Verificação"), 185);
            _checksList.Columns.Add(L.Ui("Detalhes"), 290);

            var adaptersHeader = new Label
            {
                Text = L.Ui("Adaptadores de rede ativos (IP mascarado):"),
                Location = new Point(12, 240),
                AutoSize = true,
            };

            _adaptersList.Columns.Add(L.Ui("Adaptador"), 210);
            _adaptersList.Columns.Add(L.Ui("Tipo"), 120);
            _adaptersList.Columns.Add(L.Ui("IP"), 130);
            _adaptersList.Columns.Add(L.Ui("Gateway"), 86);

            _refreshButton.Text = L.Ui("Atualizar");
            _refreshButton.Click += async (_, _) => await RunDiagnosticsAsync();

            _fixFirewallButton.Text = L.Ui("Corrigir regras do firewall");
            _fixFirewallButton.Click += async (_, _) => await FixFirewallAsync();

            _copySummaryButton.Text = L.Ui("Copiar resumo de suporte");
            _copySummaryButton.Enabled = false;
            _copySummaryButton.Click += async (_, _) => await CopySupportSummaryAsync();

            _closeButton.Text = L.Ui("Fechar");
            _closeButton.Click += (_, _) => Close();
            AcceptButton = _closeButton;

            Controls.AddRange(new Control[]
            {
                _overallLabel,
                _checksList,
                adaptersHeader,
                _adaptersList,
                _refreshButton,
                _fixFirewallButton,
                _copySummaryButton,
                _closeButton,
            });

            Shown += async (_, _) => await RunDiagnosticsAsync();
        }

        private async Task RunDiagnosticsAsync()
        {
            _refreshButton.Enabled = false;
            _fixFirewallButton.Enabled = false;
            _overallLabel.Text = L.Ui("Executando diagnóstico de rede…");

            try
            {
                var report = await _service.RunAsync();
                if (IsDisposed) return;

                _lastReport = report;
                RenderReport(report);
            }
#pragma warning disable CA1031 // Diagnostics dialog UI boundary
            catch (Exception ex)
            {
                Lib.Log.Debug(ex, "frmNetworkDiagnostics: falha ao executar diagnostico");
                if (IsDisposed) return;
                _overallLabel.Text = L.Ui("Falha ao executar diagnóstico: {error}", ("error", ex.Message));
            }
#pragma warning restore CA1031
            finally
            {
                if (!IsDisposed)
                {
                    _refreshButton.Enabled = true;
                    _fixFirewallButton.Enabled = true;
                    _copySummaryButton.Enabled = _lastReport != null;
                }
            }
        }

        private void RenderReport(NetworkDiagnosticsReport report)
        {
            _overallLabel.Text = report.OverallStatus switch
            {
                "pass" => L.Ui("Status geral: OK — Bridge pronta para conexões na rede local."),
                "warning" => L.Ui("Status geral: AVISO — Alguns itens precisam de atenção."),
                _ => L.Ui("Status geral: FALHA — Verifique os itens abaixo para corrigir a conexão."),
            };

            _checksList.BeginUpdate();
            _checksList.Items.Clear();
            foreach (var check in report.Checks)
            {
                var statusLabel = check.Status switch
                {
                    "pass" => L.Ui("OK"),
                    "warning" => L.Ui("AVISO"),
                    _ => L.Ui("FALHA"),
                };
                var detail = string.IsNullOrWhiteSpace(check.Remediation)
                    ? check.Summary
                    : $"{check.Summary} {check.Remediation}";
                var item = new ListViewItem(new[] { statusLabel, check.Title, detail });
                item.ForeColor = check.Status switch
                {
                    "pass" => Color.DarkGreen,
                    "warning" => Color.DarkGoldenrod,
                    _ => Color.Firebrick,
                };
                _checksList.Items.Add(item);
            }
            _checksList.EndUpdate();

            _adaptersList.BeginUpdate();
            _adaptersList.Items.Clear();
            foreach (var adapter in report.Adapters)
            {
                var typeLabel = adapter.Category switch
                {
                    "physical_lan" => L.Ui("LAN física"),
                    "vpn" => "VPN",
                    _ => L.Ui("Virtual"),
                };
                var gwLabel = adapter.HasGateway ? L.Ui("Sim") : L.Ui("Não");
                _adaptersList.Items.Add(new ListViewItem(new[]
                {
                    adapter.Name,
                    typeLabel,
                    adapter.MaskedIp,
                    gwLabel,
                }));
            }
            _adaptersList.EndUpdate();
        }

        private async Task FixFirewallAsync()
        {
            _fixFirewallButton.Enabled = false;
            var ok = await Task.Run(FirewallSetup.AddRules);
            _onFirewallUpdated?.Invoke();

            if (!IsDisposed)
            {
                MessageBox.Show(
                    this,
                    ok
                        ? L.Ui("Firewall liberado para a rede local.")
                        : L.Ui("O firewall não foi alterado. Você pode tentar de novo pelo menu da bandeja."),
                    Text,
                    MessageBoxButtons.OK,
                    ok ? MessageBoxIcon.Information : MessageBoxIcon.Warning);
                await RunDiagnosticsAsync();
            }
        }

        private async Task CopySupportSummaryAsync()
        {
            var report = _lastReport;
            if (report == null) return;

            _copySummaryButton.Enabled = false;
            try
            {
                var summary = await Task.Run(() => _service.FormatSanitizedSupportSummary(report));
                if (IsDisposed) return;

                Clipboard.SetText(summary);
                MessageBox.Show(
                    this,
                    L.Ui("Resumo sanitizado copiado para a área de transferência."),
                    Text,
                    MessageBoxButtons.OK,
                    MessageBoxIcon.Information);
            }
#pragma warning disable CA1031 // Clipboard UI boundary
            catch (Exception ex)
            {
                Lib.Log.Debug(ex, "frmNetworkDiagnostics: falha ao copiar resumo de suporte");
                if (IsDisposed) return;
                MessageBox.Show(
                    this,
                    L.Ui("Não foi possível copiar o resumo: {error}", ("error", ex.Message)),
                    Text,
                    MessageBoxButtons.OK,
                    MessageBoxIcon.Warning);
            }
#pragma warning restore CA1031
            finally
            {
                if (!IsDisposed)
                {
                    _copySummaryButton.Enabled = _lastReport != null;
                }
            }
        }
    }
}
