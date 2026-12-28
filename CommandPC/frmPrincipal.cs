using System;
using System.Diagnostics;
using System.IO;
using System.Windows.Forms;
using Microsoft.Win32;
using Command.Lib;

namespace Command
{
    /// <summary>
    /// Janela invisível que serve apenas de host para o ícone de bandeja (NotifyIcon).
    /// O Command roda como app de bandeja: o servidor web sobe em paralelo (ver Program.cs)
    /// e o usuário interage pelo menu do ícone. Não há janela visível.
    /// </summary>
    public partial class frmPrincipal : Form
    {
        private const string RunKey = @"Software\Microsoft\Windows\CurrentVersion\Run";
        private const string AppRunName = "Command";
        private const string WebUrl = "http://localhost:4787/";

        private ToolStripMenuItem _autoStartItem = null!;
        private ToolStripMenuItem _sendToItem = null!;
        private ToolStripMenuItem _firewallItem = null!;
        private ToolStripMenuItem _updateItem = null!;
        private ToolStripMenuItem _endRemoteControlItem = null!;
        private ToolStripMenuItem _phoneBatteryItem = null!;
        private ToolStripMenuItem _ringPhoneItem = null!;
        private ToolStripMenuItem _pauseNotificationsItem = null!;
        private ToolStripMenuItem _allowScriptsItem = null!;
        private ToolStripMenuItem _usbToggleItem = null!;
        private ToolStripMenuItem _usbStatusItem = null!;
        private Services.IUsbBridgeService? _usbBridgeSubscribed;
        private RemoteKeyboardTypingForm? _remoteKeyboardForm;
        private ToolStripMenuItem _phoneMediaMenu = null!;
        private ToolStripMenuItem _phoneMediaNowPlayingItem = null!;
        private Services.IPhoneMediaBridgeService? _phoneMediaSubscribed;

        public frmPrincipal()
        {
            InitializeComponent();

            var appIcon = System.Drawing.Icon.ExtractAssociatedIcon(Application.ExecutablePath)
                ?? System.Drawing.SystemIcons.Application;
            Icon = appIcon;
            ntiTray.Icon = appIcon;

            // Nunca aparece na barra de tarefas nem como janela; só o ícone de bandeja.
            ShowInTaskbar = false;
            BuildTrayMenu();
            ntiTray.Visible = true;
        }

        // A janela nunca é exibida, mas o handle precisa existir para o message loop
        // (e o ícone de bandeja) continuarem vivos. Sem CreateHandle, o Application.Run
        // encerraria de imediato por não haver janela principal realizada.
        protected override void SetVisibleCore(bool value)
        {
            if (!IsHandleCreated) CreateHandle();
            base.SetVisibleCore(false);
        }

        protected override void OnHandleCreated(EventArgs e)
        {
            base.OnHandleCreated(e);
            ntiTray.ShowBalloonTip(3000, "Command",
                L.Ui("Rodando na bandeja — servidor em {url}", ("url", WebUrl)), ToolTipIcon.Info);

            if (Program.FirstRunAfterInstall)
                BeginInvoke(FirstRunSetup);

            Program.Updater.UpdateReady += version => BeginInvoke(() => OnUpdateReady(version));
            Program.Updater.StartBackgroundChecks(_updateCts.Token);

            Services.RemoteControlSessionService.Shared.SessionChanged += session =>
            {
                if (IsDisposed || !IsHandleCreated) return;
                try
                {
                    BeginInvoke(() =>
                    {
                        if (session != null)
                        {
                            _endRemoteControlItem.Text = L.Ui("Encerrar controle remoto ({device})", ("device", session.DeviceId));
                            _endRemoteControlItem.Visible = true;
                            ntiTray.ShowBalloonTip(3000, "Command",
                                L.Ui("Controle remoto ativo pelo dispositivo {device}.", ("device", session.DeviceId)), ToolTipIcon.Info);
                        }
                        else
                        {
                            _endRemoteControlItem.Visible = false;
                        }
                    });
                }
#pragma warning disable CA1031 // Best-effort WinForms tray marshal; form may be disposing
                catch (Exception ex)
                {
                    Lib.Log.Debug(ex, "Tray: falha ao atualizar menu de controle remoto na UI");
                }
#pragma warning restore CA1031
            };

            Services.ConnectedDeviceRegistry.Shared.StateChanged += OnConnectedDevicesChanged;
            UpdatePhoneStatusUi();
            AttachUsbBridgeService();
            AttachPhoneMediaBridgeService();
        }

        private void OnConnectedDevicesChanged()
        {
            if (IsDisposed || !IsHandleCreated) return;
            try
            {
                BeginInvoke(UpdatePhoneStatusUi);
            }
#pragma warning disable CA1031 // Best-effort WinForms tray marshal; form may be disposing
            catch (Exception ex)
            {
                Lib.Log.Debug(ex, "Tray: falha ao atualizar status do celular conectado na UI");
            }
#pragma warning restore CA1031
        }

        private void UpdatePhoneStatusUi()
        {
            if (IsDisposed || _phoneBatteryItem == null || _ringPhoneItem == null) return;

            var connected = Services.ConnectedDeviceRegistry.Shared.GetConnectedDevices();
            if (connected.Count == 0)
            {
                _phoneBatteryItem.Visible = false;
                _ringPhoneItem.Text = L.Ui("Tocar celular");
                ntiTray.Text = FormatTrayTooltip(deviceName: null, battery: null);
                return;
            }

            var primary = connected[0];
            var deviceName = ResolvePairedDeviceName(primary.DeviceId);
            if (primary.Battery is { } battery)
            {
                _phoneBatteryItem.Text = battery.IsCharging
                    ? L.Ui("Celular ({name}): {percent}% (carregando)", ("name", deviceName), ("percent", battery.Percent))
                    : L.Ui("Celular ({name}): {percent}%", ("name", deviceName), ("percent", battery.Percent));
            }
            else
            {
                _phoneBatteryItem.Text = L.Ui("Celular conectado: {name}", ("name", deviceName));
            }

            _phoneBatteryItem.Visible = true;
            _ringPhoneItem.Text = L.Ui("Tocar celular ({name})", ("name", deviceName));
            ntiTray.Text = FormatTrayTooltip(deviceName, primary.Battery);
        }

