using Command.Actions;
using Command.Actions.Providers;
using Command.Hubs;
using Command.Integrations;
using Command.Services;
using Command.Services.Sliders;
using Command.Services.Sliders.Adapters;
using Microsoft.AspNetCore.SignalR;
using Microsoft.Extensions.DependencyInjection;

namespace Command
{
    /// <summary>
    /// Registro dos servicos do Command no DI, por area. O Program.cs so chama estes metodos.
    /// </summary>
    public static class ServiceRegistration
    {
        /// <summary>Deck, estado dos botoes e servicos do Windows (audio, midia, janelas).</summary>
        public static IServiceCollection AddDeckCore(this IServiceCollection services)
        {
            services.AddSingleton<IAudioControlService, AudioControlService>();
            services.AddSingleton<IAppActivator, AppActivator>();
            services.AddSingleton<IWindowManagementService, WindowManagementService>();
            services.AddSingleton<MediaControlService>();
            services.AddSingleton<StreamDeckConfigService>();
            services.AddSingleton<IconPackService>();
            services.AddSingleton<ProfileShareService>();
            services.AddHostedSingleton<HeldKeyTracker>();
            services.AddSingleton<StepConditionEvaluator>();
            services.AddSingleton<ActionExecutorService>();
            services.AddSingleton<IHardwareSensorProvider, HardwareSensorProvider>();
            services.AddHostedSingleton<SystemMonitorService>();
            services.AddSingleton<SteamLibrary>();
            services.AddSingleton<BackupService>();
            services.AddSingleton<StarterTemplateService>();
            services.AddSingleton<ButtonToggleService>();
            services.AddSingleton<VariableService>();
            services.AddSingleton<Lib.Input.MacroRecorder>();
            services.AddSingleton<IJobHistoryService, JobHistoryService>();
            services.AddSingleton<IAppCatalogService, AppCatalogService>();
            services.AddSingleton<InstalledAppDiscoveryService>();
            services.AddSingleton<IInstalledAppDiscoveryService>(sp => sp.GetRequiredService<InstalledAppDiscoveryService>());
            services.AddSingleton<IInstalledAppLauncher, ProcessInstalledAppLauncher>();
            services.AddHostedSingleton<InstalledAppInventoryRefreshWorker>();
            services.AddSingleton<IDesktopCaptureProvider, WindowsDesktopCaptureProvider>();
            services.AddSingleton<IScreenshotService, ScreenshotService>();
            services.AddSingleton<Command.Services.Video.IH264VideoStreamPipeline, Command.Services.Video.H264VideoStreamPipeline>();
            services.AddSingleton<IScreenStreamService, ScreenStreamService>();
            services.AddSingleton<IH264StreamService, H264StreamService>();
            services.AddSingleton<IAudioStreamService, AudioStreamService>();
            services.AddSingleton<IDestinationFolderStore>(DestinationFolderStore.Shared);
            services.AddSingleton<ITransferService, TransferService>();
            services.AddSingleton<ISharePushService, SharePushService>();
            services.AddSingleton<IWindowsServiceMonitor, WindowsServiceMonitor>();
            services.AddSingleton<ITopProcessesService, TopProcessesService>();
            services.AddSingleton<IWebhookNotificationService, WebhookNotificationService>();
            services.AddSingleton<IRoutineService, RoutineService>();
            services.AddSingleton<IPowerControlService>(sp =>
            {
                var power = ActivatorUtilities.CreateInstance<PowerControlService>(sp);
                // Testes constroem o serviço direto e deixam o padrão falso.
                // No processo da Bridge, lock/sleep/shutdown/restart são nativos.
                power.AllowNativeExecution = true;
                return power;
            });
            services.AddSingleton<IDisplayControlService>(sp =>
            {
                var display = ActivatorUtilities.CreateInstance<DisplayControlService>(sp);
                display.AllowNativeExecution = true;
                return display;
            });
            services.AddSingleton<ISecurityPolicyService>(_ => SecurityPolicyService.Shared);
            services.AddSingleton<LocalBackupCatalogService>();
            services.AddSingleton<StagedRestoreCoordinator>();
            services.AddHostedSingleton<BackupScheduleBackgroundService>();
            services.AddSingleton<IEncryptedBackupService, EncryptedBackupService>();
            services.AddSingleton<IUpdateVerificationService, UpdateVerificationService>();
            services.AddSingleton<ISystemStabilityMonitor, SystemStabilityMonitor>();
            services.AddSingleton<Lib.Input.IRemoteInputInjector, Lib.Input.WindowsRemoteInputInjector>();
            services.AddSingleton<IRemoteControlSessionService, RemoteControlSessionService>();
            services.AddSingleton<IHostPrivacyModeService, HostPrivacyModeService>();
            services.AddSingleton<ConnectedDeviceRegistry>(sp =>
            {
                var registry = ConnectedDeviceRegistry.Shared;
                registry.AttachHubContext(sp.GetRequiredService<IHubContext<DeckHub>>());
                return registry;
            });
            services.AddSingleton<IClipboardService, WindowsClipboardService>();
            services.AddSingleton<ClipboardHistoryService>();
            services.AddHostedService<ClipboardAutoSyncService>();
            services.AddSingleton<INotificationMirrorService>(sp =>
            {
                var mirror = NotificationMirrorService.Shared;
                mirror.AttachHubContext(sp.GetRequiredService<IHubContext<DeckHub>>());
                return mirror;
            });
            services.AddSingleton<ICallAudioMediaAdapter, DefaultCallAudioMediaAdapter>();
            services.AddSingleton<ICallAudioOutputAdapter, DefaultCallAudioOutputAdapter>();
            services.AddSingleton<ICallAudioBroadcaster, SignalRCallAudioBroadcaster>();
            services.AddHostedSingleton<CallAudioPolicyService>();
            services.AddSingleton<ICallAudioPolicyService>(sp => sp.GetRequiredService<CallAudioPolicyService>());
            services.AddSingleton<OperationIdempotencyStore>();
            services.AddSingleton<IsolatedCollectorRunner>();
            services.AddSingleton<NotebookTelemetryService>();
            services.AddSingleton<PowerPolicyGuardService>();
            services.AddSingleton<ProtectedScheduleService>();
            services.AddSingleton<AlertLifecycleService>();
            services.AddSingleton<LocalTaskIntentParser>();
            services.AddSingleton<DictationSessionService>();
            services.AddSingleton<ILegacyDataMigrationService, LegacyDataMigrationService>();
            services.AddHostedSingleton<TimerService>();
            services.AddSingleton<ISmsBridgeService, SmsBridgeService>();
            services.AddSingleton<IMicUplinkService, MicUplinkService>();
            services.AddSingleton<IRemoteKeyboardService, RemoteKeyboardService>();
            services.AddSingleton<IPhoneMediaBridgeService, PhoneMediaBridgeService>();
            services.AddSingleton<Command.Audio.IAudioPolicyConfigService, Command.Audio.AudioPolicyConfigService>();
            services.AddSingleton<IGlobalHotkeyRegistrar, WindowsGlobalHotkeyListener>();
            services.AddHostedSingleton<TriggerService>();
            services.AddHostedSingleton<InfoService>();
            services.AddHostedSingleton<ForegroundWatcher>();

            // Unified deck slider services and target adapters
            services.AddSingleton<IMonitorBrightnessService, MonitorBrightnessService>();
            services.AddSingleton<SliderWriteThrottler>();
            services.AddSingleton<ISliderTargetAdapter, AudioOutputSliderAdapter>();
            services.AddSingleton<ISliderTargetAdapter, AudioInputSliderAdapter>();
            services.AddSingleton<ISliderTargetAdapter, AppVolumeSliderAdapter>();
            services.AddSingleton<ISliderTargetAdapter, MonitorBrightnessSliderAdapter>();
            services.AddSingleton<ISliderTargetAdapter, MediaSeekSliderAdapter>();
            services.AddSingleton<ISliderTargetAdapter, ObsAudioSliderAdapter>();
            services.AddSingleton<ISliderTargetAdapter, DiscordVolumeSliderAdapter>();
            services.AddSingleton<ISliderTargetAdapter, HomeAssistantLightSliderAdapter>();
            services.AddSingleton<ISliderTargetAdapter, TuyaLightSliderAdapter>();
            services.AddSingleton<SliderService>();
            return services;
        }

