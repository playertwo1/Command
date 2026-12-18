import 'dart:async';
import 'dart:io';

import 'package:command/core/core.dart';
import 'package:file_picker/file_picker.dart';
import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:share_plus/share_plus.dart';

import '../connection/pc_store.dart';
import '../desktop_stream/desktop_live_stream_viewer.dart';
import '../dock/dock_dashboard_page.dart';
import '../power/power_control_card.dart';
import '../remote_input/remote_input_card.dart';
import '../remote_input/trackpad_page.dart';
import '../security/security_center_card.dart';
import '../services/android_shortcut_service.dart';
import '../services/signalr_service.dart';
import '../transfers/remote_file_manager_page.dart';
import '../transfers/share_receiver_sheet.dart';
import 'local_quick_command_bar.dart';
import 'pc_overview_controller.dart';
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
    this.shortcutRequestNotifier,
  });

  final bool isFullscreen;
  final VoidCallback onToggleFullscreen;
  final PcOverviewController? controller;
  final SignalRService? signalRService;
  final CommandClient? client;
  final CommandClient Function(SavedPc pc)? clientForPc;
  final ValueNotifier<AndroidShortcutRequest?>? shortcutRequestNotifier;

  @override
  State<ActionsPage> createState() => _ActionsPageState();
}

class _ActionsPageState extends State<ActionsPage> {
  static const _shareUpload = MethodChannel('command/share_upload');

  PcOverviewController? _ownedController;
  final GlobalKey<PowerControlCardState> _powerCardKey =
      GlobalKey<PowerControlCardState>();
  final GlobalKey _screenshotCardKey = GlobalKey();
  bool _shortcutReady = false;
  bool _capturedViaShortcut = false;

  PcOverviewController get _controller =>
      widget.controller ?? _ownedController!;

  @override
  void initState() {
    super.initState();
    if (widget.controller == null) {
      _ownedController = PcOverviewController(
        signalRServiceOverride: widget.signalRService,
        clientOverride: widget.client,
        clientForPc: widget.clientForPc,
      );
    }
    widget.shortcutRequestNotifier?.addListener(_onShortcutRequestChanged);
    _initialize();
  }