        private static string ResolvePairedDeviceName(string deviceId)
        {
            if (Auth.PairedDeviceCredentialStore.Shared.TryGetById(deviceId, out var record) && record is not null)
            {
                return Auth.PairedDeviceCredentialStore.FormatDisplayName(record);
            }

            return deviceId;
        }

        internal static string FormatTrayTooltip(string? deviceName, Services.PhoneBatterySnapshot? battery)
        {
            const int MaxNotifyIconTextLength = 63;
            string tooltip;
            if (string.IsNullOrWhiteSpace(deviceName))
            {
                tooltip = "Command";
            }
            else if (battery is not null)
            {
                var chargingSuffix = battery.IsCharging ? $" ({L.Ui("carregando")})" : string.Empty;
                tooltip = $"Command — {deviceName.Trim()}: {battery.Percent}%{chargingSuffix}";
            }
            else
            {
                tooltip = $"Command — {deviceName.Trim()}";
            }

            return tooltip.Length <= MaxNotifyIconTextLength
                ? tooltip
                : string.Concat(tooltip.AsSpan(0, MaxNotifyIconTextLength - 1), "…");
        }

        private async void OnRingPhoneClick()
        {
            var connected = Services.ConnectedDeviceRegistry.Shared.GetConnectedDevices();
            if (connected.Count == 0)
            {
                ntiTray.ShowBalloonTip(3000, "Command",
                    L.Ui("Nenhum celular conectado no momento."), ToolTipIcon.Warning);
                return;
            }

            var target = connected[0];
            var deviceName = ResolvePairedDeviceName(target.DeviceId);
            try
            {
                var sent = await Services.ConnectedDeviceRegistry.Shared.RingDeviceAsync(target.DeviceId);
                if (IsDisposed) return;

                if (sent)
                {
                    ntiTray.ShowBalloonTip(3000, "Command",
                        L.Ui("Alarme enviado para \"{name}\".", ("name", deviceName)), ToolTipIcon.Info);
                }
                else
                {
                    ntiTray.ShowBalloonTip(3000, "Command",
                        L.Ui("\"{name}\" está offline no momento.", ("name", deviceName)), ToolTipIcon.Warning);
                }
            }
#pragma warning disable CA1031 // Best-effort tray click boundary for async ring dispatch
            catch (Exception ex)
            {
                Lib.Log.Warning(ex, "Tray: falha ao tocar celular conectado");
                if (!IsDisposed)
                {
                    ntiTray.ShowBalloonTip(4000, "Command",
                        L.Ui("Não foi possível tocar \"{name}\": {error}", ("name", deviceName), ("error", ex.Message)),
                        ToolTipIcon.Warning);
                }
            }
#pragma warning restore CA1031
        }

        private readonly System.Threading.CancellationTokenSource _updateCts = new();

        /// <summary>
        /// Logo depois de instalar: liga o "Iniciar com o Windows" (o deck precisa do PC
        /// ligado e o usuario quase sempre quer isso), oferece liberar o firewall e abre
        /// o pareamento QR automaticamente se ainda não houver dispositivo pareado.
        /// </summary>
        private void FirstRunSetup()
        {
            SetAutoStart(true);
            _autoStartItem.Checked = true;

            if (Lib.SendToShortcutManager.SetEnabled(true))
                _sendToItem.Checked = true;

            PromptLegacyMigrationIfAvailable(showWhenNoData: false);

            if (!Lib.FirewallSetup.RulesExist())
            {
                var answer = MessageBox.Show(
                    L.Ui("Para o celular encontrar e conectar no Command, o Firewall do Windows precisa liberar as portas {tcp} (TCP) e {udp} (UDP), só para a sua rede local.\n\nLiberar agora? O Windows vai pedir permissão de administrador.",
                        ("tcp", Lib.PairingInfo.Port), ("udp", Lib.FirewallSetup.DiscoveryPort)),
                    "Command", MessageBoxButtons.YesNo, MessageBoxIcon.Question);
                if (answer == DialogResult.Yes) AllowFirewall();
            }

            if (ShouldAutoOpenPairing(Program.FirstRunAfterInstall, Auth.PairedDeviceCredentialStore.Shared))
                ShowPairingDialog();
        }

        internal static bool ShouldAutoOpenPairing(
            bool firstRunAfterInstall,
            Auth.PairedDeviceCredentialStore credentialStore) =>
            firstRunAfterInstall && !credentialStore.HasPairedDevices();

        private void ShowPairingDialog()
        {
            using var f = new frmPairing();
            f.ShowDialog();
        }

        private void ShowRemoteKeyboardTypingWindow()
        {
            if (_remoteKeyboardForm != null && !_remoteKeyboardForm.IsDisposed)
            {
                _remoteKeyboardForm.BringToFront();
                _remoteKeyboardForm.Activate();
                return;
            }

            var service = Program.HostServices?.GetService(typeof(Services.IRemoteKeyboardService))
                as Services.IRemoteKeyboardService;
            if (service == null)
            {
                ntiTray.ShowBalloonTip(4000, "Command",
                    L.Ui("Serviço de teclado remoto ainda está inicializando. Tente novamente em instantes."),
                    ToolTipIcon.Warning);
                return;
            }

            _remoteKeyboardForm = new RemoteKeyboardTypingForm(service);
            _remoteKeyboardForm.FormClosed += (_, _) => _remoteKeyboardForm = null;
            _remoteKeyboardForm.Show();
            _remoteKeyboardForm.Activate();
        }

