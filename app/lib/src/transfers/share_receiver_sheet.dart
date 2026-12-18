import 'dart:async';
import 'package:uuid/uuid.dart';
import 'package:material_ui/material_ui.dart';
import 'package:command/core/core.dart';
import 'package:shared_preferences/shared_preferences.dart';
import '../connection/pc_store.dart';
import '../services/mobile_notification_service.dart';

class ShareReceiverSheet extends StatefulWidget {
  final String fileName;
  final int fileSize;
  final Stream<List<int>> Function(int, int) openRead;
  final CommandClient client;
  final SavedPc? targetPc;
  final VoidCallback? onCompleted;
  final MobileNotificationService? notificationService;

  const ShareReceiverSheet({
    super.key,
    required this.fileName,
    required this.fileSize,
    required this.openRead,
    required this.client,
    this.targetPc,
    this.onCompleted,
    this.notificationService,
  });

  @override
  State<ShareReceiverSheet> createState() => _ShareReceiverSheetState();
}

class _ShareReceiverSheetState extends State<ShareReceiverSheet> {
  bool _isUploading = false;
  String? _errorMessage;
  bool _isSuccess = false;
  int _confirmed = 0;
  UploadPhase _phase = UploadPhase.connecting;
  CancelToken? _cancelToken;
  String _sessionId = const Uuid().v4();
  String? _deviceId;
  String? _conflictPolicy;
  List<DestinationFolder> _destinations = [];
  String _selectedId = 'inbound';

  @override
  void initState() {
    super.initState();
    _loadDestinations();
  }

  String get _lastDestinationKey =>
      'share_last_destination_${widget.targetPc?.id ?? 'default'}';

  DestinationFolder? get _selected {
    for (final d in _destinations) {
      if (d.id == _selectedId) return d;
    }
    return null;
  }

  // Sem pastas cadastradas (ou PC antigo sem o endpoint) o envio segue para a inbound.
  Future<void> _loadDestinations() async {
    try {
      final list = await widget.client.listDestinations();
      String last = 'inbound';
      try {
        last =
            (await SharedPreferences.getInstance()).getString(
              _lastDestinationKey,
            ) ??
            'inbound';
      } catch (_) {}
      if (!mounted) return;
      setState(() {
        _destinations = list;
        if (!_isUploading && list.any((d) => d.id == last)) _selectedId = last;
      });
    } catch (_) {}
  }

  Future<void> _selectDestination(String id) async {
    if (_selectedId == id) return;
    _cancel();
    setState(() => _selectedId = id);
    try {
      await (await SharedPreferences.getInstance()).setString(
        _lastDestinationKey,
        id,
      );
    } catch (_) {}
  }

  static IconData _iconFor(String icon) => switch (icon) {
    'tv' => Icons.tv,
    'movie' => Icons.movie,
    'doc' => Icons.description,
    'music' => Icons.music_note,
    'image' => Icons.image,
    _ => Icons.folder,
  };