        /// <summary>
        /// Tipos de acao do deck (ver Actions/IActionProvider.cs). A ordem aqui e a ordem do
        /// seletor de tipo no editor; as integracoes entram em <see cref="AddIntegrations"/>.
        /// </summary>
        public static IServiceCollection AddActionProviders(this IServiceCollection services)
        {
            services.AddSingleton<IActionProvider, HotkeyProvider>();
            services.AddSingleton<IActionProvider, TypeTextProvider>();
            services.AddSingleton<IActionProvider, LaunchAppProvider>();
            services.AddSingleton<IActionProvider, ActivateWindowProvider>();
            services.AddSingleton<IActionProvider, MediaProvider>();
            services.AddSingleton<IActionProvider, MixerProvider>();
            services.AddSingleton<IActionProvider, MultiProvider>();
            services.AddSingleton<IActionProvider, DiscordProvider>();
            services.AddSingleton<IActionProvider, ObsProvider>();
            services.AddSingleton<IActionProvider, SoundboardProvider>();
            services.AddSingleton<IActionProvider, TuyaProvider>();
            services.AddSingleton<IActionProvider, CatalogAppProvider>();
            services.AddSingleton<IActionProvider, WindowsProvider>();
            services.AddSingleton<IActionProvider, DisplayProvider>();
            services.AddSingleton<IActionProvider, HttpProvider>();
            services.AddSingleton<IActionProvider, ScriptProvider>();
            services.AddSingleton<IActionProvider, TimerProvider>();
            services.AddSingleton<IActionProvider, VariableProvider>();
            services.AddSingleton<IActionProvider, SteamProvider>();
            services.AddSingleton<IActionProvider, HomeAssistantProvider>();
            services.AddSingleton<IActionProvider, SpotifyProvider>();
            services.AddSingleton<IActionProvider, TwitchProvider>();
            services.AddSingleton<IActionProvider, YouTubeProvider>();
            foreach (var clientOnly in ClientOnlyProvider.All())
                services.AddSingleton(clientOnly);
            return services;
        }

