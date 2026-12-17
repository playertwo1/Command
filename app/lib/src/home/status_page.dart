import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:command/core/core.dart';
import 'package:crypto/crypto.dart';
import 'package:file_picker/file_picker.dart';
import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../connection/pc_connections.dart';
import '../connection/pc_store.dart';
import '../connection/reconnection_fallback_service.dart';
import '../desktop_stream/desktop_live_stream_viewer.dart';
import '../desktop_stream/desktop_stream_controller.dart';
import '../dock/dock_dashboard_page.dart';
import '../power/power_control_card.dart';
import '../remote_input/remote_input_card.dart';
import '../remote_input/trackpad_page.dart';
import '../security/security_center_card.dart';
import '../services/health_alert_service.dart';
import '../services/signalr_service.dart';
import '../transfers/remote_file_manager_page.dart';
import '../transfers/share_receiver_sheet.dart';
import '../transfers/share_text_sheet.dart';
import 'export_health_report_sheet.dart';
import 'friendly_pc_error.dart';
import 'local_quick_command_bar.dart';
import 'pc_dashboard_card.dart';
import 'pc_switcher_modal.dart';
import 'status_activity_card.dart';
import 'status_activity_helper.dart';
import 'status_connection_section.dart';
import 'status_diagnostics_export_card.dart';
import 'status_health_alerts_banner.dart';
import 'status_history_sparkline_card.dart';
import 'status_latency_tracker.dart';
import 'status_metric_card.dart';
import 'status_pc_client_resolver.dart';
import 'status_screenshot_card.dart';
import 'status_telemetry_cards.dart';
import 'status_temp_history_card.dart';
import 'status_top_processes_card.dart';
import 'status_transfer_card.dart';

export 'friendly_pc_error.dart' show friendlyPcError;

/// Aba de Telemetria e Estado do PC (Command)
class StatusPage extends StatefulWidget {
  final bool isFullscreen;
  final VoidCallback onToggleFullscreen;
  final SignalRService? signalRService;
  final CommandClient? client;
  final CommandClient Function(SavedPc pc)? clientForPc;
  final HealthAlertService? healthAlertService;
  final ReconnectionFallbackService? fallbackService;

  const StatusPage({
    super.key,
    required this.isFullscreen,
    required this.onToggleFullscreen,
    this.signalRService,
    this.client,
    this.clientForPc,
    this.healthAlertService,
    this.fallbackService,
  });

  @override
  State<StatusPage> createState() => _StatusPageState();
}

class _StatusPageState extends State<StatusPage> {
  static const _shareUpload = MethodChannel('command/share_upload');

  SavedPc? _currentPc;
  List<SavedPc> _savedPcs = [];
  String? _targetPcId;
  bool _switchingPc = false;
  int _targetGeneration = 0;
  int _jobsGeneration = -1;
  int _transfersGeneration = -1;

  List<ActivityEntry> _jobs = [];
  Set<String> _unavailableActivityPcIds = {};
  String _activityPcFilter = 'all';
  bool _loadingJobs = false;

  ScreenshotInfo? _lastScreenshot;
  Uint8List? _lastScreenshotBytes;
  bool _capturingScreenshot = false;
  String? _screenshotError;

  List<TransferItem> _outboundFiles = [];
  bool _loadingTransfers = false;
  String? _transferError;
  final Set<String> _pendingDownloads = {};
  bool _uploadingInbound = false;
  bool _clipboardBusy = false;

  TopProcessesData? _topProcesses;
  bool _loadingProcesses = false;
  String? _processesError;

  bool _shareReady = false;

  final DesktopStreamController _streamController = DesktopStreamController();
  final StatusLatencyTracker _latencyTracker = StatusLatencyTracker();
  late StatusPcClientResolver _clientResolver;
  late HealthAlertService _healthAlertService;
  void Function()? _healthAlertCleanup;

  SignalRService _resolveSignalR() =>
      widget.signalRService ?? Injector.get<SignalRService>();

  CommandClient? get _client => _clientResolver.resolvePrimaryClient();

  ReconnectionFallbackService get _fallbackService {
    if (widget.fallbackService != null) return widget.fallbackService!;
    try {
      return Injector.get<ReconnectionFallbackService>();
    } catch (_) {
      return ReconnectionFallbackService();
    }
  }

  SavedPc? get _targetPc => _clientResolver.resolveTargetPc(
    savedPcs: _savedPcs,
    targetPcId: _targetPcId,
    currentPc: _currentPc,
  );

  List<SavedPc> get _activityPcs => _clientResolver.resolveActivityPcs(
    savedPcs: _savedPcs,
    currentPc: _currentPc,
  );