        private void PromptLegacyMigrationIfAvailable(bool showWhenNoData)
        {
            try
            {
                var migrationService = new Services.LegacyDataMigrationService(
                    Microsoft.Extensions.Logging.Abstractions.NullLogger<Services.LegacyDataMigrationService>.Instance);
                var plan = migrationService.BuildPlan();
                if (!plan.HasLegacyData)
                {
                    if (showWhenNoData)
                    {
                        MessageBox.Show(
                            L.Ui("Nenhum dado ou perfil da versão anterior foi encontrado neste computador."),
                            "Command - Migração de Dados", MessageBoxButtons.OK, MessageBoxIcon.Information);
                    }
                    return;
                }

                var answer = MessageBox.Show(
                    L.Ui("Foram encontrados dados de perfis e configurações da versão anterior no seu computador ({count} arquivo(s)).\n\nDeseja migrar esses dados com segurança para o Command?\n\nOs arquivos originais serão preservados intactos.", ("count", plan.Candidates.Count.ToString())),
                    "Command - Migração de Dados", MessageBoxButtons.YesNo, MessageBoxIcon.Question);

                if (answer == DialogResult.Yes)
                {
                    var result = migrationService.ExecuteMigrationAsync(explicitConsent: true).GetAwaiter().GetResult();
                    if (result.Success)
                    {
                        ntiTray.ShowBalloonTip(5000, "Command",
                            L.Ui("Migração concluída com sucesso ({migrated} arquivo(s) migrado(s)).", ("migrated", result.MigratedCount.ToString())),
                            ToolTipIcon.Info);
                    }
                    else
                    {
                        ntiTray.ShowBalloonTip(5000, "Command",
                            L.Ui("A migração teve {failed} falha(s). Os dados originais foram mantidos intactos.", ("failed", result.FailedCount.ToString())),
                            ToolTipIcon.Warning);
                    }
                }
            }
#pragma warning disable CA1031 // Best-effort legacy migration check on startup
            catch (Exception ex)
            {
                Lib.Log.Warning($"Erro ao verificar dados legados para migração: {ex.Message}");
            }
#pragma warning restore CA1031
        }

        private void AllowFirewall()
        {
            if (Lib.FirewallSetup.AddRules())
                ntiTray.ShowBalloonTip(3000, "Command", L.Ui("Firewall liberado para a rede local."), ToolTipIcon.Info);
            else
                ntiTray.ShowBalloonTip(5000, "Command",
                    L.Ui("O firewall não foi alterado. Você pode tentar de novo pelo menu da bandeja."), ToolTipIcon.Warning);
            _firewallItem.Checked = Lib.FirewallSetup.RulesExist();
        }

        private void OnUpdateReady(string version)
        {
            _updateItem.Text = L.Ui("Reiniciar para atualizar (v{version})", ("version", version));
            ntiTray.ShowBalloonTip(5000, "Command",
                L.Ui("A versão {version} foi baixada e entra na próxima vez que o Command abrir. Para atualizar agora, use o menu da bandeja.",
                    ("version", version)), ToolTipIcon.Info);
        }

        private async void OnUpdateClick()
        {
            var updater = Program.Updater;
            if (!updater.IsInstalled)
            {
                OpenUrl(Lib.AppUpdater.RepoUrl + "/releases/latest");
                return;
            }
            if (!updater.IsUpdateFeedConfigured)
            {
                ntiTray.ShowBalloonTip(5000, "Command",
                    L.Ui("Atualizações remotas estão desativadas neste instalador piloto."), ToolTipIcon.Info);
                return;
            }
            if (updater.PendingVersion != null)
            {
                updater.ApplyAndRestart();
                return;
            }

            _updateItem.Enabled = false;
            _updateItem.Text = L.Ui("Procurando atualização…");
            var version = await updater.CheckAndDownloadAsync();
            _updateItem.Enabled = true;
            if (version == null)
            {
                _updateItem.Text = L.Ui("Procurar atualização");
                ntiTray.ShowBalloonTip(3000, "Command",
                    L.Ui("Você está na versão mais recente ({version}).", ("version", updater.CurrentVersion)), ToolTipIcon.Info);
            }
        }

