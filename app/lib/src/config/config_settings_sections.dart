import 'package:command/core/core.dart';
import 'package:command/src/config/app_update_section.dart';
import 'package:command/src/config/appearance_settings_page.dart';
import 'package:command/src/config/call_audio_settings_page.dart';
import 'package:command/src/config/health_alert_settings_page.dart';
import 'package:command/src/config/integrations_page.dart';
import 'package:command/src/config/notification_mirroring_settings_page.dart';
import 'package:command/src/config/remote_keyboard_ime_settings_page.dart';
import 'package:command/src/stream_deck/triggers/triggers_page.dart';
import 'package:command/src/security/security_center_card.dart';
import 'package:command/src/services/biometric_guard_service.dart';
import 'package:command/src/stream_deck/backup/backup_buttons.dart';
import 'package:flutter/foundation.dart' show defaultTargetPlatform, kIsWeb;
import 'package:material_ui/material_ui.dart';

/// Settings tiles grouped below connection & discovery on [ConfigPage]:
/// Appearance, Backup (encrypted, scheduled local backups, unencrypted),
/// Integrations, Health Alerts, Android mirroring/call audio, auto-open URLs,
/// Security & Integrity, and Android App Updates.
class ConfigSettingsSections extends StatelessWidget {
  final VoidCallback onOpenEncryptedBackup;
  final VoidCallback onOpenLocalBackups;
  final bool autoOpenSharedUrls;
  final ValueChanged<bool> onAutoOpenSharedUrlsChanged;
  final CommandClient? client;
  final BiometricGuardService? guardService;
  final String? currentDeviceId;

  const ConfigSettingsSections({
    super.key,
    required this.onOpenEncryptedBackup,
    required this.onOpenLocalBackups,
    required this.autoOpenSharedUrls,
    required this.onAutoOpenSharedUrlsChanged,
    required this.client,
    required this.guardService,
    required this.currentDeviceId,
  });

