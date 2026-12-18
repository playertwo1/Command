import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:command/core/core.dart';
import 'package:file_picker/file_picker.dart';
import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:share_plus/share_plus.dart';

import '../connection/pc_store.dart';
import '../desktop_stream/desktop_live_stream_viewer.dart';
import '../dock/dock_dashboard_page.dart';
import '../power/power_control_card.dart';
import '../remote_input/remote_input_card.dart';
import '../remote_input/trackpad_page.dart';
import '../security/security_center_card.dart';
import '../services/signalr_service.dart';
import '../transfers/android_share_upload_helper.dart';
import '../transfers/remote_file_manager_page.dart';
import 'local_quick_command_bar.dart';
import 'pc_overview_controller.dart';
import 'pc_overview_controller_owner_mixin.dart';
import 'screenshot_viewer.dart';

/// Dedicated Ações tab containing quick commands, power controls, remote input,
/// live stream, manual screenshot, restricted file transfer, and security center.
class ActionsPage extends StatefulWidget {
  const ActionsPage({
    super.key,
    required this.isFullscreen,
    required this.onToggleFullscreen,
    this.controller,
    this.signalRService,
    this.client,
    this.clientForPc,
  });

  final bool isFullscreen;
  final VoidCallback onToggleFullscreen;
  final PcOverviewController? controller;
  final SignalRService? signalRService;
  final CommandClient? client;
  final CommandClient Function(SavedPc pc)? clientForPc;

  @override
  State<ActionsPage> createState() => _ActionsPageState();
}