        private void BuildTrayMenu()
        {
            var menu = new ContextMenuStrip();

            var openItem = new ToolStripMenuItem(L.Ui("Abrir no navegador"));
            openItem.Click += (_, _) => OpenWebUi();

            var messagesItem = new ToolStripMenuItem(L.Ui("Mensagens (SMS)"));
            messagesItem.Click += (_, _) => OpenUrl(WebUrl + "#/messages");

            var pairItem = new ToolStripMenuItem(L.Ui("Parear dispositivo (QR)…"));
            pairItem.Click += (_, _) => ShowPairingDialog();

            var pairedDevicesItem = new ToolStripMenuItem(L.Ui("Dispositivos pareados…"));
            pairedDevicesItem.Click += (_, _) =>
            {
                using var f = new frmPairedDevices(
                    Auth.PairedDeviceCredentialStore.Shared,
                    Services.RemoteControlSessionService.Shared,
                    Services.ConnectedDeviceRegistry.Shared);
                f.ShowDialog();
            };

            _phoneBatteryItem = new ToolStripMenuItem(L.Ui("Celular conectado"))
            {
                Enabled = false,
                Visible = false,
            };

            _ringPhoneItem = new ToolStripMenuItem(L.Ui("Tocar celular"));
            _ringPhoneItem.Click += (_, _) => OnRingPhoneClick();

            var remoteKeyboardItem = new ToolStripMenuItem(L.Ui("Digitar no celular (Teclado remoto)…"));
            remoteKeyboardItem.Click += (_, _) => ShowRemoteKeyboardTypingWindow();

            _phoneMediaMenu = new ToolStripMenuItem(L.Ui("Mídia do celular"))
            {
                Visible = false,
            };
            _phoneMediaNowPlayingItem = new ToolStripMenuItem(L.Ui("Nenhuma mídia ativa no celular"))
            {
                Enabled = false,
            };
            var phoneMediaPlayPause = new ToolStripMenuItem(L.Ui("Reproduzir / Pausar"));
            phoneMediaPlayPause.Click += (_, _) => _ = SendPhoneMediaCommandFromTrayAsync("play_pause");
            var phoneMediaNext = new ToolStripMenuItem(L.Ui("Próxima faixa"));
            phoneMediaNext.Click += (_, _) => _ = SendPhoneMediaCommandFromTrayAsync("next");
            var phoneMediaPrev = new ToolStripMenuItem(L.Ui("Faixa anterior"));
            phoneMediaPrev.Click += (_, _) => _ = SendPhoneMediaCommandFromTrayAsync("previous");
            _phoneMediaMenu.DropDownItems.Add(_phoneMediaNowPlayingItem);
            _phoneMediaMenu.DropDownItems.Add(new ToolStripSeparator());
            _phoneMediaMenu.DropDownItems.Add(phoneMediaPlayPause);
            _phoneMediaMenu.DropDownItems.Add(phoneMediaNext);
            _phoneMediaMenu.DropDownItems.Add(phoneMediaPrev);
            _phoneMediaMenu.DropDownOpening += (_, _) => AttachPhoneMediaBridgeService();

            var foldersItem = new ToolStripMenuItem(L.Ui("Pastas de destino…"));
            foldersItem.Click += (_, _) =>
            {
                using var f = new frmDestinations(Services.DestinationFolderStore.Shared);
                f.ShowDialog();
            };

            var sendFileItem = new ToolStripMenuItem(L.Ui("Enviar arquivos para o celular…"));
            sendFileItem.Click += (_, _) => _ = SendFileToPhoneAsync();

            var sendUrlItem = new ToolStripMenuItem(L.Ui("Enviar URL da área de transferência"));
            sendUrlItem.Click += (_, _) => _ = SendClipboardUrlToPhoneAsync();

            _endRemoteControlItem = new ToolStripMenuItem(L.Ui("Encerrar controle remoto"))
            {
                Visible = false,
            };
            _endRemoteControlItem.Click += (_, _) =>
            {
                Services.RemoteControlSessionService.Shared.ForceEndSession("TerminatedFromTray");
            };

            _pauseNotificationsItem = new ToolStripMenuItem(L.Ui("Pausar notificações do celular"))
            {
                CheckOnClick = true,
                Checked = Services.NotificationMirrorService.Shared.IsPaused,
            };
            _pauseNotificationsItem.Click += (_, _) =>
            {
                Services.NotificationMirrorService.Shared.SetPaused(_pauseNotificationsItem.Checked);
            };
            Services.NotificationMirrorService.Shared.PauseChanged += OnNotificationMirrorPauseChanged;

            _allowScriptsItem = new ToolStripMenuItem(L.Ui("Permitir execução de scripts"))
            {
                Checked = Services.SecurityPolicyService.Shared.ScriptsEnabled,
            };
            _allowScriptsItem.Click += (_, _) => OnToggleAllowScripts();
            Services.SecurityPolicyService.Shared.ScriptsPolicyChanged += OnScriptsPolicyChanged;

            _autoStartItem = new ToolStripMenuItem(L.Ui("Iniciar com o Windows"))
            {
                CheckOnClick = true,
                Checked = IsAutoStartEnabled(),
            };
            _autoStartItem.Click += (_, _) => SetAutoStart(_autoStartItem.Checked);

            _sendToItem = new ToolStripMenuItem(L.Ui("Adicionar ao menu \"Enviar para\" do Windows"))
            {
                CheckOnClick = true,
                Checked = Lib.SendToShortcutManager.IsEnabled(),
            };
            _sendToItem.Click += (_, _) => SetSendToShortcut(_sendToItem.Checked);

            _firewallItem = new ToolStripMenuItem(L.Ui("Liberar no firewall (rede local)"))
            {
                Checked = Lib.FirewallSetup.RulesExist(),
            };
            _firewallItem.Click += (_, _) => AllowFirewall();

            var usbMenu = new ToolStripMenuItem(L.Ui("Modo USB (ADB)"));
            _usbToggleItem = new ToolStripMenuItem(L.Ui("Ativar ponte USB (porta {port})", ("port", Lib.PairingInfo.UsbControlPort)))
            {
                Checked = false,
            };
            _usbToggleItem.Click += (_, _) => _ = ToggleUsbBridgeAsync();

            _usbStatusItem = new ToolStripMenuItem(L.Ui("USB: desativado"))
            {
                Enabled = false,
            };

            var selectAdbItem = new ToolStripMenuItem(L.Ui("Selecionar adb.exe…"));
            selectAdbItem.Click += (_, _) => _ = SelectCustomAdbPathAsync();

            usbMenu.DropDownItems.Add(_usbToggleItem);
            usbMenu.DropDownItems.Add(_usbStatusItem);
            usbMenu.DropDownItems.Add(new ToolStripSeparator());
            usbMenu.DropDownItems.Add(selectAdbItem);
            usbMenu.DropDownOpening += (_, _) => AttachUsbBridgeService();

            var diagnosticsItem = new ToolStripMenuItem(L.Ui("Diagnóstico de rede…"));
            diagnosticsItem.Click += (_, _) => ShowNetworkDiagnosticsDialog();

            var logsItem = new ToolStripMenuItem(L.Ui("Abrir logs da Bridge"));
            logsItem.Click += (_, _) => OpenBridgeLogs();

            var migrateItem = new ToolStripMenuItem(L.Ui("Migrar dados da versão anterior…"));
            migrateItem.Click += (_, _) => PromptLegacyMigrationIfAvailable(showWhenNoData: true);

            // O piloto não consulta um feed privado. Builds de desenvolvimento abrem a página Command.
            var version = Program.Updater.CurrentVersion;
            var versionItem = new ToolStripMenuItem(version != null
                ? L.Ui("Command v{version}", ("version", version))
                : L.Ui("Command (sem instalador)"))
            {
                Enabled = false,
            };
            var hasUpdateFeed = Program.Updater.IsUpdateFeedConfigured;
            var isInstalled = Program.Updater.IsInstalled;
            _updateItem = new ToolStripMenuItem(isInstalled
                ? hasUpdateFeed ? L.Ui("Procurar atualização") : L.Ui("Atualizações desativadas neste piloto")
                : L.Ui("Ver releases do Command"))
            {
                Enabled = !isInstalled || hasUpdateFeed,
            };
            _updateItem.Click += (_, _) => OnUpdateClick();

            var exitItem = new ToolStripMenuItem(L.Ui("Sair"));
            exitItem.Click += (_, _) => Application.Exit();

            menu.Items.Add(openItem);
            menu.Items.Add(messagesItem);
            menu.Items.Add(pairItem);
            menu.Items.Add(pairedDevicesItem);
            menu.Items.Add(_phoneBatteryItem);
            menu.Items.Add(_ringPhoneItem);
            menu.Items.Add(_phoneMediaMenu);
            menu.Items.Add(remoteKeyboardItem);
            menu.Items.Add(foldersItem);
            menu.Items.Add(new ToolStripSeparator());
            menu.Items.Add(sendFileItem);
            menu.Items.Add(sendUrlItem);
            menu.Items.Add(new ToolStripSeparator());
            menu.Items.Add(_endRemoteControlItem);
            menu.Items.Add(_pauseNotificationsItem);
            menu.Items.Add(_allowScriptsItem);
            menu.Items.Add(_autoStartItem);
            menu.Items.Add(_sendToItem);
            menu.Items.Add(_firewallItem);
            menu.Items.Add(usbMenu);
            menu.Items.Add(diagnosticsItem);
            menu.Items.Add(logsItem);
            menu.Items.Add(migrateItem);
            menu.Items.Add(new ToolStripSeparator());
            menu.Items.Add(versionItem);
            menu.Items.Add(_updateItem);
            menu.Items.Add(new ToolStripSeparator());
            menu.Items.Add(exitItem);

            ntiTray.ContextMenuStrip = menu;
            ntiTray.DoubleClick += (_, _) => OpenWebUi();
        }

