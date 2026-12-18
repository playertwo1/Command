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
import '../routines/routine_builder_page.dart';
import '../security/security_center_card.dart';
import '../services/android_shortcut_service.dart';
import '../services/biometric_guard_service.dart';
import '../services/signalr_service.dart';
import '../transfers/remote_file_manager_page.dart';
import '../transfers/share_receiver_sheet.dart';
import 'friendly_pc_error.dart';
import 'local_quick_command_bar.dart';
import 'pc_overview_controller.dart';
import 'pc_switcher_modal.dart';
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
    this.guardService,
  });

  final bool isFullscreen;
  final VoidCallback onToggleFullscreen;
  final PcOverviewController? controller;
  final SignalRService? signalRService;
  final CommandClient? client;
  final CommandClient Function(SavedPc pc)? clientForPc;
  final ValueNotifier<AndroidShortcutRequest?>? shortcutRequestNotifier;
  final BiometricGuardService? guardService;

  @override
  State<ActionsPage> createState() => _ActionsPageState();
}

class _ActionsPageState extends State<ActionsPage> {
  static const _shareUpload = MethodChannel('command/share_upload');

  PcOverviewController? _ownedController;
  final GlobalKey _screenshotCardKey = GlobalKey();
  bool _shortcutReady = false;

  PcOverviewController get _controller =>
      widget.controller ?? _ownedController!;

  BiometricGuardService get _guard =>
      widget.guardService ?? BiometricGuardService.instance;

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

  Future<void> _initialize() async {
    await _controller.initialize();
    _shortcutReady = true;
    unawaited(_controller.ensureRoutinesLoaded());
    _consumePendingShortcutRequest();
  }

