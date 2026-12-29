import 'package:command/core/core.dart';
import 'package:command/src/config/appearance_settings_page.dart';
import 'package:command/src/stream_deck/stream_deck_controller.dart';
import 'package:command/src/stream_deck/triggers/triggers_page.dart';
import 'package:command/src/stream_deck/widgets/connection_chip.dart';
import 'package:command/src/stream_deck/widgets/pairing_qr_dialog.dart';
import 'package:command/src/stream_deck/widgets/share_push_dialog.dart';
import 'package:material_ui/material_ui.dart';

class DesktopTopBar extends StatelessWidget {
  final DeckProfile? currentProfile;
  final List<DeckProfile> profiles;
  final bool canUndo;
  final bool canRedo;
  final bool isFullscreen;
  final VoidCallback onUndo;
  final VoidCallback onRedo;
  final VoidCallback onRenameProfile;
  final VoidCallback onToggleFullscreen;

  const DesktopTopBar({
    super.key,
    required this.currentProfile,
    required this.profiles,
    required this.canUndo,
    required this.canRedo,
    required this.isFullscreen,
    required this.onUndo,
    required this.onRedo,
    required this.onRenameProfile,
    required this.onToggleFullscreen,
  });

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return DecoratedBox(
      key: const ValueKey('desktop_deck_top_bar'),
      position: DecorationPosition.foreground,
      decoration: BoxDecoration(
        border: Border(bottom: BorderSide(color: scheme.outlineVariant)),
      ),
      child: Material(
        key: const ValueKey('desktop-top-bar'),
        color: scheme.surfaceContainer,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
          child: LayoutBuilder(
            builder: (context, constraints) {
              return SizedBox(
                width: constraints.maxWidth,
                child: Wrap(
                  alignment: WrapAlignment.end,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    ConnectionChip(compact: constraints.maxWidth < 600),
                    IconButton(
                      key: const ValueKey('deck-undo-button'),
                      icon: const Icon(Icons.undo),
                      tooltip: tr('Desfazer'),
                      onPressed: canUndo ? onUndo : null,
                    ),
                    IconButton(
                      key: const ValueKey('deck-redo-button'),
                      icon: const Icon(Icons.redo),
                      tooltip: tr('Refazer'),
                      onPressed: canRedo ? onRedo : null,
                    ),
                    AccessibleIconButton(
                      key: const ValueKey('deck-triggers-button'),
                      icon: const Icon(Icons.bolt_outlined),
                      tooltip: tr('Gatilhos do Deck'),
                      onPressed: () => Navigator.of(context).push(
                        MaterialPageRoute(
                          builder: (_) =>
                              TriggersPage(initialProfiles: profiles),
                        ),
                      ),
                    ),
                    OutlinedButton.icon(
                      key: const ValueKey('send-to-phone-button'),
                      onPressed: () => SharePushDialog.show(context),
                      icon: const Icon(Icons.send_to_mobile, size: 18),
                      label: Text(tr('Enviar para o celular')),
                      style: OutlinedButton.styleFrom(
                        visualDensity: VisualDensity.compact,
                        padding: const EdgeInsets.symmetric(
                          horizontal: 12,
                          vertical: 8,
                        ),
                      ),
                    ),
                    OutlinedButton.icon(
                      key: const ValueKey('pair-device-qr-button'),
                      onPressed: () => PairingQrDialog.show(context),
                      icon: const Icon(Icons.qr_code_2, size: 18),
                      label: Text(tr('Parear dispositivo (QR)')),
                      style: OutlinedButton.styleFrom(
                        visualDensity: VisualDensity.compact,
                        padding: const EdgeInsets.symmetric(
                          horizontal: 12,
                          vertical: 8,
                        ),
                      ),
                    ),
                    IconButton(
                      icon: const Icon(Icons.palette_outlined),
                      tooltip: tr('Aparência'),
                      onPressed: () => Navigator.of(context).push(
                        MaterialPageRoute(
                          builder: (_) => const AppearanceSettingsPage(),
                        ),
                      ),
                    ),
                    IconButton(
                      icon: const Icon(Icons.edit),
                      tooltip: tr('Perfil (nome e troca automática)'),
                      onPressed: onRenameProfile,
                    ),
                    IconButton(
                      icon: Icon(
                        isFullscreen ? Icons.fullscreen_exit : Icons.fullscreen,
                      ),
                      tooltip: isFullscreen
                          ? tr('Sair da tela cheia')
                          : tr('Tela cheia'),
                      onPressed: onToggleFullscreen,
                    ),
                  ],
                ),
              );
            },
          ),
        ),
      ),
    );
  }
}

class DesktopEditorFailureBanner extends StatelessWidget {
  final DeckEditFailure failure;
  final Future<void> Function() onReload;
  final VoidCallback onDismiss;

  const DesktopEditorFailureBanner({
    super.key,
    required this.failure,
    required this.onReload,
    required this.onDismiss,
  });

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 10, 16, 0),
      child: StatusBanner(
        key: const Key('desktop_editor_failure_banner'),
        tone: failure.isConflict
            ? StatusBannerTone.warning
            : StatusBannerTone.error,
        icon: failure.isConflict
            ? Icons.warning_amber_rounded
            : Icons.error_outline,
        liveRegion: true,
        announcement: failure.message,
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
        trailing: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (failure.isConflict)
              TextButton.icon(
                key: const Key('desktop_editor_conflict_reload'),
                onPressed: onReload,
                icon: const Icon(Icons.refresh, size: 16),
                label: Text(tr('Recarregar')),
              ),
            AccessibleIconButton(
              key: const Key('desktop_editor_failure_dismiss'),
              icon: const Icon(Icons.close, size: 18),
              tooltip: tr('Dispensar aviso'),
              onPressed: onDismiss,
            ),
          ],
        ),
        child: Text(failure.message, style: const TextStyle(fontSize: 13)),
      ),
    );
  }
}