        private void AttachUsbBridgeService()
        {
            if (IsDisposed) return;

            var service = Program.HostServices?.GetService(typeof(Services.IUsbBridgeService)) as Services.IUsbBridgeService;
            if (service == null) return;

            if (!ReferenceEquals(_usbBridgeSubscribed, service))
            {
                if (_usbBridgeSubscribed != null)
                {
                    _usbBridgeSubscribed.StateChanged -= OnUsbBridgeStateChanged;
                }

                _usbBridgeSubscribed = service;
                _usbBridgeSubscribed.StateChanged += OnUsbBridgeStateChanged;
            }

            UpdateUsbBridgeUi(service.GetStatus());
        }

        private void AttachPhoneMediaBridgeService()
        {
            if (IsDisposed) return;

            var service = Program.HostServices?.GetService(typeof(Services.IPhoneMediaBridgeService))
                as Services.IPhoneMediaBridgeService;
            if (service == null) return;

            if (!ReferenceEquals(_phoneMediaSubscribed, service))
            {
                if (_phoneMediaSubscribed != null)
                {
                    _phoneMediaSubscribed.StateChanged -= OnPhoneMediaStateChanged;
                }

                _phoneMediaSubscribed = service;
                _phoneMediaSubscribed.StateChanged += OnPhoneMediaStateChanged;
            }

            UpdatePhoneMediaUi(service.GetCurrentState());
        }

        private void OnPhoneMediaStateChanged(Models.PhoneMediaStateDto? state)
        {
            if (IsDisposed || !IsHandleCreated) return;
            try
            {
                BeginInvoke(() => UpdatePhoneMediaUi(state));
            }
#pragma warning disable CA1031 // Best-effort WinForms tray marshal; form may be disposing
            catch (Exception ex)
            {
                Lib.Log.Debug(ex, "Tray: falha ao atualizar mídia do celular na UI");
            }
#pragma warning restore CA1031
        }

        private void UpdatePhoneMediaUi(Models.PhoneMediaStateDto? state)
        {
            if (IsDisposed || _phoneMediaMenu == null || _phoneMediaNowPlayingItem == null) return;

            if (state == null)
            {
                _phoneMediaMenu.Visible = false;
                _phoneMediaNowPlayingItem.Text = L.Ui("Nenhuma mídia ativa no celular");
                return;
            }

            var label = string.IsNullOrWhiteSpace(state.Artist)
                ? (state.Title ?? state.AppName ?? L.Ui("Mídia do celular"))
                : $"{state.Title ?? state.AppName} — {state.Artist}";
            if (label.Length > 56) label = string.Concat(label.AsSpan(0, 55), "…");

            _phoneMediaNowPlayingItem.Text = label;
            _phoneMediaMenu.Visible = true;
        }

        private async System.Threading.Tasks.Task SendPhoneMediaCommandFromTrayAsync(string command)
        {
            AttachPhoneMediaBridgeService();
            var service = _phoneMediaSubscribed;
            if (service == null) return;
            try
            {
                await service.SendCommandAsync(command);
            }
#pragma warning disable CA1031 // Best-effort tray click boundary for phone media command
            catch (Exception ex)
            {
                Lib.Log.Debug(ex, "Tray: falha ao enviar comando de mídia do celular");
            }
#pragma warning restore CA1031
        }

        private void OnUsbBridgeStateChanged(Services.UsbBridgeStatus status)
        {
            if (IsDisposed || !IsHandleCreated) return;
            try
            {
                BeginInvoke(() => UpdateUsbBridgeUi(status));
            }
#pragma warning disable CA1031 // Best-effort WinForms tray marshal; form may be disposing
            catch (Exception ex)
            {
                Lib.Log.Debug(ex, "Tray: falha ao atualizar status USB na UI");
            }
#pragma warning restore CA1031
        }