  List<ActivityEntry> get _visibleJobs =>
      StatusActivityHelper.filterJobs(_jobs, _activityPcFilter);

  CommandClient? get _targetClient => _clientResolver.resolveTargetClient(
    targetPc: _targetPc,
    currentPc: _currentPc,
  );

  CommandClient? _activityClientFor(SavedPc pc) => _clientResolver
      .resolveActivityClient(pc: pc, currentPc: _currentPc);

  void _registerHealthAlertEffect() {
    _healthAlertCleanup?.call();
    final signalR = _resolveSignalR();
    _healthAlertCleanup = effect(() {
      if (signalR.connectionStatus.value != 'Connected') return;
      final stats = signalR.systemStats.value;
      untracked(() {
        if (mounted) {
          _healthAlertService.evaluate(stats);
        }
      });
    });
  }

  @override
  void initState() {
    super.initState();
    _healthAlertService =
        widget.healthAlertService ?? HealthAlertService.instance;
    _healthAlertService.loadThresholds();
    _clientResolver = StatusPcClientResolver(
      primaryClientOverride: widget.client,
      clientForPc: widget.clientForPc,
    );
    _registerHealthAlertEffect();
    if (!kIsWeb && Platform.isAndroid) {
      _shareUpload.setMethodCallHandler((call) async {
        if (call.method == 'pending' && _shareReady) await _receiveSharedFiles();
      });
    }
    _initialize();
  }

