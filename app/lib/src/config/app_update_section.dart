import 'package:command/core/core.dart';
import 'package:command/src/config/app_update_checker.dart';
import 'package:flutter/foundation.dart' show defaultTargetPlatform, kIsWeb;
import 'package:material_ui/material_ui.dart';
import 'package:url_launcher/url_launcher.dart';

/// Android-only settings tile that checks for newer Command APK releases and
/// opens the browser download after user confirmation.
class AppUpdateSection extends StatefulWidget {
  const AppUpdateSection({super.key});

  @override
  State<AppUpdateSection> createState() => _AppUpdateSectionState();
}

class _AppUpdateSectionState extends State<AppUpdateSection> {
  bool _isCheckingAppUpdate = false;
  String? _appUpdateStatus;

  Future<void> _checkAppUpdate() async {
    if (_isCheckingAppUpdate) return;
    setState(() => _isCheckingAppUpdate = true);
    try {
      final update = await checkForAppUpdate();
      if (!mounted) return;
      if (!update.isAvailable) {
        final message = tr('Você já está na versão mais recente ({version}).', {
          'version': update.currentVersion,
        });
        setState(() => _appUpdateStatus = message);
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(SnackBar(content: Text(message)));
        return;
      }

      setState(() {
        _appUpdateStatus = tr('Atualização disponível: {version}', {
          'version': update.latestVersion,
        });
      });
      final shouldDownload = await showDialog<bool>(
        context: context,
        builder: (dialogContext) => AlertDialog(
          title: Text(tr('Atualização disponível')),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                tr('Versão atual: {version}', {
                  'version': update.currentVersion,
                }),
              ),
              Text(
                tr('Nova versão: {version}', {'version': update.latestVersion}),
              ),
              const SizedBox(height: 12),
              Text(
                tr(
                  'O APK será baixado no navegador. Ao terminar, abra o arquivo baixado e confirme a instalação.',
                ),
              ),
            ],
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(dialogContext, false),
              child: Text(tr('Cancelar')),
            ),
            FilledButton.icon(
              onPressed: () => Navigator.pop(dialogContext, true),
              icon: const Icon(Icons.download),
              label: Text(tr('Baixar APK')),
            ),
          ],
        ),
      );
      if (shouldDownload != true || !mounted) return;
      try {
        final opened = await launchUrl(
          update.apkUrl,
          mode: LaunchMode.externalApplication,
        );
        if (!opened && mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(
              content: Text(tr('Não foi possível abrir o download do APK.')),
            ),
          );
        }
      } catch (_) {
        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(
              content: Text(tr('Não foi possível abrir o download do APK.')),
            ),
          );
        }
      }
    } catch (_) {
      if (!mounted) return;
      final message = tr('Não foi possível verificar atualizações agora.');
      setState(() => _appUpdateStatus = message);
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(SnackBar(content: Text(message)));
    } finally {
      if (mounted) setState(() => _isCheckingAppUpdate = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    if (kIsWeb || defaultTargetPlatform != TargetPlatform.android) {
      return const SizedBox.shrink();
    }
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        const SizedBox(height: 12),
        ListTile(
          key: const Key('config_app_updates_tile'),
          contentPadding: EdgeInsets.zero,
          leading: const Icon(Icons.system_update_alt),
          title: Text(tr('Atualizações do aplicativo')),
          subtitle: Text(
            _appUpdateStatus ??
                tr('Verifique e baixe a versão mais recente do Command.'),
          ),
          trailing: _isCheckingAppUpdate
              ? SizedBox(
                  width: 22,
                  height: 22,
                  child: AccessibleProgressIndicator(
                    strokeWidth: 2,
                    semanticsLabel: tr('Verificando atualizações...'),
                  ),
                )
              : TextButton(
                  onPressed: _checkAppUpdate,
                  child: Text(tr('Verificar agora')),
                ),
          onTap: _isCheckingAppUpdate ? null : _checkAppUpdate,
        ),
      ],
    );
  }
}