        private void UpdateUsbBridgeUi(Services.UsbBridgeStatus status)
        {
            if (IsDisposed || _usbToggleItem == null || _usbStatusItem == null) return;

            _usbToggleItem.Checked = status.Enabled;
            _usbStatusItem.Text = FormatUsbStatusText(status);
        }

        internal static string FormatUsbStatusText(Services.UsbBridgeStatus status) =>
            Services.UsbBridgeService.FormatStatusText(status);

        private async System.Threading.Tasks.Task ToggleUsbBridgeAsync()
        {
            AttachUsbBridgeService();
            var service = _usbBridgeSubscribed;
            if (service == null)
            {
                ntiTray.ShowBalloonTip(4000, "Command",
                    L.Ui("Serviço USB ainda está inicializando. Tente novamente em instantes."), ToolTipIcon.Warning);
                return;
            }

            var targetEnabled = !service.GetStatus().Enabled;
            try
            {
                var next = await service.SetEnabledAsync(targetEnabled);
                if (IsDisposed) return;
                UpdateUsbBridgeUi(next);

                if (targetEnabled && !next.AdbAvailable)
                {
                    MessageBox.Show(
                        L.Ui("O modo USB está ativo, mas o adb.exe não foi encontrado.\n\n1. Ative a Depuração USB nas Opções do desenvolvedor do Android.\n2. Instale o Android Platform-Tools (adb.exe) no PC ou escolha o executável em \"Selecionar adb.exe…\".\n\nO Command não baixa o adb.exe automaticamente."),
                        "Command — USB (ADB)",
                        MessageBoxButtons.OK,
                        MessageBoxIcon.Information);
                }
                else if (!targetEnabled)
                {
                    ntiTray.ShowBalloonTip(3000, "Command",
                        L.Ui("Ponte USB desativada e encaminhamento ADB removido."), ToolTipIcon.Info);
                }
            }
#pragma warning disable CA1031 // Best-effort tray click boundary for USB toggle
            catch (Exception ex)
            {
                Lib.Log.Warning(ex, "Tray: falha ao alternar modo USB");
            }
#pragma warning restore CA1031
        }

        private async System.Threading.Tasks.Task SelectCustomAdbPathAsync()
        {
            AttachUsbBridgeService();
            var service = _usbBridgeSubscribed;
            if (service == null)
            {
                ntiTray.ShowBalloonTip(4000, "Command",
                    L.Ui("Serviço USB ainda está inicializando. Tente novamente em instantes."), ToolTipIcon.Warning);
                return;
            }

            using var dialog = new OpenFileDialog
            {
                Title = L.Ui("Selecionar executável do ADB (adb.exe)"),
                Filter = "ADB (adb.exe)|adb.exe",
                CheckFileExists = true,
                Multiselect = false,
            };

            if (dialog.ShowDialog() != DialogResult.OK || string.IsNullOrWhiteSpace(dialog.FileName))
                return;

            try
            {
                var next = await service.SetCustomAdbPathAsync(dialog.FileName);
                if (!IsDisposed)
                {
                    UpdateUsbBridgeUi(next);
                }
            }
#pragma warning disable CA1031 // Best-effort tray click boundary for selecting adb.exe
            catch (Exception ex)
            {
                Lib.Log.Warning(ex, "Tray: falha ao configurar caminho do adb.exe");
            }
#pragma warning restore CA1031
        }

        private async System.Threading.Tasks.Task SendFileToPhoneAsync()
        {
            using var dialog = new OpenFileDialog
            {
                Title = L.Ui("Enviar arquivos para o celular"),
                CheckFileExists = true,
                Multiselect = true,
            };

            if (dialog.ShowDialog() != DialogResult.OK || dialog.FileNames.Length == 0)
                return;

            var sharePush = Program.HostServices?.GetService(typeof(Services.ISharePushService)) as Services.ISharePushService;
            if (sharePush is null)
            {
                ntiTray.ShowBalloonTip(4000, "Command",
                    L.Ui("Serviço de envio para o celular ainda não está pronto."), ToolTipIcon.Warning);
                return;
            }

            try
            {
                var result = await sharePush.PushFilesAsync(dialog.FileNames);
                ShowBatchPushBalloon(result);
            }
#pragma warning disable CA1031 // WinForms tray UI boundary
            catch (Exception ex)
            {
                Lib.Log.Warning($"Falha ao enviar arquivo(s) para o celular: {ex.Message}");
                ntiTray.ShowBalloonTip(5000, "Command",
                    L.Ui("Não foi possível enviar os arquivos para o celular."), ToolTipIcon.Error);
            }
#pragma warning restore CA1031
        }

        internal void NotifyExternalSharePushBatch(Models.SharePushBatchResult result)
        {
            if (IsDisposed || !IsHandleCreated) return;
            try
            {
                BeginInvoke(() => ShowBatchPushBalloon(result));
            }
#pragma warning disable CA1031 // Best-effort WinForms tray marshal; form may be disposing
            catch (Exception ex)
            {
                Lib.Log.Debug(ex, "Tray: falha ao exibir balão de confirmação de envio em lote");
            }
#pragma warning restore CA1031
        }

        private void ShowBatchPushBalloon(Models.SharePushBatchResult result)
        {
            if (IsDisposed) return;

            if (result.Success && result.Payload is not null)
            {
                string message;
                if (string.Equals(result.Payload.Kind, "file_batch", StringComparison.OrdinalIgnoreCase))
                {
                    int sentCount = result.Payload.Files?.Count ?? 0;
                    message = result.Errors.Count > 0
                        ? L.Ui("{sent} arquivos enviados para o celular ({failed} ignorado(s)).",
                            ("sent", sentCount), ("failed", result.Errors.Count))
                        : L.Ui("{count} arquivos enviados para o celular.", ("count", sentCount));
                }
                else
                {
                    message = result.Errors.Count > 0
                        ? L.Ui("Arquivo \"{file}\" enviado para o celular ({failed} ignorado(s)).",
                            ("file", result.Payload.FileName), ("failed", result.Errors.Count))
                        : L.Ui("Arquivo \"{file}\" enviado para o celular.", ("file", result.Payload.FileName));
                }

                ntiTray.ShowBalloonTip(4000, "Command", message,
                    result.Errors.Count > 0 ? ToolTipIcon.Warning : ToolTipIcon.Info);
            }
            else
            {
                ntiTray.ShowBalloonTip(5000, "Command",
                    string.IsNullOrWhiteSpace(result.ErrorMessage)
                        ? L.Ui("Não foi possível enviar os arquivos para o celular.")
                        : result.ErrorMessage,
                    ToolTipIcon.Warning);
            }
        }