class _ActionsPageState extends State<ActionsPage>
    with PcOverviewControllerOwnerMixin<ActionsPage> {
  bool _clipboardBusy = false;

  @override
  PcOverviewController? get externalOverviewController => widget.controller;

  @override
  SignalRService? get overviewSignalRService => widget.signalRService;

  @override
  CommandClient? get overviewClient => widget.client;

  @override
  CommandClient Function(SavedPc pc)? get overviewClientForPc =>
      widget.clientForPc;

  String _clipboardPreview(String text) {
    final compact = text.replaceAll(RegExp(r'\s+'), ' ').trim();
    if (compact.length <= 48) return compact;
    return '${compact.substring(0, 48)}…';
  }

  Future<void> _sendClipboardToPc() async {
    if (_clipboardBusy) return;
    final client = overviewController.targetClient;
    if (client == null) {
      showShareErrorSnackBar(
        context,
        tr('Nenhum PC pareado. Pareie um PC para sincronizar a área de transferência.'),
      );
      return;
    }

    setState(() => _clipboardBusy = true);
    try {
      final data = await Clipboard.getData(Clipboard.kTextPlain);
      final text = data?.text;
      if (text == null || text.isEmpty) {
        if (mounted) {
          showShareErrorSnackBar(
            context,
            tr('A área de transferência deste dispositivo está vazia.'),
          );
        }
        return;
      }
      if (utf8.encode(text).length > kMaxClipboardUtf8Bytes) {
        if (mounted) {
          showShareErrorSnackBar(
            context,
            tr('O texto excede o limite de 64 KiB.'),
          );
        }
        return;
      }
      await client.setClipboardText(text);
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              tr('Área de transferência enviada para o PC ({chars} caracteres).', {
                'chars': '${text.length}',
              }),
            ),
            backgroundColor: const Color(0xFF34D5A0),
          ),
        );
      }
    } on ClipboardTooLargeException {
      if (mounted) {
        showShareErrorSnackBar(
          context,
          tr('O texto excede o limite de 64 KiB.'),
        );
      }
    } on ClipboardUnauthorizedException {
      if (mounted) {
        showShareErrorSnackBar(
          context,
          tr('Permissão expirada. Confira o pareamento com o PC.'),
        );
      }
    } catch (_) {
      if (mounted) {
        showShareErrorSnackBar(
          context,
          tr('Não foi possível enviar o texto para o PC. Confira a conexão.'),
        );
      }
    } finally {
      if (mounted) setState(() => _clipboardBusy = false);
    }
  }

  Future<void> _pullPcClipboard() async {
    if (_clipboardBusy) return;
    final client = overviewController.targetClient;
    if (client == null) {
      showShareErrorSnackBar(
        context,
        tr('Nenhum PC pareado. Pareie um PC para sincronizar a área de transferência.'),
      );
      return;
    }

    setState(() => _clipboardBusy = true);
    try {
      final payload = await client.getClipboardText();
      if (!payload.hasText || payload.text == null || payload.text!.isEmpty) {
        if (mounted) {
          showShareErrorSnackBar(
            context,
            tr('A área de transferência do PC não contém texto.'),
          );
        }
        return;
      }
      await Clipboard.setData(ClipboardData(text: payload.text!));
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              tr('Texto do PC copiado: "{preview}"', {
                'preview': _clipboardPreview(payload.text!),
              }),
            ),
            backgroundColor: const Color(0xFF34D5A0),
          ),
        );
      }
    } on ClipboardTooLargeException {
      if (mounted) {
        showShareErrorSnackBar(
          context,
          tr('A área de transferência do PC excede o limite de 64 KiB.'),
        );
      }
    } on ClipboardUnauthorizedException {
      if (mounted) {
        showShareErrorSnackBar(
          context,
          tr('Permissão expirada. Confira o pareamento com o PC.'),
        );
      }
    } catch (_) {
      if (mounted) {
        showShareErrorSnackBar(
          context,
          tr('Não foi possível ler a área de transferência do PC. Confira a conexão.'),
        );
      }
    } finally {
      if (mounted) setState(() => _clipboardBusy = false);
    }
  }

  Widget _buildClipboardCard(ThemeData theme) {
    return Card(
      key: const Key('clipboard-sync-card'),
      elevation: 0,
      color: theme.colorScheme.surfaceContainerHighest.withValues(alpha: 0.35),
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(16),
        side: BorderSide(
          color: theme.colorScheme.outlineVariant.withValues(alpha: 0.4),
        ),
      ),
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                const Icon(
                  Icons.content_paste_rounded,
                  size: 20,
                  color: Color(0xFFA78BFA),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        tr('Área de Transferência'),
                        style: theme.textTheme.titleSmall?.copyWith(
                          fontWeight: FontWeight.bold,
                        ),
                      ),
                      Text(
                        tr('Envie ou traga texto sob demanda (até 64 KiB)'),
                        style: theme.textTheme.bodySmall?.copyWith(
                          color: theme.colorScheme.onSurfaceVariant,
                          fontSize: 11,
                        ),
                      ),
                    ],
                  ),
                ),
                if (_clipboardBusy)
                  const SizedBox(
                    width: 16,
                    height: 16,
                    child: CircularProgressIndicator(strokeWidth: 2),
                  ),
              ],
            ),
            const SizedBox(height: 12),
            Row(
              children: [
                Expanded(
                  child: ElevatedButton.icon(
                    key: const Key('home-send-clipboard-button'),
                    style: ElevatedButton.styleFrom(
                      backgroundColor: const Color(0xFFA78BFA),
                      foregroundColor: Colors.black,
                      padding: const EdgeInsets.symmetric(
                        vertical: 10,
                        horizontal: 12,
                      ),
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(10),
                      ),
                    ),
                    icon: const Icon(Icons.upload_rounded, size: 16),
                    label: Text(
                      tr('Enviar área de transferência'),
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        fontWeight: FontWeight.bold,
                        fontSize: 12,
                      ),
                    ),
                    onPressed: _clipboardBusy ? null : _sendClipboardToPc,
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: OutlinedButton.icon(
                    key: const Key('home-pull-clipboard-button'),
                    style: OutlinedButton.styleFrom(
                      padding: const EdgeInsets.symmetric(
                        vertical: 10,
                        horizontal: 12,
                      ),
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(10),
                      ),
                    ),
                    icon: const Icon(Icons.download_rounded, size: 16),
                    label: Text(
                      tr('Trazer do PC'),
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        fontWeight: FontWeight.bold,
                        fontSize: 12,
                      ),
                    ),
                    onPressed: _clipboardBusy ? null : _pullPcClipboard,
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }

  Future<void> _pickAndSendFile() async {
    final client = overviewController.targetClient;
    final target = overviewController.targetPc;
    if (client == null || overviewController.uploadingInbound) return;

    overviewController.setUploadingInbound(true);
    try {
      if (!kIsWeb && Platform.isAndroid) {
        final source = await androidShareUploadChannel
            .invokeMapMethod<String, dynamic>('pick');
        if (source != null) {
          if (!mounted) {
            await releaseAndroidSharedFile(source['id'] as String);
            return;
          }
          await showAndroidShareUpload(
            context: context,
            source: source,
            client: client,
            targetPc: target,
            onCompleted: overviewController.fetchJobs,
          );
        }
        return;
      }
      final picked =
          (await FilePicker.pickFiles(withData: false))?.files.single;
      final path = picked?.path;
      if (picked == null || path == null || !mounted) return;
      final file = File(path);
      final original = await file.stat();
      if (!mounted) return;
      await showShareUploadSheet(
        context: context,
        client: client,
        targetPc: target,
        fileName: picked.name,
        fileSize: original.size,
        onCompleted: overviewController.fetchJobs,
        openRead: (start, end) async* {
          final current = await file.stat();
          if (current.size != original.size ||
              current.modified != original.modified) {
            throw const FormatException('O arquivo escolhido foi alterado.');
          }
          yield* file.openRead(start, end);
        },
      );
    } catch (e) {
      debugPrint('[ActionsPage] Failed to upload picked file: $e');
      if (mounted) {
        showShareErrorSnackBar(
          context,
          tr('Não foi possível abrir o arquivo escolhido.'),
        );
      }
    } finally {
      if (mounted) {
        overviewController.setUploadingInbound(false);
      }
    }
  }

  Future<void> _handleDownloadFile(TransferItem file) async {
    final result = await overviewController.downloadFile(file);
    if (!mounted || result == null) return;
    if (result.errorMessage != null) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            tr('Falha ao baixar o arquivo: {error}', {
              'error': result.errorMessage,
            }),
          ),
          backgroundColor: const Color(0xFFF87171),
        ),
      );
      return;
    }
    if (result.isValid) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            tr(
              '{fileName}: Download concluído! SHA-256 verificado ({v}...)',
              {'fileName': result.fileName, 'v': result.shaPrefix ?? ''},
            ),
          ),
          backgroundColor: const Color(0xFF34D5A0),
        ),
      );
    } else {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            tr(
              'AVISO DE SEGURANÇA: Divergência de checksum SHA-256 no arquivo {fileName}!',
              {'fileName': result.fileName},
            ),
          ),
          backgroundColor: Colors.redAccent,
        ),
      );
    }
  }

  Widget _buildLiveStreamCard() {
    final pc = overviewController.targetPc ?? overviewController.currentPc;
    final client = overviewController.targetClient ?? overviewController.client;
    String baseUrl = '';
    if (pc != null && pc.ip.isNotEmpty) {
      baseUrl = 'http://${pc.ip}:${pc.port}';
    } else if (client != null) {
      try {
        baseUrl = client.baseUrl;
      } catch (e) {
        debugPrint('[ActionsPage] Failed to read client baseUrl: $e');
        baseUrl = '';
      }
    }
    String? apiKey = pc?.apiKey;
    if (apiKey == null && client != null) {
      try {
        apiKey = client.apiKey;
      } catch (e) {
        debugPrint('[ActionsPage] Failed to read client apiKey: $e');
        apiKey = null;
      }
    }

    return DesktopLiveStreamViewer(
      controller: overviewController.streamController,
      baseUrl: baseUrl,
      apiKey: apiKey,
      client: client,
    );
  }

  Widget _buildScreenshotCard(ThemeData theme) {
    final lastScreenshot = overviewController.lastScreenshot;
    final lastScreenshotBytes = overviewController.lastScreenshotBytes;
    final capturing = overviewController.capturingScreenshot;
    final screenshotError = overviewController.screenshotError;

    return Card(
      elevation: 0,
      color: theme.colorScheme.surfaceContainerHighest.withValues(alpha: 0.3),
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(16),
        side: BorderSide(
          color: theme.colorScheme.outlineVariant.withValues(alpha: 0.35),
        ),
      ),
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                Row(
                  children: [
                    const Icon(
                      Icons.photo_camera_outlined,
                      size: 20,
                      color: Color(0xFFA78BFA),
                    ),
                    const SizedBox(width: 8),
                    Text(
                      tr('Captura de Tela'),
                      style: theme.textTheme.titleMedium?.copyWith(
                        fontWeight: FontWeight.bold,
                      ),
                    ),
                  ],
                ),
                if (lastScreenshot != null && !capturing)
                  IconButton(
                    icon: const Icon(Icons.refresh, size: 20),
                    tooltip: tr('Nova Captura'),
                    onPressed: overviewController.captureScreenshot,
                  ),
              ],
            ),
            const SizedBox(height: 6),
            Text(
              tr('Captura sob demanda do monitor principal · expira em 10 min'),
              style: theme.textTheme.bodySmall?.copyWith(
                color: theme.colorScheme.onSurfaceVariant,
                fontSize: 12,
              ),
            ),
            const SizedBox(height: 12),
            if (screenshotError != null) ...[
              Container(
                padding: const EdgeInsets.all(12),
                decoration: BoxDecoration(
                  color: const Color(0xFFF87171).withValues(alpha: 0.12),
                  borderRadius: BorderRadius.circular(10),
                  border: Border.all(
                    color: const Color(0xFFF87171).withValues(alpha: 0.3),
                  ),
                ),
                child: Row(
                  children: [
                    const Icon(
                      Icons.lock_outline,
                      color: Color(0xFFF87171),
                      size: 20,
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Text(
                        screenshotError,
                        style: const TextStyle(
                          color: Color(0xFFF87171),
                          fontSize: 12,
                          fontWeight: FontWeight.w500,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 10),
            ],
            if (lastScreenshot != null && lastScreenshotBytes != null) ...[
              ClipRRect(
                borderRadius: BorderRadius.circular(10),
                child: Container(
                  constraints: const BoxConstraints(maxHeight: 180),
                  width: double.infinity,
                  decoration: BoxDecoration(
                    color: Colors.black26,
                    border: Border.all(
                      color: theme.colorScheme.outlineVariant.withValues(
                        alpha: 0.4,
                      ),
                    ),
                  ),
                  child: Image.memory(
                    lastScreenshotBytes,
                    fit: BoxFit.contain,
                  ),
                ),
              ),
              const SizedBox(height: 8),
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  Text(
                    '${lastScreenshot.width}x${lastScreenshot.height} · ${(lastScreenshot.sizeBytes / 1024).toStringAsFixed(1)} KB',
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: theme.colorScheme.onSurfaceVariant,
                      fontSize: 11,
                    ),
                  ),
                  Text(
                    lastScreenshot.isExpired
                        ? tr('Expirado')
                        : tr('Válido por 10 min'),
                    style: TextStyle(
                      color: lastScreenshot.isExpired
                          ? const Color(0xFFF87171)
                          : const Color(0xFF34D5A0),
                      fontSize: 11,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 12),
              Row(
                children: [
                  Expanded(
                    child: OutlinedButton.icon(
                      style: OutlinedButton.styleFrom(
                        visualDensity: VisualDensity.compact,
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(8),
                        ),
                      ),
                      icon: const Icon(Icons.zoom_in, size: 16),
                      label: Text(tr('Visualizar')),
                      onPressed: () {
                        Navigator.of(context).push(
                          MaterialPageRoute(
                            builder: (_) => ScreenshotViewerPage(
                              info: lastScreenshot,
                              imageBytes: lastScreenshotBytes,
                            ),
                          ),
                        );
                      },
                    ),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: OutlinedButton.icon(
                      style: OutlinedButton.styleFrom(
                        visualDensity: VisualDensity.compact,
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(8),
                        ),
                      ),
                      icon: const Icon(Icons.share_outlined, size: 16),
                      label: Text(tr('Compartilhar')),
                      onPressed: () async {
                        await SharePlus.instance.share(
                          ShareParams(
                            files: [
                              XFile.fromData(
                                lastScreenshotBytes,
                                name:
                                    'command_screenshot_${lastScreenshot.id}.jpg',
                                mimeType: 'image/jpeg',
                              ),
                            ],
                            fileNameOverrides: [
                              'command_screenshot_${lastScreenshot.id}.jpg',
                            ],
                            subject:
                                'Command Screenshot (${lastScreenshot.width}x${lastScreenshot.height})',
                          ),
                        );
                      },
                    ),
                  ),
                ],
              ),
            ] else ...[
              SizedBox(
                width: double.infinity,
                child: FilledButton.icon(
                  style: FilledButton.styleFrom(
                    backgroundColor: const Color(0xFFA78BFA),
                    foregroundColor: Colors.black,
                    padding: const EdgeInsets.symmetric(vertical: 12),
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(10),
                    ),
                  ),
                  icon: capturing
                      ? const SizedBox(
                          width: 16,
                          height: 16,
                          child: CircularProgressIndicator(
                            strokeWidth: 2,
                            color: Colors.black,
                          ),
                        )
                      : const Icon(Icons.camera_alt, size: 18),
                  label: Text(
                    capturing
                        ? tr('Capturando tela...')
                        : tr('Capturar Tela Agora'),
                    style: const TextStyle(fontWeight: FontWeight.bold),
                  ),
                  onPressed:
                      capturing ? null : overviewController.captureScreenshot,
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }

  Widget _buildTransferCard(ThemeData theme) {
    final outboundFiles = overviewController.outboundFiles;
    final loadingTransfers = overviewController.loadingTransfers;
    final transferError = overviewController.transferError;
    final uploadingInbound = overviewController.uploadingInbound;
    final targetPc = overviewController.targetPc;

    return Card(
      elevation: 0,
      color: theme.colorScheme.surfaceContainerHighest.withValues(alpha: 0.3),
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(16),
        side: BorderSide(
          color: theme.colorScheme.outlineVariant.withValues(alpha: 0.35),
        ),
      ),
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                Expanded(
                  child: Row(
                    children: [
                      const Icon(
                        Icons.swap_vert_rounded,
                        size: 20,
                        color: Color(0xFFA78BFA),
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Text(
                          tr('Transferência de Arquivos'),
                          style: theme.textTheme.titleMedium?.copyWith(
                            fontWeight: FontWeight.bold,
                          ),
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                    ],
                  ),
                ),
                IconButton(
                  icon: const Icon(
                    Icons.folder_open,
                    size: 20,
                    color: Color(0xFFA78BFA),
                  ),
                  tooltip: tr('Explorador de Arquivos Remoto'),
                  onPressed: () {
                    final pc = overviewController.currentPc;
                    final effectiveClient =
                        overviewController.client ??
                        CommandClient(
                          baseUrl: pc != null
                              ? 'http://${pc.ip}:${pc.port}'
                              : 'http://10.0.2.2:4787',
                        );
                    Navigator.of(context).push(
                      MaterialPageRoute(
                        builder: (_) => RemoteFileManagerPage(
                          client:
                              overviewController.targetClient ??
                              effectiveClient,
                          deviceId: targetPc?.id,
                          targetPcName: targetPc?.name,
                        ),
                      ),
                    );
                  },
                ),
                IconButton(
                  icon: const Icon(Icons.refresh, size: 18),
                  tooltip: tr('Atualizar lista'),
                  onPressed: loadingTransfers
                      ? null
                      : overviewController.fetchTransfers,
                ),
              ],
            ),
            const SizedBox(height: 4),
            Text(
              tr(
                'Pastas restritas: outbound (PC ➔ Celular) & inbound (Celular ➔ PC)',
              ),
              style: theme.textTheme.bodySmall?.copyWith(
                color: theme.colorScheme.onSurfaceVariant,
                fontSize: 12,
              ),
            ),
            Text(
              tr('PC-alvo: {name}', {
                'name': targetPc?.name ?? tr('Selecione um PC'),
              }),
              style: theme.textTheme.bodySmall?.copyWith(
                color: const Color(0xFFA78BFA),
              ),
            ),
            const SizedBox(height: 12),
            if (transferError != null) ...[
              Container(
                padding: const EdgeInsets.all(10),
                decoration: BoxDecoration(
                  color: const Color(0xFFF87171).withValues(alpha: 0.12),
                  borderRadius: BorderRadius.circular(10),
                  border: Border.all(
                    color: const Color(0xFFF87171).withValues(alpha: 0.3),
                  ),
                ),
                child: Row(
                  children: [
                    const Icon(
                      Icons.error_outline,
                      color: Color(0xFFF87171),
                      size: 18,
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        transferError,
                        style: const TextStyle(
                          color: Color(0xFFF87171),
                          fontSize: 12,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 10),
            ],
            Text(
              tr('Disponíveis para Download (PC Outbound)'),
              style: theme.textTheme.labelMedium?.copyWith(
                color: const Color(0xFFA78BFA),
                fontWeight: FontWeight.w600,
              ),
            ),
            const SizedBox(height: 8),
            if (loadingTransfers && outboundFiles.isEmpty)
              const Padding(
                padding: EdgeInsets.symmetric(vertical: 12),
                child: Center(child: CircularProgressIndicator(strokeWidth: 2)),
              )
            else if (outboundFiles.isEmpty)
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 8),
                child: Text(
                  tr('Nenhum arquivo disponível na pasta outbound do PC.'),
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: theme.colorScheme.onSurfaceVariant,
                  ),
                ),
              )
            else
              ListView.separated(
                shrinkWrap: true,
                physics: const NeverScrollableScrollPhysics(),
                itemCount: outboundFiles.length,
                separatorBuilder: (_, __) =>
                    const Divider(height: 8, thickness: 0.3),
                itemBuilder: (context, index) {
                  final file = outboundFiles[index];
                  final isDownloading = overviewController.pendingDownloads
                      .contains(file.fileName);
                  return ListTile(
                    contentPadding: EdgeInsets.zero,
                    dense: true,
                    leading: Container(
                      width: 36,
                      height: 36,
                      decoration: BoxDecoration(
                        color: theme.colorScheme.surfaceContainerHighest,
                        borderRadius: BorderRadius.circular(8),
                      ),
                      child: const Icon(
                        Icons.insert_drive_file_outlined,
                        size: 20,
                        color: Color(0xFFA78BFA),
                      ),
                    ),
                    title: Text(
                      file.fileName,
                      style: const TextStyle(
                        fontWeight: FontWeight.w600,
                        fontSize: 13,
                      ),
                    ),
                    subtitle: Text(
                      '${file.formattedSize} · SHA: ${file.checksumSha256.length > 8 ? file.checksumSha256.substring(0, 8) : file.checksumSha256}...',
                      style: TextStyle(
                        fontSize: 11,
                        color: theme.colorScheme.onSurfaceVariant,
                      ),
                    ),
                    trailing: SizedBox(
                      height: 32,
                      child: OutlinedButton.icon(
                        style: OutlinedButton.styleFrom(
                          visualDensity: VisualDensity.compact,
                          padding: const EdgeInsets.symmetric(horizontal: 10),
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(8),
                          ),
                        ),
                        icon: isDownloading
                            ? const SizedBox(
                                width: 14,
                                height: 14,
                                child: CircularProgressIndicator(
                                  strokeWidth: 2,
                                ),
                              )
                            : const Icon(Icons.download, size: 16),
                        label: Text(
                          isDownloading ? tr('Baixando...') : tr('Baixar'),
                        ),
                        onPressed: isDownloading
                            ? null
                            : () => _handleDownloadFile(file),
                      ),
                    ),
                  );
                },
              ),
            const SizedBox(height: 14),
            const Divider(height: 1, thickness: 0.5),
            const SizedBox(height: 14),
            SizedBox(
              width: double.infinity,
              child: FilledButton.icon(
                style: FilledButton.styleFrom(
                  backgroundColor:
                      const Color(0xFFA78BFA).withValues(alpha: 0.2),
                  foregroundColor: const Color(0xFFA78BFA),
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(10),
                    side: const BorderSide(color: Color(0xFFA78BFA), width: 1),
                  ),
                  padding: const EdgeInsets.symmetric(vertical: 12),
                ),
                icon: uploadingInbound
                    ? const SizedBox(
                        width: 16,
                        height: 16,
                        child: CircularProgressIndicator(
                          strokeWidth: 2,
                          color: Color(0xFFA78BFA),
                        ),
                      )
                    : const Icon(Icons.upload_file, size: 18),
                label: Text(
                  uploadingInbound
                      ? tr('Enviando para o PC...')
                      : tr('Enviar Arquivo para o PC'),
                  style: const TextStyle(fontWeight: FontWeight.bold),
                ),
                onPressed: uploadingInbound ? null : _pickAndSendFile,
              ),
            ),
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final signalR = overviewController.signalR;

    return ListenableBuilder(
      listenable: overviewController,
      builder: (context, _) {
        final targetPc = overviewController.targetPc;
        final activePc = overviewController.currentPc;

        return Scaffold(
          floatingActionButton: FullscreenFab(
            isFullscreen: widget.isFullscreen,
            onToggle: widget.onToggleFullscreen,
          ),
          appBar: widget.isFullscreen
              ? null
              : AppBar(
                  title: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(tr('Ações')),
                      if (targetPc != null)
                        Text(
                          targetPc.name,
                          style: theme.textTheme.bodySmall?.copyWith(
                            color: const Color(0xFFA78BFA),
                          ),
                        ),
                    ],
                  ),
                  actions: [
                    IconButton(
                      icon: const Icon(Icons.settings),
                      tooltip: tr('Configurações'),
                      onPressed: () async {
                        await Navigator.of(context).pushNamed('/config');
                        await overviewController.loadPc();
                      },
                    ),
                  ],
                ),
          body: RefreshIndicator(
            onRefresh: overviewController.refreshAll,
            child: ListView(
              padding: const EdgeInsets.all(16),
              children: [
                LocalQuickCommandBar(
                  targetPcName: targetPc?.name ?? tr('Nenhum PC selecionado'),
                  onTriggerAction:
                      overviewController.executeConfirmedQuickCommand,
                ),
                const SizedBox(height: 12),
                PowerControlCard(
                  client: overviewController.targetClient,
                  targetPc: targetPc,
                  targetPcName: targetPc?.name,
                  savedMacAddress: targetPc?.wolConfig?.macAddress,
                  onWakeConfigSaved: (_) => overviewController.loadPc(),
                  onOpenDockMode: () {
                    final hasTargetClient =
                        overviewController.targetClient != null;
                    Navigator.of(context).push(
                      MaterialPageRoute(
                        builder: (_) => DockDashboardPage(
                          initialStats: signalR?.systemStats.value,
                          signalRService: signalR,
                          pcName:
                              targetPc?.name ?? activePc?.name ?? 'Command PC',
                          onLockPc: hasTargetClient
                              ? overviewController.lockTargetPc
                              : null,
                          onCaptureScreen: hasTargetClient
                              ? () => overviewController.captureScreenshot(
                                  rethrowOnError: true,
                                )
                              : null,
                        ),
                      ),
                    );
                  },
                ),
                const SizedBox(height: 12),
                RemoteInputCard(
                  client: overviewController.targetClient,
                  targetPc: targetPc,
                  onOpenTrackpad: () {
                    Navigator.of(context).push(
                      MaterialPageRoute(
                        builder: (_) => TrackpadPage(
                          client: overviewController.targetClient,
                          initialPc: targetPc,
                          availablePcs: overviewController.activityPcs,
                          clientForPc: overviewController.clientForPc,
                        ),
                      ),
                    );
                  },
                ),
                const SizedBox(height: 12),
                _buildLiveStreamCard(),
                const SizedBox(height: 12),
                _buildScreenshotCard(theme),
                const SizedBox(height: 12),
                _buildTransferCard(theme),
                const SizedBox(height: 12),
                _buildClipboardCard(theme),
                const SizedBox(height: 12),
                SecurityCenterCard(
                  client: overviewController.targetClient,
                  currentDeviceId: targetPc?.controlDeviceId,
                ),
              ],
            ),
          ),
        );
      },
    );
  }
}