  @override
  void didUpdateWidget(covariant StatusPage oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.client != widget.client ||
        oldWidget.clientForPc != widget.clientForPc) {
      _clientResolver = StatusPcClientResolver(
        primaryClientOverride: widget.client,
        clientForPc: widget.clientForPc,
      );
    }
    if (oldWidget.healthAlertService != widget.healthAlertService) {
      _healthAlertService =
          widget.healthAlertService ?? HealthAlertService.instance;
      _healthAlertService.loadThresholds();
    }
    if (oldWidget.signalRService != widget.signalRService ||
        oldWidget.healthAlertService != widget.healthAlertService) {
      _registerHealthAlertEffect();
    }
  }

  Future<void> _initialize() async {
    await _loadPc();
    _shareReady = true;
    if (!kIsWeb && Platform.isAndroid) unawaited(_receiveSharedFiles());
    await _loadAppsAndJobs();
  }

  @override
  void dispose() {
    _healthAlertCleanup?.call();
    _healthAlertCleanup = null;
    if (!kIsWeb && Platform.isAndroid) _shareUpload.setMethodCallHandler(null);
    _streamController.dispose();
    super.dispose();
  }

  Future<void> _loadPc({bool resetTarget = false}) async {
    try {
      final pcs = await PcStore.load();
      if (mounted) {
        setState(() {
          _savedPcs = pcs;
          _currentPc =
              pcs.where((p) => p.id == PcStore.currentId).firstOrNull ??
              (pcs.isNotEmpty ? pcs.first : null);
          if (resetTarget ||
              _targetPcId == null ||
              !pcs.any((pc) => pc.id == _targetPcId)) {
            _targetPcId = _currentPc?.id;
          }
        });
      }
    } catch (_) {}
  }

  Future<void> _loadAppsAndJobs() async {
    await Future.wait([
      _fetchJobs(),
      _fetchTransfers(),
      _fetchTopProcesses(),
      _measureLatency(),
    ]);
  }

  Future<void> _fetchJobs() async {
    final generation = _targetGeneration;
    if (_loadingJobs && _jobsGeneration == generation) return;
    _jobsGeneration = generation;
    if (mounted) setState(() => _loadingJobs = true);

    final result = await StatusActivityHelper.fetchAllJobs(
      pcs: _activityPcs,
      clientFor: _activityClientFor,
    );
    if (!mounted || generation != _targetGeneration) return;

    setState(() {
      _jobs = result.entries;
      _unavailableActivityPcIds = result.unavailablePcIds;
      _loadingJobs = false;
    });
  }

  Future<void> _captureScreenshot({bool rethrowOnError = false}) async {
    final client = _targetClient;
    if (client == null) {
      if (rethrowOnError) {
        throw StateError(tr('Nenhum PC conectado está selecionado.'));
      }
      return;
    }
    if (_capturingScreenshot) {
      if (rethrowOnError) {
        throw StateError(tr('Já existe uma captura de tela em andamento.'));
      }
      return;
    }

    setState(() {
      _capturingScreenshot = true;
      _screenshotError = null;
    });

    final reqId = 'sc_${DateTime.now().millisecondsSinceEpoch}';

    try {
      final info = await client.captureScreenshot(
        requestId: reqId,
        deviceId: _targetPc?.id,
      );

      final bytes = await client.getScreenshotBytes(
        info.id,
        deviceId: _targetPc?.id,
      );

      if (mounted) {
        setState(() {
          _lastScreenshot = info;
          _lastScreenshotBytes = bytes;
          _screenshotError = null;
        });
        _fetchJobs();
      }
    } catch (e) {
      if (mounted) {
        final raw = e.toString();
        String errStr = friendlyPcError(e);
        if (e is DioException) {
          final data = e.response?.data;
          final code = (data is Map) ? data['code']?.toString() : null;
          final status = e.response?.statusCode;
          if (status == 423 ||
              code == 'SESSION_LOCKED' ||
              code == 'SECURE_DESKTOP') {
            errStr = tr(
              'Acesso Bloqueado: A área de trabalho está bloqueada ou em tela segura do Windows (UAC). Desbloqueie o PC para capturar a tela.',
            );
          } else if (status == 503 || code == 'NOT_INTERACTIVE') {
            errStr = tr(
              'Sessão do Windows não interativa ou monitor indisponível.',
            );
          } else if (data is Map && data['error'] != null) {
            errStr = data['error'].toString();
          }
        } else if (raw.contains('423') || raw.contains('SESSION_LOCKED')) {
          errStr = tr(
            'Acesso Bloqueado: A área de trabalho está bloqueada ou em tela segura do Windows (UAC). Desbloqueie o PC para capturar a tela.',
          );
        }
        setState(() {
          _screenshotError = errStr;
        });
        _fetchJobs();
      }
      if (rethrowOnError) rethrow;
    } finally {
      if (mounted) {
        setState(() => _capturingScreenshot = false);
      }
    }
  }

  Future<void> _clearJobs() async {
    final activityPcs = _activityPcs;
    final pcs = activityPcs
        .where((pc) => _activityPcFilter == 'all' || pc.id == _activityPcFilter)
        .toList();
    if (pcs.isEmpty) return;

    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(tr('Limpar histórico')),
        content: Text(
          tr('Remover a atividade dos PCs: {pcs}?', {
            'pcs': pcs
                .map((pc) => StatusActivityHelper.pcLabel(pc, activityPcs))
                .join(', '),
          }),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: Text(tr('Cancelar')),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: Text(tr('Limpar')),
          ),
        ],
      ),
    );
    if (confirmed != true) return;

    final result = await StatusActivityHelper.clearJobsForPcs(
      pcs: pcs,
      clientFor: _activityClientFor,
    );
    if (!mounted) return;

    setState(() {
      _jobs = _jobs
          .where((entry) => !result.clearedPcIds.contains(entry.pc.id))
          .toList();
      _unavailableActivityPcIds = {
        ..._unavailableActivityPcIds,
        ...result.failedPcIds,
      };
    });

    final clearedNames = pcs
        .where((pc) => result.clearedPcIds.contains(pc.id))
        .map((pc) => StatusActivityHelper.pcLabel(pc, activityPcs))
        .join(', ');
    final failedNames = pcs
        .where((pc) => result.failedPcIds.contains(pc.id))
        .map((pc) => StatusActivityHelper.pcLabel(pc, activityPcs))
        .join(', ');
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(
          result.failedPcIds.isEmpty
              ? tr('Histórico de {pcs} limpo.', {'pcs': clearedNames})
              : tr('Limpo em {ok}; falhou em {failed}.', {
                  'ok': clearedNames.isEmpty ? '—' : clearedNames,
                  'failed': failedNames,
                }),
        ),
      ),
    );
  }

  Future<void> _fetchTransfers() async {
    final client = _targetClient;
    if (client == null) return;
    final generation = _targetGeneration;
    if (_loadingTransfers && _transfersGeneration == generation) return;
    _transfersGeneration = generation;
    if (mounted) {
      setState(() {
        _loadingTransfers = true;
        _transferError = null;
      });
    }
    try {
      final files = await client.listOutboundTransfers(deviceId: _targetPc?.id);
      if (mounted && generation == _targetGeneration) {
        setState(() {
          _outboundFiles = files;
          _transferError = null;
        });
      }
    } catch (e) {
      if (mounted && generation == _targetGeneration) {
        setState(() {
          _transferError = friendlyPcError(e);
        });
      }
    } finally {
      if (mounted && generation == _targetGeneration) {
        setState(() => _loadingTransfers = false);
      }
    }
  }

  Future<void> _downloadFile(TransferItem file) async {
    final client = _targetClient;
    if (client == null || _pendingDownloads.contains(file.fileName)) return;

    setState(() => _pendingDownloads.add(file.fileName));

    try {
      final downloadData = await client.downloadOutboundFile(
        file.fileName,
        deviceId: _targetPc?.id,
      );

      final calculatedHash = sha256.convert(downloadData.bytes).toString();
      final expectedHash = downloadData.checksumSha256;

      final isValid =
          expectedHash.isNotEmpty &&
          calculatedHash.toLowerCase() == expectedHash.toLowerCase();

      if (mounted) {
        if (isValid) {
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(
              content: Text(
                tr('{fileName}: Download concluído! SHA-256 verificado ({v}...)', {
                  'fileName': file.fileName,
                  'v': calculatedHash.substring(0, 8),
                }),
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
                  {'fileName': file.fileName},
                ),
              ),
              backgroundColor: Colors.redAccent,
            ),
          );
        }
      }
      await _fetchJobs();
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              tr('Falha ao baixar o arquivo: {error}', {
                'error': friendlyPcError(e),
              }),
            ),
            backgroundColor: const Color(0xFFF87171),
          ),
        );
      }
    } finally {
      if (mounted) {
        setState(() => _pendingDownloads.remove(file.fileName));
      }
    }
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

  Future<void> _receiveSharedFiles() async {
    if (!mounted || _uploadingInbound) return;
    setState(() => _uploadingInbound = true);
    try {
      while (mounted) {
        final source = await _shareUpload.invokeMapMethod<String, dynamic>(
          'next',
        );
        if (source == null) break;
        final isText = source['type'] == 'text';
        final client = _targetClient;
        if (client == null) {
          if (!isText && source['id'] != null) {
            await _shareUpload.invokeMethod<void>('release', {
              'id': source['id'],
            });
          }
          _showShareError(
            isText
                ? tr('Pareie um PC e compartilhe o texto novamente.')
                : tr('Pareie um PC e compartilhe o arquivo novamente.'),
          );
        } else if (isText) {
          final text = source['text'] as String? ?? '';
          if (text.isNotEmpty && mounted) {
            await _showTextShareSheet(
              client: client,
              target: _targetPc,
              text: text,
              subject: source['subject'] as String?,
            );
          }
        } else {
          await _showAndroidUpload(source, client, _targetPc);
        }
      }
    } on MissingPluginException {
      // A entrada por Compartilhar funciona pelo Android.
    } on PlatformException {
      _showShareError(
        tr(
          'A origem não permite retomar a leitura. Salve uma cópia local e escolha-a no Command.',
        ),
      );
    } finally {
      if (mounted) setState(() => _uploadingInbound = false);
    }
  }

  Future<void> _showTextShareSheet({
    required CommandClient client,
    required SavedPc? target,
    required String text,
    String? subject,
  }) {
    return showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (_) => ShareTextSheet(
        text: text,
        subject: subject,
        client: client,
        targetPc: target,
      ),
    );
  }

  String _clipboardPreview(String text) {
    final compact = text.replaceAll(RegExp(r'\s+'), ' ').trim();
    if (compact.length <= 48) return compact;
    return '${compact.substring(0, 48)}…';
  }

  Future<void> _sendClipboardToPc() async {
    if (_clipboardBusy) return;
    final client = _targetClient;
    if (client == null) {
      _showShareError(
        tr('Nenhum PC pareado. Pareie um PC para sincronizar a área de transferência.'),
      );
      return;
    }

    setState(() => _clipboardBusy = true);
    try {
      final data = await Clipboard.getData(Clipboard.kTextPlain);
      final text = data?.text;
      if (text == null || text.isEmpty) {
        _showShareError(tr('A área de transferência deste dispositivo está vazia.'));
        return;
      }
      if (utf8.encode(text).length > kMaxClipboardUtf8Bytes) {
        _showShareError(tr('O texto excede o limite de 64 KiB.'));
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
      _showShareError(tr('O texto excede o limite de 64 KiB.'));
    } on ClipboardUnauthorizedException {
      _showShareError(tr('Permissão expirada. Confira o pareamento com o PC.'));
    } catch (_) {
      _showShareError(
        tr('Não foi possível enviar o texto para o PC. Confira a conexão.'),
      );
    } finally {
      if (mounted) setState(() => _clipboardBusy = false);
    }
  }

  Future<void> _pullPcClipboard() async {
    if (_clipboardBusy) return;
    final client = _targetClient;
    if (client == null) {
      _showShareError(
        tr('Nenhum PC pareado. Pareie um PC para sincronizar a área de transferência.'),
      );
      return;
    }

    setState(() => _clipboardBusy = true);
    try {
      final payload = await client.getClipboardText();
      if (!payload.hasText || payload.text == null || payload.text!.isEmpty) {
        _showShareError(tr('A área de transferência do PC não contém texto.'));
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
      _showShareError(tr('A área de transferência do PC excede o limite de 64 KiB.'));
    } on ClipboardUnauthorizedException {
      _showShareError(tr('Permissão expirada. Confira o pareamento com o PC.'));
    } catch (_) {
      _showShareError(
        tr('Não foi possível ler a área de transferência do PC. Confira a conexão.'),
      );
    } finally {
      if (mounted) setState(() => _clipboardBusy = false);
    }
  }

  Widget _buildClipboardCard() {
    final theme = Theme.of(context);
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
                      padding: const EdgeInsets.symmetric(vertical: 10, horizontal: 12),
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(10),
                      ),
                    ),
                    icon: const Icon(Icons.upload_rounded, size: 16),
                    label: Text(
                      tr('Enviar área de transferência'),
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 12),
                    ),
                    onPressed: _clipboardBusy ? null : _sendClipboardToPc,
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: OutlinedButton.icon(
                    key: const Key('home-pull-clipboard-button'),
                    style: OutlinedButton.styleFrom(
                      padding: const EdgeInsets.symmetric(vertical: 10, horizontal: 12),
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(10),
                      ),
                    ),
                    icon: const Icon(Icons.download_rounded, size: 16),
                    label: Text(
                      tr('Trazer do PC'),
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 12),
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
        onCompleted: _fetchJobs,
      ),
    );
  }

  Future<void> _pickAndSendFile() async {
    final client = _targetClient;
    final target = _targetPc;
    if (client == null || _uploadingInbound) return;

    setState(() => _uploadingInbound = true);
    try {
      if (!kIsWeb && Platform.isAndroid) {
        final source = await _shareUpload.invokeMapMethod<String, dynamic>(
          'pick',
        );
        if (source != null) await _showAndroidUpload(source, client, target);
        return;
      }
      final picked = (await FilePicker.pickFiles(withData: false))?.files.single;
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
    } catch (_) {
      _showShareError(tr('Não foi possível abrir o arquivo escolhido.'));
    } finally {
      if (mounted) {
        setState(() => _uploadingInbound = false);
        if (!kIsWeb && Platform.isAndroid) unawaited(_receiveSharedFiles());
      }
    }
  }

  Future<void> _fetchTopProcesses() async {
    final client = _targetClient;
    if (client == null || _loadingProcesses) return;
    if (mounted) setState(() => _loadingProcesses = true);
    try {
      final procs = await client.getTopProcesses();
      if (mounted) {
        setState(() {
          _topProcesses = procs;
          _processesError = null;
        });
      }
    } catch (e) {
      if (mounted) setState(() => _processesError = friendlyPcError(e));
    } finally {
      if (mounted) setState(() => _loadingProcesses = false);
    }
  }

  Future<void> _measureLatency() async {
    final measurement = await _latencyTracker.measure(_client);
    if (mounted && measurement != null) {
      setState(() {});
    }
  }

  Future<void> _handleSwitchPc(SavedPc pc) async {
    if (_switchingPc || pc.id == _currentPc?.id) return;
    setState(() {
      _switchingPc = true;
      _targetGeneration++;
      _outboundFiles = [];
    });
    try {
      final previous = await PcStore.current();
      await PcStore.select(pc);
      final client = _client;
      if (client != null) {
        client.setBaseUrl(pc.baseUrl);
        client.setApiKey(pc.apiKey);
      }
      final signalR = widget.signalRService;
      if (signalR != null) {
        await signalR.updateUrl(pc.baseUrl, apiKey: pc.apiKey);
      } else {
        try {
          await Injector.get<SignalRService>().updateUrl(
            pc.baseUrl,
            apiKey: pc.apiKey,
          );
        } catch (_) {}
      }
      await _loadPc(resetTarget: true);
      try {
        await Injector.get<PcConnections>().onFocusChanged(previous);
      } catch (_) {} // Testes de widget rodam sem o binding.
      await _loadAppsAndJobs();
      if (mounted) {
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
    } finally {
      if (mounted) setState(() => _switchingPc = false);
    }
  }

  Future<void> _executeConfirmedQuickCommand(QuickCommandAction action) async {
    final client = _targetClient;
    if (client == null) {
      throw StateError(tr('Nenhum PC conectado está selecionado.'));
    }
    final reqId = 'quick_${DateTime.now().microsecondsSinceEpoch}';
    if (action.actionType == 'app.launch') {
      final job = await client.launchApp(action.targetId, requestId: reqId);
      await _fetchJobs();
      if (job.status != 'succeeded') {
        throw StateError(
          job.errorMessage ??
              tr('O Bridge não confirmou a abertura do aplicativo.'),
        );
      }
    } else if (action.actionType == 'app.kill') {
      final job = await client.killApp(
        action.targetId,
        requestId: reqId,
        confirmed: true,
      );
      await _fetchJobs();
      if (job.status != 'succeeded') {
        throw StateError(
          job.errorMessage ??
              tr('O Bridge não confirmou o encerramento do aplicativo.'),
        );
      }
    } else if (action.actionType == 'screenshot.capture') {
      await _captureScreenshot(rethrowOnError: true);
    } else {
      throw StateError(tr('Ação local não autorizada.'));
    }
  }

  void _openExportReportSheet(BuildContext context, SystemStats? stats) {
    showExportHealthReportSheet(
      context: context,
      pc: _currentPc,
      stats: stats,
      topProcesses: _topProcesses,
      latencyMs: _latencyTracker.latencyMs,
      jitterMs: _latencyTracker.jitterMs,
    );
  }

  void _openPcSwitcher(BuildContext context) {
    showPcSwitcherModal(
      context: context,
      savedPcs: _savedPcs,
      currentPc: _currentPc,
      onSelectPc: _handleSwitchPc,
      onManagePcs: () => Navigator.of(context).pushNamed('/config'),
    );
  }

  void _openRemoteFileManager(BuildContext context) {
    final pc = _currentPc;
    final effectiveClient =
        _client ??
        CommandClient(
          baseUrl: pc != null
              ? 'http://${pc.ip}:${pc.port}'
              : 'http://10.0.2.2:4787',
        );
    Navigator.of(context).push(
      MaterialPageRoute(
        builder: (_) => RemoteFileManagerPage(
          client: _targetClient ?? effectiveClient,
          deviceId: _targetPc?.id,
          targetPcName: _targetPc?.name,
        ),
      ),
    );
  }

  Widget _buildPcDashboardCard() {
    PcConnections? connections;
    try {
      connections = Injector.get<PcConnections>();
    } catch (_) {}
    final primary = _currentPc;
    final secondary =
        connections?.secondaryPc ??
        _savedPcs.where((pc) => pc.id != primary?.id).firstOrNull;
    SignalRService? primaryConnection = widget.signalRService;
    if (primaryConnection == null) {
      try {
        primaryConnection = Injector.get<SignalRService>();
      } catch (_) {}
    }
    return PcDashboardCard(
      primaryPc: primary,
      secondaryPc: secondary,
      primaryConnection: primaryConnection,
      secondaryConnection: connections?.secondary,
      targetPcId: _targetPc?.id,
      onTargetSelected: _handleSwitchPc,
    );
  }

  Widget _buildLiveStreamCard() {
    final config = _clientResolver.resolveLiveStreamConfig(
      currentPc: _currentPc,
    );
    return DesktopLiveStreamViewer(
      controller: _streamController,
      baseUrl: config.baseUrl,
      apiKey: config.apiKey,
      client: config.client,
    );
  }

  @override
  Widget build(BuildContext context) {
    final signalR = _resolveSignalR();
    final theme = Theme.of(context);

    return Scaffold(
      floatingActionButton: FloatingActionButton(
        onPressed: widget.onToggleFullscreen,
        mini: true,
        backgroundColor: theme.colorScheme.surfaceContainerHighest.withValues(
          alpha: 0.7,
        ),
        foregroundColor: theme.colorScheme.onSurface,
        child: Icon(
          widget.isFullscreen ? Icons.fullscreen_exit : Icons.fullscreen,
        ),
      ),
      appBar: widget.isFullscreen
          ? null
          : AppBar(
              title: Row(
                children: [
                  const Icon(Icons.monitor_heart_outlined, size: 22),
                  const SizedBox(width: 8),
                  Text(tr('Status')),
                ],
              ),
              actions: [
                if (_savedPcs.length > 1)
                  IconButton(
                    icon: const Icon(Icons.swap_horiz),
                    tooltip: tr('Alternar PC ativo'),
                    onPressed: () => _openPcSwitcher(context),
                  ),
                IconButton(
                  key: const ValueKey('export_health_report_button'),
                  icon: const Icon(Icons.share_outlined),
                  tooltip: tr('Exportar Diagnóstico'),
                  onPressed: () =>
                      _openExportReportSheet(context, signalR.systemStats.value),
                ),
                IconButton(
                  icon: const Icon(Icons.settings),
                  tooltip: tr('Configurações'),
                  onPressed: () async {
                    await Navigator.of(context).pushNamed('/config');
                    await _loadPc();
                  },
                ),
              ],
            ),
      body: RefreshIndicator(
        onRefresh: () async {
          await _loadPc();
          await Future.delayed(const Duration(milliseconds: 300));
        },
        child: ListView(
          padding: const EdgeInsets.all(16),
          children: [
            _buildPcDashboardCard(),
            const SizedBox(height: 12),
            Watch((context) {
              final isConnected = signalR.connectionStatus.value == 'Connected';
              final currentUrl = signalR.currentUrl.value;
              return StatusConnectionSection(
                isConnected: isConnected,
                activePc: _currentPc,
                currentUrl: currentUrl,
                batteryBadge: Watch(
                  (context) => StatusConnectionSection.buildBatteryBadge(
                    signalR.systemStats.value,
                  ),
                ),
                canSwitchPc: _savedPcs.length > 1,
                latencyMs: _latencyTracker.latencyMs,
                jitterMs: _latencyTracker.jitterMs,
                onReconnect: () async {
                  final activePc = _currentPc;
                  if (activePc != null) {
                    var targetIp = activePc.ip;
                    if (!kIsWeb && !signalR.isRevoked.value) {
                      try {
                        final resolvedIp = await _fallbackService
                            .resolveWorkingAddress(activePc);
                        if (resolvedIp != null && resolvedIp.isNotEmpty) {
                          targetIp = resolvedIp;
                        }
                      } catch (_) {
                        // Mantém o IP salvo se a resolução falhar.
                      }
                    }
                    final targetBaseUrl = 'http://$targetIp:${activePc.port}';
                    final client = _client;
                    if (client != null) {
                      client.setBaseUrl(targetBaseUrl);
                      if (activePc.apiKey != null) {
                        client.setApiKey(activePc.apiKey);
                      }
                    }
                    await signalR.updateUrl(
                      targetBaseUrl,
                      apiKey: activePc.apiKey,
                    );
                    await _loadPc();
                  }
                  await _loadAppsAndJobs();
                },
                onOpenSettings: () async {
                  await Navigator.of(context).pushNamed('/config');
                  await _loadPc();
                },
                onOpenPcSwitcher: () => _openPcSwitcher(context),
                onMeasureLatency: _measureLatency,
              );
            }),
            ListenableBuilder(
              listenable: _healthAlertService,
              builder: (context, _) {
                final alerts = _healthAlertService.activeAlerts;
                if (alerts.isEmpty) return const SizedBox.shrink();
                return StatusHealthAlertsBanner(
                  alerts: alerts,
                  onDismiss: _healthAlertService.dismissAlert,
                );
              },
            ),
            const SizedBox(height: 16),
            Watch((context) {
              final stats = signalR.systemStats.value;
              return GridView.count(
                crossAxisCount: 2,
                shrinkWrap: true,
                physics: const NeverScrollableScrollPhysics(),
                mainAxisSpacing: 12,
                crossAxisSpacing: 12,
                childAspectRatio: 1.25,
                children: [
                  StatusMetricCard(
                    title: 'CPU',
                    value: '${stats.cpuUsage.toStringAsFixed(1)}%',
                    subvalue: tr('Uso do processador'),
                    progress: (stats.cpuUsage / 100.0).clamp(0.0, 1.0),
                    icon: Icons.memory,
                    tempC: stats.cpuTempC,
                    showTempBadge: true,
                  ),
                  StatusMetricCard(
                    title: 'RAM',
                    value: '${stats.ramUsedPercent.toStringAsFixed(1)}%',
                    subvalue:
                        '${stats.ramUsedGb.toStringAsFixed(1)} / ${stats.ramTotalGb.toStringAsFixed(1)} GB',
                    progress: (stats.ramUsedPercent / 100.0).clamp(0.0, 1.0),
                    icon: Icons.storage,
                  ),
                  StatusMetricCard(
                    title: tr('Disco'),
                    value: '${stats.diskUsage.toStringAsFixed(1)}%',
                    subvalue:
                        '${(stats.diskTotalGb - stats.diskAvailableGb).toStringAsFixed(0)} / ${stats.diskTotalGb.toStringAsFixed(0)} GB',
                    progress: (stats.diskUsage / 100.0).clamp(0.0, 1.0),
                    icon: Icons.disc_full_outlined,
                  ),
                  StatusMetricCard(
                    title: 'GPU',
                    value: '${stats.gpuUsage.toStringAsFixed(1)}%',
                    subvalue: tr('Vídeo / 3D Engine'),
                    progress: (stats.gpuUsage / 100.0).clamp(0.0, 1.0),
                    icon: Icons.videogame_asset_outlined,
                    tempC: stats.gpuTempC,
                    showTempBadge: true,
                  ),
                ],
              );
            }),
            Watch((context) {
              final stats = signalR.systemStats.value;
              if (stats.history.isEmpty) return const SizedBox.shrink();
              return Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  const SizedBox(height: 12),
                  StatusHistorySparklineCard(stats: stats),
                  const SizedBox(height: 12),
                  StatusTempHistoryCard(stats: stats),
                ],
              );
            }),
            Watch((context) {
              final disks = signalR.systemStats.value.disks;
              if (disks.isEmpty) return const SizedBox.shrink();
              return Padding(
                padding: const EdgeInsets.only(top: 12),
                child: StatusDiskVolumesCard(disks: disks),
              );
            }),
            const SizedBox(height: 12),
            Watch((context) {
              final stats = signalR.systemStats.value;
              return StatusNetworkCard(
                netDown: stats.netDown,
                netUp: stats.netUp,
              );
            }),
            const SizedBox(height: 12),
            Watch((context) {
              return StatusUptimeCard(
                formattedUptime: signalR.systemStats.value.formattedUptime,
              );
            }),
            const SizedBox(height: 12),
            LocalQuickCommandBar(
              targetPcName: _targetPc?.name ?? tr('Nenhum PC selecionado'),
              onTriggerAction: _executeConfirmedQuickCommand,
            ),
            const SizedBox(height: 12),
            _buildLiveStreamCard(),
            const SizedBox(height: 12),
            StatusScreenshotCard(
              lastScreenshot: _lastScreenshot,
              lastScreenshotBytes: _lastScreenshotBytes,
              capturing: _capturingScreenshot,
              error: _screenshotError,
              onCapture: _captureScreenshot,
            ),
            const SizedBox(height: 12),
            StatusTransferCard(
              targetPcName: _targetPc?.name,
              outboundFiles: _outboundFiles,
              loading: _loadingTransfers,
              error: _transferError,
              pendingDownloads: _pendingDownloads,
              uploadingInbound: _uploadingInbound,
              onOpenRemoteFileManager: () => _openRemoteFileManager(context),
              onRefresh: _fetchTransfers,
              onDownloadFile: _downloadFile,
              onPickAndSendFile: _pickAndSendFile,
            ),
            const SizedBox(height: 12),
            _buildClipboardCard(),
            const SizedBox(height: 12),
            StatusTopProcessesCard(
              topProcesses: _topProcesses,
              loading: _loadingProcesses,
              error: _processesError,
              onRefresh: _fetchTopProcesses,
            ),
            const SizedBox(height: 12),
            StatusDiagnosticsExportCard(
              onExport: () =>
                  _openExportReportSheet(context, signalR.systemStats.value),
            ),
            const SizedBox(height: 12),
            PowerControlCard(
              client: _targetClient,
              targetPc: _targetPc,
              targetPcName: _targetPc?.name,
              savedMacAddress: _targetPc?.wolConfig?.macAddress,
              onWakeConfigSaved: (_) => _loadPc(),
              onOpenDockMode: () {
                Navigator.of(context).push(
                  MaterialPageRoute(
                    builder: (_) => DockDashboardPage(
                      stats: signalR.systemStats.value,
                      pcName: _currentPc?.name ?? 'Command PC',
                      onCaptureScreen: _captureScreenshot,
                    ),
                  ),
                );
              },
            ),
            const SizedBox(height: 12),
            RemoteInputCard(
              client: _targetClient,
              targetPc: _targetPc,
              onOpenTrackpad: () {
                Navigator.of(context).push(
                  MaterialPageRoute(
                    builder: (_) => TrackpadPage(
                      client: _targetClient,
                      initialPc: _targetPc,
                      availablePcs: _activityPcs,
                      clientForPc: widget.clientForPc,
                    ),
                  ),
                );
              },
            ),
            const SizedBox(height: 12),
            SecurityCenterCard(client: _targetClient),
            const SizedBox(height: 12),
            StatusActivityCard(
              activityPcs: _activityPcs,
              visibleJobs: _visibleJobs,
              unavailablePcIds: _unavailableActivityPcIds,
              selectedFilter: _activityPcFilter,
              loading: _loadingJobs,
              onFilterChanged: (value) =>
                  setState(() => _activityPcFilter = value),
              onRefresh: _fetchJobs,
              onClear: _clearJobs,
            ),
          ],
        ),
      ),
    );
  }
}