        private void SetSendToShortcut(bool enable)
        {
            if (!Lib.SendToShortcutManager.SetEnabled(enable))
            {
                _sendToItem.Checked = Lib.SendToShortcutManager.IsEnabled();
                ntiTray.ShowBalloonTip(4000, "Command",
                    L.Ui("Não foi possível atualizar o atalho no menu \"Enviar para\"."), ToolTipIcon.Warning);
            }
        }

        private async System.Threading.Tasks.Task SendClipboardUrlToPhoneAsync()
        {
            string? rawText = null;
            try
            {
                if (Clipboard.ContainsText())
                    rawText = Clipboard.GetText()?.Trim();
            }
#pragma warning disable CA1031 // Clipboard access may fail if locked by another process
            catch (Exception ex)
            {
                Lib.Log.Warning($"Falha ao ler área de transferência: {ex.Message}");
            }
#pragma warning restore CA1031

            if (string.IsNullOrWhiteSpace(rawText))
            {
                ntiTray.ShowBalloonTip(4000, "Command",
                    L.Ui("A área de transferência não contém um link http/https."), ToolTipIcon.Warning);
                return;
            }

            var sharePush = Program.HostServices?.GetService(typeof(Services.ISharePushService)) as Services.ISharePushService;
            if (sharePush is null)
            {
                ntiTray.ShowBalloonTip(4000, "Command",
                    L.Ui("Serviço de envio para o celular ainda não está pronto."), ToolTipIcon.Warning);
                return;
            }

            try
            {
                var result = await sharePush.PushUrlAsync(rawText);
                if (result.Success && result.Payload is not null)
                {
                    ntiTray.ShowBalloonTip(4000, "Command",
                        L.Ui("Link enviado para o celular."), ToolTipIcon.Info);
                }
                else
                {
                    ntiTray.ShowBalloonTip(5000, "Command",
                        result.ErrorMessage, ToolTipIcon.Warning);
                }
            }
#pragma warning disable CA1031 // WinForms tray UI boundary
            catch (Exception ex)
            {
                Lib.Log.Warning($"Falha ao enviar URL para o celular: {ex.Message}");
                ntiTray.ShowBalloonTip(5000, "Command",
                    L.Ui("Não foi possível enviar o link para o celular."), ToolTipIcon.Error);
            }
#pragma warning restore CA1031
        }

        private void ShowNetworkDiagnosticsDialog()
        {
            using var dialog = new frmNetworkDiagnostics(
                new Services.NetworkDiagnosticsService(),
                onFirewallUpdated: () =>
                {
                    if (!IsDisposed && _firewallItem != null)
                        _firewallItem.Checked = Lib.FirewallSetup.RulesExist();
                });
            dialog.ShowDialog();
        }

        private static void OpenBridgeLogs()
        {
            var logPath = Lib.Log.GetLogFilePath();
            if (!File.Exists(logPath))
            {
                MessageBox.Show(
                    L.Ui("Nenhum arquivo de log (Command.log) foi encontrado ainda em {path}.", ("path", logPath)),
                    "Command",
                    MessageBoxButtons.OK,
                    MessageBoxIcon.Information);
                return;
            }

            try
            {
                Process.Start(new ProcessStartInfo("explorer.exe", $"/select,\"{logPath}\"")
                {
                    UseShellExecute = true,
                });
            }
#pragma warning disable CA1031 // Shell open UI boundary
            catch (Exception ex)
            {
                Lib.Log.Error($"Falha ao abrir pasta de logs: {ex.Message}");
                var folder = Lib.Log.GetLogDirectory();
                OpenUrl(folder);
            }
#pragma warning restore CA1031
        }

        private static void OpenWebUi() => OpenUrl(WebUrl);

        private static void OpenUrl(string url)
        {
            try
            {
                Process.Start(new ProcessStartInfo(url) { UseShellExecute = true });
            }
#pragma warning disable CA1031 // Shell open UI boundary
            catch (Exception ex)
            {
                Lib.Log.Error($"Falha ao abrir a Web UI: {ex.Message}");
            }
#pragma warning restore CA1031
        }

        /// <summary>
        /// Fallback de exibição de notificação espelhada via NotifyIcon.ShowBalloonTip
        /// quando o Windows Toast nativo não estiver disponível.
        /// </summary>
        internal void ShowMirroredNotificationBalloon(string title, string text)
        {
            if (IsDisposed || !IsHandleCreated)
            {
                return;
            }

            try
            {
                var safeTitle = string.IsNullOrWhiteSpace(title) ? "Command" : title;
                var safeText = string.IsNullOrWhiteSpace(text) ? safeTitle : text;
                BeginInvoke(() =>
                {
                    if (!IsDisposed)
                    {
                        ntiTray.ShowBalloonTip(5000, safeTitle, safeText, ToolTipIcon.Info);
                    }
                });
            }
#pragma warning disable CA1031 // Best-effort WinForms tray marshal; form may be disposing
            catch (Exception ex)
            {
                Lib.Log.Debug($"Tray: falha ao exibir balloon fallback ({ex.GetType().Name})");
            }
#pragma warning restore CA1031
        }