  @override
  void didUpdateWidget(covariant ActionsPage oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.shortcutRequestNotifier != widget.shortcutRequestNotifier) {
      oldWidget.shortcutRequestNotifier?.removeListener(
        _onShortcutRequestChanged,
      );
      widget.shortcutRequestNotifier?.addListener(_onShortcutRequestChanged);
      if (_shortcutReady) _consumePendingShortcutRequest();
    }
  }

  @override
  void dispose() {
    widget.shortcutRequestNotifier?.removeListener(_onShortcutRequestChanged);
    _ownedController?.dispose();
    super.dispose();
  }

  void _onShortcutRequestChanged() {
    if (!_shortcutReady) return;
    _consumePendingShortcutRequest();
  }

  void _consumePendingShortcutRequest() {
    final notifier = widget.shortcutRequestNotifier;
    final request = notifier?.value;
    if (request == null || !mounted) return;
    if (request.action != AndroidShortcutAction.captureScreen) return;
    notifier!.value = null;
    unawaited(_handleScreenshotShortcut());
  }

  Future<void> _handleScreenshotShortcut() async {
    if (!mounted) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      final ctx = _screenshotCardKey.currentContext;
      if (ctx != null) {
        Scrollable.ensureVisible(
          ctx,
          duration: const Duration(milliseconds: 250),
          curve: Curves.easeOut,
          alignment: 0.1,
        );
      }
    });
    await _controller.captureScreenshot();
  }

  Future<void> _handleSwitchPc(SavedPc pc) async {
    final switched = await _controller.switchPc(pc);
    if (switched && mounted) {
      unawaited(_controller.fetchRoutines());
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            tr('Alternado com sucesso para "{name}".', {'name': pc.name}),
          ),
          backgroundColor: const Color(0xFF34D5A0),
          duration: const Duration(seconds: 2),
        ),
      );
    }
  }

  void _openPcSwitcher(BuildContext context) {
    showPcSwitcherModal(
      context: context,
      savedPcs: _controller.savedPcs,
      currentPc: _controller.targetPc ?? _controller.currentPc,
      onSelectPc: _handleSwitchPc,
      onManagePcs: () async {
        await Navigator.of(context).pushNamed('/config');
        await _controller.loadPc();
      },
    );
  }

  Future<void> _openRoutineBuilder({
    RoutineDefinitionData? initialRoutine,
  }) async {
    final client = _controller.targetClient;
    if (client == null) {
      _showShareError(tr('Nenhum PC conectado está selecionado.'));
      return;
    }
    var refreshed = false;
    final saved = await Navigator.of(context).push<RoutineDefinitionData>(
      MaterialPageRoute(
        builder: (_) => RoutineBuilderPage(
          client: client,
          initialRoutine: initialRoutine,
          onSaved: (_) {
            refreshed = true;
            unawaited(_controller.fetchRoutines());
          },
        ),
      ),
    );
    if (mounted && saved != null && !refreshed) {
      await _controller.fetchRoutines();
    }
  }

  Future<void> _handleRunRoutine(RoutineDefinitionData routine) async {
    final authorized = await _guard.confirmCriticalAction(
      context,
      actionTitle: '${tr('Executar Rotina')}: ${routine.name}',
    );
    if (!authorized || !mounted) return;

    try {
      await _controller.executeRoutine(routine);
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              tr('Rotina "{name}" executada.', {'name': routine.name}),
            ),
            backgroundColor: const Color(0xFF34D5A0),
          ),
        );
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              tr('Falha ao executar rotina: {error}', {
                'error': friendlyPcError(e),
              }),
            ),
            backgroundColor: const Color(0xFFF87171),
          ),
        );
      }
    }
  }

  Widget _buildRoutinesCard(ThemeData theme) {
    final hasTargetClient = _controller.targetClient != null;
    final routines = _controller.routines;
    final loadingRoutines = _controller.loadingRoutines;
    final routinesError = _controller.routinesError;
    final runningRoutineId = _controller.runningRoutineId;

    return Card(
      key: const ValueKey('actions_routines_card'),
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
                        Icons.auto_mode,
                        size: 20,
                        color: Color(0xFFA78BFA),
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Text(
                          tr('Rotinas'),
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
                  icon: const Icon(Icons.refresh, size: 18),
                  tooltip: tr('Atualizar lista'),
                  onPressed: (!hasTargetClient || loadingRoutines)
                      ? null
                      : _controller.fetchRoutines,
                ),
                IconButton(
                  key: const ValueKey('actions_add_routine_button'),
                  icon: const Icon(
                    Icons.add_circle_outline,
                    size: 20,
                    color: Color(0xFFA78BFA),
                  ),
                  tooltip: tr('Nova Rotina'),
                  onPressed: hasTargetClient
                      ? () => _openRoutineBuilder()
                      : null,
                ),
              ],
            ),
            const SizedBox(height: 6),
            if (!hasTargetClient)
              Text(
                tr('Nenhum PC conectado está selecionado.'),
                style: theme.textTheme.bodySmall?.copyWith(
                  color: theme.colorScheme.onSurfaceVariant,
                ),
              )
            else ...[
              if (routinesError != null) ...[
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
                          routinesError,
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
              if (loadingRoutines && routines.isEmpty)
                const Padding(
                  padding: EdgeInsets.symmetric(vertical: 12),
                  child: Center(
                    child: CircularProgressIndicator(strokeWidth: 2),
                  ),
                )
              else if (routines.isEmpty)
                Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    Expanded(
                      child: Text(
                        tr('Nenhuma rotina salva neste PC.'),
                        style: theme.textTheme.bodySmall?.copyWith(
                          color: theme.colorScheme.onSurfaceVariant,
                        ),
                      ),
                    ),
                    const SizedBox(width: 8),
                    OutlinedButton.icon(
                      key: const ValueKey('actions_empty_add_routine_button'),
                      style: OutlinedButton.styleFrom(
                        visualDensity: VisualDensity.compact,
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(8),
                        ),
                      ),
                      onPressed: () => _openRoutineBuilder(),
                      icon: const Icon(Icons.add, size: 16),
                      label: Text(tr('Nova Rotina')),
                    ),
                  ],
                )
              else
                ListView.separated(
                  shrinkWrap: true,
                  physics: const NeverScrollableScrollPhysics(),
                  itemCount: routines.length,
                  separatorBuilder: (_, __) =>
                      const Divider(height: 8, thickness: 0.3),
                  itemBuilder: (context, index) {
                    final routine = routines[index];
                    final isRunning = runningRoutineId == routine.id;
                    final anyRunning = runningRoutineId != null;
                    final stepCount = routine.steps.length;
                    final subtitleText = routine.description.isNotEmpty
                        ? routine.description
                        : (stepCount == 1
                              ? tr('1 passo')
                              : tr('{count} passos', {'count': stepCount}));
                    return ListTile(
                      contentPadding: EdgeInsets.zero,
                      dense: true,
                      title: Text(
                        routine.name,
                        style: const TextStyle(
                          fontWeight: FontWeight.w600,
                          fontSize: 13.5,
                        ),
                      ),
                      subtitle: Text(
                        subtitleText,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 11.5,
                          color: theme.colorScheme.onSurfaceVariant,
                        ),
                      ),
                      trailing: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          IconButton(
                            key: ValueKey('edit_routine_${routine.id}'),
                            icon: const Icon(Icons.edit_outlined, size: 18),
                            tooltip: tr('Editar Rotina'),
                            onPressed: anyRunning
                                ? null
                                : () => _openRoutineBuilder(
                                    initialRoutine: routine,
                                  ),
                          ),
                          SizedBox(
                            height: 32,
                            child: OutlinedButton.icon(
                              key: ValueKey('run_routine_${routine.id}'),
                              style: OutlinedButton.styleFrom(
                                visualDensity: VisualDensity.compact,
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 10,
                                ),
                                shape: RoundedRectangleBorder(
                                  borderRadius: BorderRadius.circular(8),
                                ),
                              ),
                              icon: isRunning
                                  ? const SizedBox(
                                      width: 14,
                                      height: 14,
                                      child: CircularProgressIndicator(
                                        strokeWidth: 2,
                                      ),
                                    )
                                  : const Icon(
                                      Icons.play_arrow_rounded,
                                      size: 16,
                                    ),
                              label: Text(
                                isRunning
                                    ? tr('Executando...')
                                    : tr('Executar'),
                              ),
                              onPressed: anyRunning
                                  ? null
                                  : () => _handleRunRoutine(routine),
                            ),
                          ),
                        ],
                      ),
                    );
                  },
                ),
            ],
          ],
        ),
      ),
    );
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
    final hasTargetClient = _controller.targetClient != null;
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
                    onPressed: _controller.captureScreenshot,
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
                  onPressed: (!hasTargetClient || capturing)
                      ? null
                      : _controller.captureScreenshot,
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
                      if (targetPc != null || _controller.savedPcs.isNotEmpty)
                        Semantics(
                          button: true,
                          label: tr('Alternar PC ativo'),
                          child: InkWell(
                            key: const ValueKey('actions_pc_switcher_button'),
                            borderRadius: BorderRadius.circular(8),
                            onTap: () => _openPcSwitcher(context),
                            child: Padding(
                              padding: const EdgeInsets.symmetric(vertical: 2),
                              child: Row(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  Flexible(
                                    child: Text(
                                      targetPc?.name ?? tr('Selecione um PC'),
                                      overflow: TextOverflow.ellipsis,
                                      style: theme.textTheme.bodySmall?.copyWith(
                                        color: const Color(0xFFA78BFA),
                                        fontWeight: FontWeight.w600,
                                      ),
                                    ),
                                  ),
                                  const SizedBox(width: 2),
                                  const Icon(
                                    Icons.keyboard_arrow_down,
                                    size: 16,
                                    color: Color(0xFFA78BFA),
                                  ),
                                ],
                              ),
                            ),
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
            onRefresh: () async {
              await Future.wait([
                _controller.refreshAll(),
                _controller.fetchRoutines(),
              ]);
            },
            child: SingleChildScrollView(
              physics: const AlwaysScrollableScrollPhysics(),
              padding: const EdgeInsets.all(16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  LocalQuickCommandBar(
                    targetPcName: targetPc?.name ?? tr('Nenhum PC selecionado'),
                    onTriggerAction: _controller.executeConfirmedQuickCommand,
                  ),
                  const SizedBox(height: 12),
                  _buildRoutinesCard(theme),
                  const SizedBox(height: 12),
                  PowerControlCard(
                    client: _controller.targetClient,
                    targetPc: targetPc,
                    targetPcName: targetPc?.name,
                    savedMacAddress: targetPc?.wolConfig?.macAddress,
                    guardService: widget.guardService,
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
                  SecurityCenterCard(
                    client: _controller.targetClient,
                    guardService: widget.guardService,
                  ),
                ],
              ),
            ),
          ),
        );
      },
    );
  }
}