        /// <summary>Integracoes: cada uma tambem entra na lista comum (<see cref="IIntegration"/>).</summary>
        public static IServiceCollection AddIntegrations(this IServiceCollection services)
        {
            // Com controlador proprio e servico de reconexao.
            services.AddIntegration<DiscordRpcService>();
            services.AddHostedService<DiscordAutoConnect>();
            services.AddIntegration<ObsService>();
            services.AddHostedService<ObsAutoConnect>();
            services.AddIntegration<TuyaService>();
            services.AddHostedService<TuyaAutoConnect>();
            services.AddIntegration<SoundboardService>();

            // Com conta: tela de configuracao comum em /api/integrations/{nome}.
            services.AddAccountIntegration<HomeAssistantIntegration>();
            services.AddAccountIntegration<SpotifyIntegration>();
            services.AddAccountIntegration<TwitchIntegration>();
            services.AddAccountIntegration<YouTubeIntegration>();
            return services;
        }

        private static void AddIntegration<T>(this IServiceCollection services) where T : class, IIntegration
        {
            services.AddSingleton<T>();
            services.AddSingleton<IIntegration>(sp => sp.GetRequiredService<T>());
        }

        private static void AddAccountIntegration<T>(this IServiceCollection services) where T : AccountIntegration
        {
            services.AddIntegration<T>();
            services.AddSingleton<AccountIntegration>(sp => sp.GetRequiredService<T>());
            services.AddHostedService(sp => sp.GetRequiredService<T>());
        }

        /// <summary>Servico em segundo plano que outros tambem injetam (uma instancia so).</summary>
        private static void AddHostedSingleton<T>(this IServiceCollection services)
            where T : class, Microsoft.Extensions.Hosting.IHostedService
        {
            services.AddSingleton<T>();
            services.AddHostedService(sp => sp.GetRequiredService<T>());
        }
    }
}