  @override
  Widget build(BuildContext context) {
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const Divider(height: 32),
        ListTile(
          contentPadding: EdgeInsets.zero,
          leading: const Icon(Icons.palette_outlined),
          title: Text(tr('Aparência')),
          subtitle: Text(
            tr('Tema, cores, estilo dos botões, vibração e idioma'),
          ),
          trailing: const Icon(Icons.chevron_right),
          onTap: () => Navigator.of(context).push(
            MaterialPageRoute(builder: (_) => const AppearanceSettingsPage()),
          ),
        ),
        const Divider(height: 32),
        AccessibleSectionHeader.section(
          title: tr('Backup'),
          titleStyle: Theme.of(context).textTheme.titleSmall,
        ),
        const SizedBox(height: 4),
        ListTile(
          key: const Key('config_encrypted_backup_tile'),
          contentPadding: EdgeInsets.zero,
          leading: const Icon(Icons.lock_outline),
          title: Text(tr('Backup Protegido por Senha')),
          subtitle: Text(
            tr(
              'Perfis, ícones, rotinas e permissões em um arquivo protegido por senha',
            ),
          ),
          trailing: const Icon(Icons.chevron_right),
          onTap: onOpenEncryptedBackup,
        ),
        ListTile(
          key: const Key('config_local_backups_tile'),
          contentPadding: EdgeInsets.zero,
          leading: const Icon(Icons.history_outlined),
          title: Text(tr('Backups Locais Agendados')),
          subtitle: Text(
            tr('Snapshots automáticos e restauração segura no PC'),
          ),
          trailing: const Icon(Icons.chevron_right),
          onTap: onOpenLocalBackups,
        ),
        ExpansionTile(
          key: const Key('config_unencrypted_backup_disclosure'),
          initiallyExpanded: false,
          tilePadding: EdgeInsets.zero,
          childrenPadding: EdgeInsets.zero,
          shape: const Border(),
          collapsedShape: const Border(),
          title: Text(
            tr('Backup sem senha (.command)'),
            style: Theme.of(context).textTheme.bodyMedium?.copyWith(
              color: Theme.of(context).colorScheme.onSurfaceVariant,
            ),
          ),
          children: const [BackupButtons(dense: false)],
        ),
        const Divider(height: 32),
        ListTile(
          contentPadding: EdgeInsets.zero,
          leading: const Icon(Icons.extension_outlined),
          title: Text(tr('Integrações')),
          subtitle: Text(
            tr(
              'Discord, OBS, Twitch, YouTube, Spotify, Soundboard, Home Assistant e Tuya',
            ),
          ),
          trailing: const Icon(Icons.chevron_right),
          onTap: () => Navigator.of(
            context,
          ).push(MaterialPageRoute(builder: (_) => const IntegrationsPage())),
        ),
        ListTile(
          key: const Key('config_triggers_tile'),
          contentPadding: EdgeInsets.zero,
          leading: const Icon(Icons.bolt_outlined),
          title: Text(tr('Gatilhos do Deck')),
          subtitle: Text(
            tr('Executar botões salvos automaticamente em eventos e horários'),
          ),
          trailing: const Icon(Icons.chevron_right),
          onTap: () => Navigator.of(context).push(
            MaterialPageRoute(builder: (_) => TriggersPage(client: client)),
          ),
        ),
        ListTile(
          contentPadding: EdgeInsets.zero,
          leading: const Icon(Icons.notifications_active_outlined),
          title: Text(tr('Limiares de Alerta de Recursos')),
          subtitle: Text(
            tr('Limites de CPU, RAM, temperatura, disco e bateria'),
          ),
          trailing: const Icon(Icons.chevron_right),
          onTap: () => Navigator.of(context).push(
            MaterialPageRoute(builder: (_) => const HealthAlertSettingsPage()),
          ),
        ),
        if (!kIsWeb && defaultTargetPlatform == TargetPlatform.android)
          ListTile(
            key: const Key('config_notification_mirroring_tile'),
            contentPadding: EdgeInsets.zero,
            leading: const Icon(Icons.notifications_paused_outlined),
            title: Text(tr('Espelhamento de Notificações')),
            subtitle: Text(
              tr('Enviar notificações de apps escolhidos para o Windows'),
            ),
            trailing: const Icon(Icons.chevron_right),
            onTap: () => Navigator.of(context).push(
              MaterialPageRoute(
                builder: (_) => const NotificationMirroringSettingsPage(),
              ),
            ),
          ),
        if (!kIsWeb && defaultTargetPlatform == TargetPlatform.android)
          ListTile(
            key: const Key('config_call_audio_tile'),
            contentPadding: EdgeInsets.zero,
            leading: const Icon(Icons.phone_in_talk_outlined),
            title: Text(tr('Pausar áudio do PC em ligações')),
            subtitle: Text(
              tr(
                'Pausar mídia ou mutar o PC automaticamente ao receber ligações',
              ),
            ),
            trailing: const Icon(Icons.chevron_right),
            onTap: () => Navigator.of(context).push(
              MaterialPageRoute(builder: (_) => const CallAudioSettingsPage()),
            ),
          ),
        if (!kIsWeb && defaultTargetPlatform == TargetPlatform.android)
          ListTile(
            key: const Key('config_remote_keyboard_ime_tile'),
            contentPadding: EdgeInsets.zero,
            leading: const Icon(Icons.keyboard_alt_outlined),
            title: Text(tr('Teclado Remoto (Android IME)')),
            subtitle: Text(
              tr('Digitar diretamente no celular usando o teclado do PC'),
            ),
            trailing: const Icon(Icons.chevron_right),
            onTap: () => Navigator.of(context).push(
              MaterialPageRoute(
                builder: (_) => const RemoteKeyboardImeSettingsPage(),
              ),
            ),
          ),
        if (!kIsWeb)
          SwitchListTile(
            key: const Key('config_auto_open_shared_urls_switch'),
            contentPadding: EdgeInsets.zero,
            secondary: const Icon(Icons.open_in_browser_outlined),
            title: Text(tr('Abrir links recebidos automaticamente')),
            subtitle: Text(
              tr(
                'Abre no navegador do celular assim que um link for enviado pelo PC',
              ),
            ),
            value: autoOpenSharedUrls,
            onChanged: onAutoOpenSharedUrlsChanged,
          ),
        const Divider(height: 32),
        Align(
          alignment: Alignment.centerLeft,
          child: Semantics(
            header: true,
            child: Text(
              tr('Segurança e Integridade'),
              key: const Key('config_security_integrity_header'),
              style: Theme.of(context).textTheme.titleSmall,
            ),
          ),
        ),
        const SizedBox(height: 12),
        SecurityCenterCard(
          client: client,
          guardService: guardService,
          currentDeviceId: currentDeviceId,
          showEncryptedBackupButton: false,
        ),
        const AppUpdateSection(),
      ],
    );
  }
}