  Future<String?> _askConflictPolicy() => showDialog<String>(
    context: context,
    builder: (ctx) => AlertDialog(
      title: Text(tr('Arquivo já existe')),
      content: Text(tr('"{name}" já está nessa pasta do PC.', {'name': widget.fileName})),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(ctx),
          child: Text(tr('Cancelar')),
        ),
        TextButton(
          onPressed: () => Navigator.pop(ctx, 'keepBoth'),
          child: Text(tr('Manter os dois')),
        ),
        TextButton(
          onPressed: () => Navigator.pop(ctx, 'replace'),
          child: Text(tr('Substituir')),
        ),
      ],
    ),
  );

  String _formatSize(int bytes) {
    if (bytes < 1024) return '$bytes B';
    if (bytes < 1024 * 1024) return '${(bytes / 1024).toStringAsFixed(1)} KB';
    if (bytes < 1024 * 1024 * 1024) {
      return '${(bytes / (1024 * 1024)).toStringAsFixed(1)} MB';
    }
    return '${(bytes / (1024 * 1024 * 1024)).toStringAsFixed(2)} GB';
  }

  void _cancel() {
    _cancelToken?.cancel();
    _cancelToken = null;
    final device = _deviceId;
    if (device != null && !_isSuccess) {
      unawaited(
        widget.client
            .cancelStreamUpload(_sessionId, device)
            .catchError((Object _) {}),
      );
    }
    _sessionId = const Uuid().v4();
    _confirmed = 0;
    _conflictPolicy = null;
  }

  @override
  void dispose() {
    _cancel();
    super.dispose();
  }

  Future<void> _startUpload() async {
    final token = CancelToken();
    final sessionId = _sessionId;
    _cancelToken = token;
    setState(() {
      _isUploading = true;
      _errorMessage = null;
      _phase = UploadPhase.connecting;
    });

    try {
      final preferences = await SharedPreferences.getInstance();
      final device =
          preferences.getString('transfer_device_id') ?? const Uuid().v4();
      await preferences.setString('transfer_device_id', device);
      if (token.isCancelled || !mounted) return;
      _deviceId = device;
      await widget.client.uploadStream(
        sessionId: sessionId,
        deviceId: device,
        fileName: widget.fileName,
        length: widget.fileSize,
        openRead: widget.openRead,
        rootId: _selectedId,
        conflictPolicy: _conflictPolicy,
        cancelToken: token,
        confirmedOffset: _confirmed,
        onPhase: (phase) {
          if (mounted && !token.isCancelled) setState(() => _phase = phase);
        },
        onProgress: (confirmed) {
          if (mounted && !token.isCancelled) {
            setState(() => _confirmed = confirmed);
          }
        },
      );
      if (mounted && !token.isCancelled) {
        setState(() => _isSuccess = true);
        final notifications =
            widget.notificationService ?? MobileNotificationService.instance;
        final pcName = widget.targetPc?.name ?? tr('PC Pareado (Command)');
        final destination = _selected?.name ?? 'inbound';
        notifications.notifyJobCompleted(
          title: tr('Transferência concluída'),
          message: tr('"{fileName}" enviado para {pcName} ({destination}).', {
            'fileName': widget.fileName,
            'pcName': pcName,
            'destination': destination,
          }),
        );
        widget.onCompleted?.call();
      }
    } on DioException catch (error) {
      if (!mounted || token.isCancelled) return;
      final data = error.response?.data;
      final code = data is Map ? data['code'] : null;
      if (code == 'FILE_ALREADY_EXISTS') {
        setState(() => _isUploading = false);
        final policy = await _askConflictPolicy();
        if (!mounted || token.isCancelled) return;
        if (policy != null) {
          _cancel();
          _conflictPolicy = policy;
          await _startUpload();
        }
        return;
      }
      if (code == 'SOURCE_CHANGED' ||
          code == 'SESSION_EXPIRED' ||
          code == 'CHECKSUM_MISMATCH') {
        _cancel();
        setState(() => _isUploading = false);
      }
      setState(() {
        _errorMessage = switch (error.response?.statusCode) {
          401 || 403 => tr('Permissão expirada. Confira o pareamento e o destino.'),
          404 || 405 =>
            tr('Este PC precisa de uma versão do Command que aceite envio por blocos.'),
          _ =>
            data is Map && data['message'] is String
                ? data['message'] as String
                : tr('Envio interrompido. Tente novamente para retomar.'),
        };
      });
    } catch (_) {
      if (mounted && !token.isCancelled) {
        setState(
          () => _errorMessage =
              tr('Não foi possível ler ou confirmar o arquivo. Se ele mudou, escolha-o novamente.'),
        );
      }
    } finally {
      if (mounted && identical(_cancelToken, token)) {
        setState(() => _isUploading = false);
      }
    }
  }

  /// Texto da etapa real do envio; o progresso só conta bytes confirmados pelo PC.
  String _phaseText() => switch (_phase) {
    UploadPhase.connecting => tr('Conectando ao PC…'),
    UploadPhase.resuming =>
      tr('Preparando a retomada ({confirmed} já confirmados)…', {'confirmed': _formatSize(_confirmed)}),
    UploadPhase.legacyPreparing =>
      tr('PC com versão anterior do Command: lendo o arquivo inteiro antes de enviar. Isso pode demorar; atualize o Command no PC para começar na hora.'),
    UploadPhase.sending =>
      tr('Enviando {confirmed} de {fileSize} (confirmados pelo PC)', {'confirmed': _formatSize(_confirmed), 'fileSize': _formatSize(widget.fileSize)}),
    UploadPhase.validating =>
      tr('Validando no PC: {fileSize} enviados, conferindo a integridade…', {'fileSize': _formatSize(widget.fileSize)}),
    UploadPhase.done => tr('Concluído'),
  };

  String _buttonText() => switch (_phase) {
    UploadPhase.connecting => tr('Conectando…'),
    UploadPhase.resuming || UploadPhase.legacyPreparing => tr('Preparando…'),
    UploadPhase.sending => tr('Enviando…'),
    UploadPhase.validating => tr('Validando no PC…'),
    UploadPhase.done => tr('Concluído'),
  };

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final status = StatusTheme.of(context);
    final surface = theme.colorScheme.surface;
    final accentOnTint = StatusTheme.onTintedSurface(
      status.accent,
      surface,
      tintAlpha: 0.15,
    );
    final errorOnTint = StatusTheme.onTintedSurface(
      status.error,
      surface,
      tintAlpha: 0.15,
    );
    final successOnTint = StatusTheme.onTintedSurface(
      status.success,
      surface,
      tintAlpha: 0.15,
    );
    final ctaBg = _isSuccess ? status.success : status.accent;
    final ctaFg =
        contrastRatio(Colors.white, ctaBg) >=
            contrastRatio(Colors.black, ctaBg)
        ? Colors.white
        : Colors.black;
    final pcName = widget.targetPc?.name ?? tr('PC Pareado (Command)');

    return Container(
      padding: const EdgeInsets.all(24),
      decoration: BoxDecoration(
        color: theme.colorScheme.surface,
        borderRadius: const BorderRadius.vertical(top: Radius.circular(24)),
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Container(
                padding: const EdgeInsets.all(10),
                decoration: BoxDecoration(
                  color: status.accent.withValues(alpha: 0.15),
                  borderRadius: BorderRadius.circular(12),
                ),
                child: Icon(
                  Icons.send_to_mobile,
                  color: accentOnTint,
                  size: 24,
                ),
              ),
              const SizedBox(width: 14),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      tr('Enviar Arquivo para o PC'),
                      style: const TextStyle(
                        fontSize: 16,
                        fontWeight: FontWeight.bold,
                      ),
                    ),
                    Text(
                      'Destino: $pcName (${_selected?.name ?? 'pasta inbound'})',
                      style: TextStyle(
                        fontSize: 12,
                        color: theme.colorScheme.onSurfaceVariant,
                      ),
                    ),
                  ],
                ),
              ),
              AccessibleIconButton(
                icon: const Icon(Icons.close),
                tooltip: tr('Fechar'),
                onPressed: () => Navigator.of(context).pop(),
              ),
            ],
          ),
          const SizedBox(height: 20),

          // Card de Detalhes do Arquivo
          Container(
            padding: const EdgeInsets.all(14),
            decoration: BoxDecoration(
              color: theme.colorScheme.surfaceContainerHighest.withValues(
                alpha: 0.3,
              ),
              borderRadius: BorderRadius.circular(12),
              border: Border.all(
                color: theme.colorScheme.outlineVariant.withValues(alpha: 0.3),
              ),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Icon(
                      Icons.insert_drive_file,
                      color: status.accent,
                      size: 20,
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        widget.fileName,
                        style: const TextStyle(
                          fontWeight: FontWeight.bold,
                          fontSize: 13,
                        ),
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                    Text(
                      _formatSize(widget.fileSize),
                      style: const TextStyle(
                        fontWeight: FontWeight.bold,
                        fontSize: 12,
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),
          const SizedBox(height: 16),

          if (_destinations.isNotEmpty) ...[
            Text(
              tr('Enviar para'),
              style: TextStyle(
                fontSize: 12,
                color: theme.colorScheme.onSurfaceVariant,
              ),
            ),
            const SizedBox(height: 8),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                ChoiceChip(
                  avatar: const Icon(Icons.inbox, size: 16),
                  label: Text(tr('Padrão')),
                  selected: _selectedId == 'inbound',
                  onSelected: _isUploading
                      ? null
                      : (_) => _selectDestination('inbound'),
                ),
                for (final d in _destinations)
                  ChoiceChip(
                    avatar: Icon(_iconFor(d.icon), size: 16),
                    label: Text(d.name),
                    selected: _selectedId == d.id,
                    onSelected: _isUploading
                        ? null
                        : (_) => _selectDestination(d.id),
                  ),
              ],
            ),
            const SizedBox(height: 16),
          ],

          if (_isUploading || (_confirmed > 0 && !_isSuccess)) ...[
            LinearProgressIndicator(
              value: _phase != UploadPhase.sending || widget.fileSize == 0 ||
                      _confirmed == 0
                  ? (_phase == UploadPhase.validating ? 1 : null)
                  : _confirmed / widget.fileSize,
              semanticsLabel: tr('Progresso confirmado pelo Windows'),
            ),
            Text(_phaseText()),
            TextButton(
              onPressed: () => setState(() {
                _cancel();
                _isUploading = false;
                _errorMessage = tr('Envio cancelado.');
              }),
              child: Text(tr('Cancelar envio')),
            ),
          ],
          if (_errorMessage != null) ...[
            Container(
              padding: const EdgeInsets.all(12),
              decoration: BoxDecoration(
                color: status.error.withValues(alpha: 0.15),
                borderRadius: BorderRadius.circular(10),
              ),
              child: Row(
                children: [
                  Icon(
                    Icons.error_outline,
                    color: errorOnTint,
                    size: 20,
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      _errorMessage!,
                      style: TextStyle(
                        color: errorOnTint,
                        fontSize: 12,
                      ),
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 16),
          ],

          if (_isSuccess) ...[
            Container(
              padding: const EdgeInsets.all(12),
              decoration: BoxDecoration(
                color: status.success.withValues(alpha: 0.15),
                borderRadius: BorderRadius.circular(10),
              ),
              child: Row(
                children: [
                  Icon(
                    Icons.check_circle,
                    color: successOnTint,
                    size: 20,
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      _selected == null
                          ? tr('Arquivo enviado com sucesso para a pasta inbound do PC!')
                          : tr('Arquivo enviado com sucesso para "{name}" no PC!', {'name': _selected!.name}),
                      style: TextStyle(
                        color: successOnTint,
                        fontSize: 12,
                        fontWeight: FontWeight.bold,
                      ),
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 16),
          ],

          SizedBox(
            width: double.infinity,
            child: ElevatedButton.icon(
              style: ElevatedButton.styleFrom(
                backgroundColor: ctaBg,
                foregroundColor: ctaFg,
                padding: const EdgeInsets.symmetric(vertical: 14),
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(12),
                ),
              ),
              icon: _isUploading
                  ? SizedBox(
                      width: 18,
                      height: 18,
                      child: CircularProgressIndicator(
                        strokeWidth: 2,
                        color: ctaFg,
                      ),
                    )
                  : Icon(_isSuccess ? Icons.check : Icons.upload_rounded),
              label: Text(
                _isUploading
                    ? _buttonText()
                    : _isSuccess
                    ? tr('Concluído')
                    : _errorMessage != null
                    ? tr('Tentar novamente')
                    : tr('Confirmar e Enviar para o PC'),
                style: const TextStyle(fontWeight: FontWeight.bold),
              ),
              onPressed: _isUploading
                  ? null
                  : _isSuccess
                  ? () => Navigator.of(context).pop()
                  : _startUpload,
            ),
          ),
        ],
      ),
    );
  }
}