        private void OnNotificationMirrorPauseChanged(bool paused)
        {
            if (IsDisposed || !IsHandleCreated)
            {
                return;
            }

            try
            {
                BeginInvoke(() =>
                {
                    if (!IsDisposed && _pauseNotificationsItem != null)
                    {
                        _pauseNotificationsItem.Checked = paused;
                    }
                });
            }
#pragma warning disable CA1031 // Best-effort WinForms tray marshal; form may be disposing
            catch (Exception ex)
            {
                Lib.Log.Debug($"Tray: falha ao sincronizar estado de pausa de notificações ({ex.GetType().Name})");
            }
#pragma warning restore CA1031
        }

        private void OnToggleAllowScripts()
        {
            var currentlyEnabled = Services.SecurityPolicyService.Shared.ScriptsEnabled;
            if (!currentlyEnabled)
            {
                var answer = MessageBox.Show(
                    L.Ui("Permitir que botões do Command executem scripts (.ps1, .py, .bat, .cmd) neste PC?\n\nAtive apenas se você confia nos perfis e dispositivos pareados."),
                    L.Ui("Permitir execução de scripts"),
                    MessageBoxButtons.YesNo,
                    MessageBoxIcon.Warning,
                    MessageBoxDefaultButton.Button2);
                if (answer != DialogResult.Yes)
                {
                    _allowScriptsItem.Checked = false;
                    return;
                }
            }

            var next = !currentlyEnabled;
            Services.SecurityPolicyService.Shared.SetScriptsEnabled(next, actor: "tray");
            _allowScriptsItem.Checked = next;
            ntiTray.ShowBalloonTip(
                3500,
                "Command",
                next
                    ? L.Ui("Execução de scripts ativada neste PC.")
                    : L.Ui("Execução de scripts desativada neste PC."),
                ToolTipIcon.Info);
        }

        private void OnScriptsPolicyChanged(bool enabled)
        {
            if (IsDisposed || !IsHandleCreated)
            {
                return;
            }

            try
            {
                BeginInvoke(() =>
                {
                    if (!IsDisposed && _allowScriptsItem != null)
                    {
                        _allowScriptsItem.Checked = enabled;
                    }
                });
            }
#pragma warning disable CA1031 // Best-effort WinForms tray marshal; form may be disposing
            catch (Exception ex)
            {
                Lib.Log.Debug($"Tray: falha ao sincronizar estado de execução de scripts ({ex.GetType().Name})");
            }
#pragma warning restore CA1031
        }

        protected override void OnFormClosing(FormClosingEventArgs e)
        {
            Services.ConnectedDeviceRegistry.Shared.StateChanged -= OnConnectedDevicesChanged;
            Services.NotificationMirrorService.Shared.PauseChanged -= OnNotificationMirrorPauseChanged;
            Services.SecurityPolicyService.Shared.ScriptsPolicyChanged -= OnScriptsPolicyChanged;
            if (_usbBridgeSubscribed != null)
            {
                _usbBridgeSubscribed.StateChanged -= OnUsbBridgeStateChanged;
                _usbBridgeSubscribed = null;
            }
            // Remove o ícone para não deixar "fantasma" na bandeja.
            ntiTray.Visible = false;
            _updateCts.Cancel();
            base.OnFormClosing(e);
        }

        private static bool IsAutoStartEnabled()
        {
            using var key = Registry.CurrentUser.OpenSubKey(RunKey, false);
            return key?.GetValue(AppRunName) != null;
        }

        internal static void SetAutoStart(bool enable)
        {
            try
            {
                using var key = Registry.CurrentUser.OpenSubKey(RunKey, true)
                    ?? Registry.CurrentUser.CreateSubKey(RunKey);
                if (key == null) return;

                if (enable)
                    key.SetValue(AppRunName, $"\"{Application.ExecutablePath}\"");
                else
                    key.DeleteValue(AppRunName, throwOnMissingValue: false);
            }
#pragma warning disable CA1031 // Registry autostart configuration boundary
            catch (Exception ex)
            {
                Lib.Log.Error($"Falha ao configurar autostart: {ex.Message}");
            }
#pragma warning restore CA1031
        }

        internal static void MigrateAutoStartToCommandExe()
        {
            try
            {
                using var key = Registry.CurrentUser.OpenSubKey(RunKey, true);
                var current = key?.GetValue(AppRunName) as string;
                var legacyExecutable = Path.Combine(Path.GetDirectoryName(Application.ExecutablePath)!, "DroidDeck.exe");
                if (key != null && current?.Trim('"').Equals(legacyExecutable, StringComparison.OrdinalIgnoreCase) == true)
                    key.SetValue(AppRunName, $"\"{Application.ExecutablePath}\"");
            }
#pragma warning disable CA1031 // Registry autostart migration boundary
            catch (Exception ex)
            {
                Lib.Log.Error($"Falha ao migrar autostart: {ex.Message}");
            }
#pragma warning restore CA1031
        }

        /// <summary>
        /// Desinstalacao: tira o autostart so se ele aponta para esta copia. Outra copia do
        /// Outra copia do Command (um .zip ou build de dev) continua iniciando com o Windows.
        /// </summary>
        internal static void RemoveAutoStartIfOurs()
        {
            try
            {
                using var key = Registry.CurrentUser.OpenSubKey(RunKey, true);
                var current = key?.GetValue(AppRunName) as string;
                var currentPath = current?.Trim('"');
                var executablePath = Application.ExecutablePath;
                var legacyExecutablePath = Path.Combine(Path.GetDirectoryName(executablePath)!, "DroidDeck.exe");
                if (currentPath != null &&
                    (currentPath.Equals(executablePath, StringComparison.OrdinalIgnoreCase) ||
                     currentPath.Equals(legacyExecutablePath, StringComparison.OrdinalIgnoreCase)))
                    key!.DeleteValue(AppRunName, throwOnMissingValue: false);
            }
#pragma warning disable CA1031 // Registry autostart removal boundary
            catch (Exception ex)
            {
                Lib.Log.Error($"Falha ao remover autostart: {ex.Message}");
            }
#pragma warning restore CA1031
        }
    }
}