  @override
  void didUpdateWidget(covariant ActionsPage oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.shortcutRequestNotifier != widget.shortcutRequestNotifier) {
      oldWidget.shortcutRequestNotifier?.removeListener(_onShortcutRequestChanged);
      widget.shortcutRequestNotifier?.addListener(_onShortcutRequestChanged);
      if (_shortcutReady) _consumePendingShortcutRequest();
    }
  }

  Future<void> _initialize() async {
    await _controller.initialize();
    _shortcutReady = true;
    _consumePendingShortcutRequest();
  }

  @override
  void dispose() {
    widget.shortcutRequestNotifier?.removeListener(_onShortcutRequestChanged);
    _ownedController?.dispose();
    super.dispose();
  }

  static bool _isActionsShortcut(AndroidShortcutAction action) =>
      action == AndroidShortcutAction.captureScreen ||
      action == AndroidShortcutAction.wolSetup ||
      action == AndroidShortcutAction.openActions;

  void _onShortcutRequestChanged() {
    if (!_shortcutReady) return;
    _consumePendingShortcutRequest();
  }

  void _consumePendingShortcutRequest() {
    final notifier = widget.shortcutRequestNotifier;
    final request = notifier?.value;
    if (request == null || !mounted || !_isActionsShortcut(request.action)) {
      return;
    }
    notifier!.value = null;
    unawaited(_executeShortcutRequest(request));
  }

  Future<void> _executeShortcutRequest(AndroidShortcutRequest request) async {
    if (!mounted) return;
    switch (request.action) {
      case AndroidShortcutAction.captureScreen:
        _scrollToKey(_screenshotCardKey);
        if (_controller.targetClient == null) {
          _showShareError(tr('Nenhum PC conectado está selecionado.'));
          return;
        }
        await _controller.captureScreenshot();
        if (mounted &&
            _controller.screenshotError == null &&
            _controller.lastScreenshot != null) {
          setState(() => _capturedViaShortcut = true);
        }
        return;
      case AndroidShortcutAction.wolSetup:
        _scrollToKey(_powerCardKey);
        await _triggerWolSetupDialog();
        return;
      case AndroidShortcutAction.openActions:
        _scrollToKey(_screenshotCardKey);
        return;
      case AndroidShortcutAction.statusPc:
      case AndroidShortcutAction.workMode:
      case AndroidShortcutAction.wakeOnLan:
      case AndroidShortcutAction.openAudio:
        return;
    }
  }

  void _scrollToKey(GlobalKey key) {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      final ctx = key.currentContext;
      if (mounted && ctx != null) {
        Scrollable.ensureVisible(
          ctx,
          duration: const Duration(milliseconds: 250),
          curve: Curves.easeOut,
        );
      }
    });
  }

  Future<void> _triggerWolSetupDialog() async {
    final state = _powerCardKey.currentState;
    if (state != null) {
      await state.openWakeConfigDialog(sendAfterSave: false);
      return;
    }
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) {
        unawaited(
          _powerCardKey.currentState?.openWakeConfigDialog(
            sendAfterSave: false,
          ),
        );
      }
    });
  }

  Future<void> _triggerManualScreenshot() async {
    if (_capturedViaShortcut && mounted) {
      setState(() => _capturedViaShortcut = false);
    }
    await _controller.captureScreenshot();
  }

  void _showShareError(String message) {
    if (mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(message)),
      );
    }
  }

  Stream<List<int>> _readSharedFile(
    String id,
    int size,
    int start,
    int end,
  ) async* {
    while (start < end) {
      final length = end - start > 1048576 ? 1048576 : end - start;
      final bytes = await _shareUpload.invokeMethod<Uint8List>('read', {
        'id': id,
        'size': size,
        'offset': start,
        'length': length,
      });
      if (bytes == null || bytes.length != length) {
        throw const FormatException('O arquivo compartilhado foi alterado.');
      }
      yield bytes;
      start += length;
    }
  }

  Future<void> _showAndroidUpload(
    Map<String, dynamic> source,
    CommandClient client,
    SavedPc? target,
  ) async {
    final id = source['id'] as String;
    final size = source['length'] as int;
    try {
      if (!mounted) return;
      await _showUploadSheet(
        client: client,
        target: target,
        name: source['name'] as String,
        length: size,
        openRead: (start, end) => _readSharedFile(id, size, start, end),
      );
    } finally {
      await _shareUpload.invokeMethod<void>('release', {'id': id});
    }
  }

  Future<void> _showUploadSheet({
    required CommandClient client,
    required SavedPc? target,
    required String name,
    required int length,
    required Stream<List<int>> Function(int, int) openRead,
  }) {
    return showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (_) => ShareReceiverSheet(
        fileName: name,
        fileSize: length,
        openRead: openRead,
        client: client,
        targetPc: target,
        onCompleted: _controller.fetchJobs,
      ),
    );
  }

  Future<void> _pickAndSendFile() async {
    final client = _controller.targetClient;
    final target = _controller.targetPc;
    if (client == null || _controller.uploadingInbound) return;

    _controller.setUploadingInbound(true);
    try {
      if (!kIsWeb && Platform.isAndroid) {
        final source =
            await _shareUpload.invokeMapMethod<String, dynamic>('pick');
        if (source != null) await _showAndroidUpload(source, client, target);
        return;
      }
      final picked =
          (await FilePicker.pickFiles(withData: false))?.files.single;
      final path = picked?.path;
      if (picked == null || path == null || !mounted) return;
      final file = File(path);
      final original = await file.stat();
      if (!mounted) return;
      await _showUploadSheet(
        client: client,
        target: target,
        name: picked.name,
        length: original.size,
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
      _showShareError(tr('Não foi possível abrir o arquivo escolhido.'));
    } finally {
      if (mounted) {
        _controller.setUploadingInbound(false);
      }
    }
  }

  Future<void> _handleDownloadFile(TransferItem file) async {
    final result = await _controller.downloadFile(file);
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
    final pc = _controller.targetPc ?? _controller.currentPc;
    final client = _controller.targetClient ?? _controller.client;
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
      controller: _controller.streamController,
      baseUrl: baseUrl,
      apiKey: apiKey,
      client: client,
    );
  }

  Widget _buildScreenshotCard(ThemeData theme) {
    final lastScreenshot = _controller.lastScreenshot;
    final lastScreenshotBytes = _controller.lastScreenshotBytes;
    final capturing = _controller.capturingScreenshot;
    final screenshotError = _controller.screenshotError;

    return Card(
      key: _screenshotCardKey,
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
                    onPressed: _triggerManualScreenshot,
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
            if (capturing && lastScreenshot != null) ...[
              const LinearProgressIndicator(
                color: Color(0xFFA78BFA),
                backgroundColor: Colors.white12,
              ),
              const SizedBox(height: 10),
            ],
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
              if (_capturedViaShortcut && !capturing) ...[
                const SizedBox(height: 6),
                Row(
                  children: [
                    const Icon(
                      Icons.bolt,
                      size: 14,
                      color: Color(0xFFA78BFA),
                    ),
                    const SizedBox(width: 4),
                    Text(
                      tr('Capturada agora via atalho'),
                      style: theme.textTheme.bodySmall?.copyWith(
                        color: theme.colorScheme.onSurfaceVariant,
                        fontSize: 12,
                      ),
                    ),
                  ],
                ),
              ],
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
                  onPressed: capturing ? null : _triggerManualScreenshot,
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }

  Widget _buildTransferCard(ThemeData theme) {
    final outboundFiles = _controller.outboundFiles;
    final loadingTransfers = _controller.loadingTransfers;
    final transferError = _controller.transferError;
    final uploadingInbound = _controller.uploadingInbound;
    final targetPc = _controller.targetPc;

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
                    final pc = _controller.currentPc;
                    final effectiveClient =
                        _controller.client ??
                        CommandClient(
                          baseUrl: pc != null
                              ? 'http://${pc.ip}:${pc.port}'
                              : 'http://10.0.2.2:4787',
                        );
                    Navigator.of(context).push(
                      MaterialPageRoute(
                        builder: (_) => RemoteFileManagerPage(
                          client: _controller.targetClient ?? effectiveClient,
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
                  onPressed:
                      loadingTransfers ? null : _controller.fetchTransfers,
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
                  final isDownloading =
                      _controller.pendingDownloads.contains(file.fileName);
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
    final signalR = _controller.signalR;

    return ListenableBuilder(
      listenable: _controller,
      builder: (context, _) {
        final targetPc = _controller.targetPc;
        final activePc = _controller.currentPc;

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
                        await _controller.loadPc();
                      },
                    ),
                  ],
                ),
          body: RefreshIndicator(
            onRefresh: _controller.refreshAll,
            child: ListView(
              padding: const EdgeInsets.all(16),
              children: [
                LocalQuickCommandBar(
                  targetPcName: targetPc?.name ?? tr('Nenhum PC selecionado'),
                  onTriggerAction: _controller.executeConfirmedQuickCommand,
                ),
                const SizedBox(height: 12),
                PowerControlCard(
                  key: _powerCardKey,
                  client: _controller.targetClient,
                  targetPc: targetPc,
                  targetPcName: targetPc?.name,
                  savedMacAddress: targetPc?.wolConfig?.macAddress,
                  onWakeConfigSaved: (_) => _controller.loadPc(),
                  onOpenDockMode: () {
                    final hasTargetClient = _controller.targetClient != null;
                    Navigator.of(context).push(
                      MaterialPageRoute(
                        builder: (_) => DockDashboardPage(
                          initialStats: signalR?.systemStats.value,
                          signalRService: signalR,
                          pcName:
                              targetPc?.name ?? activePc?.name ?? 'Command PC',
                          onLockPc: hasTargetClient
                              ? _controller.lockTargetPc
                              : null,
                          onCaptureScreen: hasTargetClient
                              ? () => _controller.captureScreenshot(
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
                  client: _controller.targetClient,
                  targetPc: targetPc,
                  onOpenTrackpad: () {
                    Navigator.of(context).push(
                      MaterialPageRoute(
                        builder: (_) => TrackpadPage(
                          client: _controller.targetClient,
                          initialPc: targetPc,
                          availablePcs: _controller.activityPcs,
                          clientForPc: _controller.clientForPc,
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
                SecurityCenterCard(client: _controller.targetClient),
              ],
            ),
          ),
        );
      },
    );
  }
}
