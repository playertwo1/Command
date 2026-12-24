import 'package:command/core/core.dart';
import 'package:material_ui/material_ui.dart';

/// Formulário no configurador web para enviar um link http/https ou um arquivo local do PC
/// diretamente para o celular pareado.
class SharePushDialog extends StatefulWidget {
  final CommandClient? client;

  const SharePushDialog({super.key, this.client});

  static Future<void> show(BuildContext context, {CommandClient? client}) =>
      showDialog<void>(
        context: context,
        builder: (_) => SharePushDialog(client: client),
      );

  @override
  State<SharePushDialog> createState() => _SharePushDialogState();
}

enum _SharePushMode { url, file }

class _BrowserRootOption {
  final String id;
  final String label;

  const _BrowserRootOption({required this.id, required this.label});
}

class _SharePushDialogState extends State<SharePushDialog> {
  _SharePushMode _mode = _SharePushMode.url;
  final TextEditingController _urlController = TextEditingController();
  final TextEditingController _filePathController = TextEditingController();

  // Paired phones state
  List<PairedDeviceModel> _pairedDevices = const [];
  bool _loadingDevices = true;
  bool _loadingDevicesInFlight = false;
  String? _devicesError;
  String? _selectedDeviceId;

  // Inline folder browser state
  List<DestinationFolder> _destinations = const [];
  String _selectedRootId = 'outbound';
  String _currentPath = '';
  List<DirectoryBrowseItem> _browseItems = const [];
  bool _loadingBrowse = false;
  bool _browseInitialized = false;
  String? _browseError;
  DirectoryBrowseItem? _selectedFile;
  bool _manualPathExpanded = false;

  bool _submitting = false;
  String? _errorMessage;
  String? _successMessage;

  CommandClient get _client => widget.client ?? Injector.get<CommandClient>();

  List<_BrowserRootOption> get _rootOptions {
    final options = <_BrowserRootOption>[
      _BrowserRootOption(id: 'outbound', label: tr('Pasta de saída')),
      _BrowserRootOption(id: 'inbound', label: tr('Pasta de entrada')),
    ];
    for (final dest in _destinations) {
      if (dest.id.isEmpty) continue;
      if (dest.id == 'outbound' || dest.id == 'inbound') continue;
      options.add(_BrowserRootOption(id: dest.id, label: dest.name));
    }
    return options;
  }

  String get _selectedRootLabel {
    for (final opt in _rootOptions) {
      if (opt.id == _selectedRootId) return opt.label;
    }
    return tr('Pasta de saída');
  }

  @override
  void initState() {
    super.initState();
    _loadPairedDevices();
  }

  @override
  void dispose() {
    _urlController.dispose();
    _filePathController.dispose();
    super.dispose();
  }

  Future<void> _loadPairedDevices({bool isRetry = false}) async {
    if (_loadingDevicesInFlight) return;
    _loadingDevicesInFlight = true;
    if (isRetry && mounted) {
      setState(() {
        _loadingDevices = true;
        _devicesError = null;
      });
    }
    try {
      final devices = await _client.getPairedDevices();
      if (!mounted) return;
      setState(() {
        _pairedDevices = devices;
        _loadingDevices = false;
        _devicesError = null;
        if (_selectedDeviceId != null &&
            !devices.any((d) => d.deviceId == _selectedDeviceId)) {
          _selectedDeviceId = null;
        }
      });
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _pairedDevices = const [];
        _loadingDevices = false;
        _devicesError = tr('Não foi possível carregar os celulares pareados.');
      });
    } finally {
      _loadingDevicesInFlight = false;
    }
  }

  Future<void> _ensureFileBrowserLoaded() async {
    if (_browseInitialized) return;
    _browseInitialized = true;
    await Future.wait([
      _loadDestinations(),
      _loadDirectory(),
    ]);
  }

  Future<void> _loadDestinations() async {
    try {
      final list = await _client.listDestinations();
      if (!mounted) return;
      setState(() {
        _destinations = list;
      });
    } catch (_) {
      // Mantém as raízes padrão (Pasta de saída e Pasta de entrada).
    }
  }

  Future<void> _loadDirectory() async {
    if (!mounted) return;
    setState(() {
      _loadingBrowse = true;
      _browseError = null;
    });

    try {
      final result = await _client.browseDirectory(
        _selectedRootId,
        subPath: _currentPath.isEmpty ? null : _currentPath,
      );
      if (!mounted) return;
      setState(() {
        _browseItems = result.items;
        _currentPath = result.currentPath;
        _loadingBrowse = false;
      });
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _browseItems = const [];
        _loadingBrowse = false;
        _browseError = tr('Não foi possível listar esta pasta.');
      });
    }
  }

  void _selectRoot(String rootId) {
    if (_selectedRootId == rootId && _currentPath.isEmpty) return;
    setState(() {
      _selectedRootId = rootId;
      _currentPath = '';
      _selectedFile = null;
      _errorMessage = null;
      _successMessage = null;
    });
    _loadDirectory();
  }

  void _navigateToSubPath(String subPath) {
    setState(() {
      _currentPath = subPath;
      _selectedFile = null;
      _errorMessage = null;
    });
    _loadDirectory();
  }

  void _selectBrowseFile(DirectoryBrowseItem item) {
    setState(() {
      if (_selectedFile?.relativePath == item.relativePath) {
        _selectedFile = null;
      } else {
        _selectedFile = item;
        _filePathController.clear();
      }
      _errorMessage = null;
      _successMessage = null;
    });
  }

  IconData _iconForFile(DirectoryBrowseItem item) {
    final ext = item.extension.toLowerCase();
    switch (ext) {
      case '.pdf':
      case '.doc':
      case '.docx':
        return Icons.description_outlined;
      case '.ppt':
      case '.pptx':
      case '.key':
        return Icons.slideshow_outlined;
      case '.txt':
      case '.md':
      case '.csv':
      case '.json':
        return Icons.article_outlined;
      case '.png':
      case '.jpg':
      case '.jpeg':
      case '.gif':
      case '.webp':
        return Icons.image_outlined;
      case '.mp4':
      case '.mkv':
      case '.mov':
        return Icons.movie_outlined;
      case '.mp3':
      case '.wav':
      case '.flac':
        return Icons.audio_file_outlined;
      case '.zip':
      case '.rar':
      case '.7z':
        return Icons.folder_zip_outlined;
      default:
        return Icons.insert_drive_file_outlined;
    }
  }

  Future<void> _submit() async {
    if (_submitting) return;

    final isUrl = _mode == _SharePushMode.url;
    final selectedFile = _selectedFile;
    final manualPath = _filePathController.text.trim();

    if (isUrl) {
      final rawUrl = _urlController.text.trim();
      final uri = Uri.tryParse(rawUrl);
      final validScheme = uri != null &&
          uri.hasScheme &&
          uri.host.isNotEmpty &&
          (uri.scheme.toLowerCase() == 'http' ||
              uri.scheme.toLowerCase() == 'https');
      if (!validScheme) {
        setState(() {
          _errorMessage =
              tr('Informe uma URL válida iniciada com http:// ou https://.');
          _successMessage = null;
        });
        return;
      }
    } else {
      if (selectedFile == null && manualPath.isEmpty) {
        setState(() {
          _errorMessage =
              tr('Selecione um arquivo ou informe o caminho completo no PC.');
          _successMessage = null;
        });
        return;
      }
    }

    setState(() {
      _submitting = true;
      _errorMessage = null;
      _successMessage = null;
    });

    try {
      final payload = await _client.pushShareToPhone(
        kind: isUrl ? 'url' : 'file',
        url: isUrl ? _urlController.text.trim() : null,
        rootId: !isUrl && selectedFile != null ? _selectedRootId : null,
        relativePath:
            !isUrl && selectedFile != null ? selectedFile.relativePath : null,
        filePath: !isUrl && selectedFile == null ? manualPath : null,
        deviceId: _selectedDeviceId,
      );
      if (!mounted) return;
      setState(() {
        _submitting = false;
        if (isUrl) {
          _urlController.clear();
        } else {
          _selectedFile = null;
          _filePathController.clear();
        }
        _successMessage = payload.isFile
            ? tr('Arquivo "{name}" enviado para o celular (disponível por 10 min).', {
                'name': payload.fileName ?? selectedFile?.name ?? '',
              })
            : tr('Link enviado para o celular.');
      });
    } catch (error) {
      if (!mounted) return;
      String message = tr('Não foi possível enviar para o celular.');
      if (error is DioException) {
        final data = error.response?.data;
        if (error.response?.statusCode == 403) {
          message = tr(
            'O envio para o celular só pode ser iniciado localmente neste PC.',
          );
        } else if (data is Map && data['message'] is String) {
          message = data['message'] as String;
        }
      }
      setState(() {
        _submitting = false;
        _errorMessage = message;
      });
    }
  }

  Widget _buildModeToggle(ColorScheme scheme, TextTheme textTheme) {
    Widget tabButton({
      required Key key,
      required _SharePushMode mode,
      required String label,
    }) {
      final selected = _mode == mode;
      return Expanded(
        child: Material(
          color: selected ? scheme.primaryContainer : Colors.transparent,
          borderRadius: BorderRadius.circular(8),
          child: AccessibleSurface(
            key: key,
            selected: selected,
            minHeight: 36,
            enableInkSplash: true,
            borderRadius: BorderRadius.circular(8),
            onTap: _submitting
                ? null
                : () {
                    if (_mode == mode) return;
                    setState(() {
                      _mode = mode;
                      _errorMessage = null;
                      _successMessage = null;
                    });
                    if (mode == _SharePushMode.file) {
                      _ensureFileBrowserLoaded();
                    }
                  },
            child: Padding(
              padding: const EdgeInsets.symmetric(vertical: 9, horizontal: 12),
              child: Text(
                label,
                textAlign: TextAlign.center,
                style: textTheme.labelLarge?.copyWith(
                  color: selected
                      ? scheme.onPrimaryContainer
                      : scheme.onSurfaceVariant,
                  fontWeight: selected ? FontWeight.w600 : FontWeight.w500,
                ),
              ),
            ),
          ),
        ),
      );
    }

    return Container(
      padding: const EdgeInsets.all(4),
      decoration: BoxDecoration(
        color: scheme.surfaceContainerLow,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: scheme.outlineVariant),
      ),
      child: Row(
        children: [
          tabButton(
            key: const ValueKey('share-push-tab-url'),
            mode: _SharePushMode.url,
            label: tr('Link'),
          ),
          const SizedBox(width: 4),
          tabButton(
            key: const ValueKey('share-push-tab-file'),
            mode: _SharePushMode.file,
            label: tr('Arquivo local'),
          ),
        ],
      ),
    );
  }

  Widget _buildBreadcrumbs(ColorScheme scheme, TextTheme textTheme) {
    final segments = _currentPath.isEmpty
        ? const <String>[]
        : _currentPath.split('/').where((s) => s.isNotEmpty).toList();

    return Expanded(
      child: Align(
        alignment: Alignment.centerRight,
        child: SingleChildScrollView(
          scrollDirection: Axis.horizontal,
          reverse: true,
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              AccessibleSurface(
                key: const ValueKey('share-push-breadcrumb-root'),
                borderRadius: BorderRadius.circular(4),
                enableInkSplash: true,
                minWidth: 24,
                minHeight: 32,
                onTap: _currentPath.isEmpty ? null : () => _navigateToSubPath(''),
                child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 6),
                  child: Text(
                    _selectedRootLabel,
                    style: textTheme.bodySmall?.copyWith(
                      color: segments.isEmpty
                          ? scheme.onSurface
                          : scheme.onSurfaceVariant,
                      fontWeight:
                          segments.isEmpty ? FontWeight.w600 : FontWeight.w400,
                    ),
                  ),
                ),
              ),
              for (int i = 0; i < segments.length; i++) ...[
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 2),
                  child: Text(
                    '/',
                    style: textTheme.bodySmall?.copyWith(color: scheme.outline),
                  ),
                ),
                AccessibleSurface(
                  key: ValueKey('share-push-breadcrumb-$i'),
                  borderRadius: BorderRadius.circular(4),
                  enableInkSplash: true,
                  minWidth: 24,
                  minHeight: 32,
                  onTap: i == segments.length - 1
                      ? null
                      : () => _navigateToSubPath(
                            segments.take(i + 1).join('/'),
                          ),
                  child: Padding(
                    padding:
                        const EdgeInsets.symmetric(horizontal: 6, vertical: 6),
                    child: Text(
                      segments[i],
                      style: textTheme.bodySmall?.copyWith(
                        color: i == segments.length - 1
                            ? scheme.onSurface
                            : scheme.onSurfaceVariant,
                        fontWeight: i == segments.length - 1
                            ? FontWeight.w600
                            : FontWeight.w400,
                      ),
                    ),
                  ),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildFileBrowser(ColorScheme scheme, TextTheme textTheme) {
    return Container(
      decoration: BoxDecoration(
        color: scheme.surfaceContainerLow,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: scheme.outlineVariant),
      ),
      clipBehavior: Clip.antiAlias,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
            decoration: BoxDecoration(
              color: scheme.surfaceContainer.withValues(alpha: 0.6),
              border: Border(bottom: BorderSide(color: scheme.outlineVariant)),
            ),
            child: Row(
              children: [
                PopupMenuButton<String>(
                  key: const ValueKey('share-push-root-selector'),
                  tooltip: tr('Escolher pasta compartilhada'),
                  initialValue: _selectedRootId,
                  onSelected: _selectRoot,
                  itemBuilder: (_) => [
                    for (final option in _rootOptions)
                      PopupMenuItem<String>(
                        value: option.id,
                        child: Semantics(
                          selected: option.id == _selectedRootId,
                          child: Row(
                            children: [
                              ExcludeSemantics(
                                child: Icon(
                                  Icons.folder_shared_outlined,
                                  size: 18,
                                  color: option.id == _selectedRootId
                                      ? scheme.primary
                                      : scheme.onSurfaceVariant,
                                ),
                              ),
                              const SizedBox(width: 8),
                              Flexible(
                                child: Text(
                                  option.label,
                                  overflow: TextOverflow.ellipsis,
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                  ],
                  child: Container(
                    padding:
                        const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                    decoration: BoxDecoration(
                      color: scheme.surfaceContainerHigh,
                      borderRadius: BorderRadius.circular(8),
                      border: Border.all(color: scheme.outlineVariant),
                    ),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Icon(
                          Icons.folder_shared_outlined,
                          size: 16,
                          color: scheme.primary,
                        ),
                        const SizedBox(width: 6),
                        ConstrainedBox(
                          constraints: const BoxConstraints(maxWidth: 160),
                          child: Text(
                            _selectedRootLabel,
                            overflow: TextOverflow.ellipsis,
                            style: textTheme.labelMedium?.copyWith(
                              color: scheme.onSurface,
                            ),
                          ),
                        ),
                        const SizedBox(width: 4),
                        Icon(
                          Icons.expand_more,
                          size: 16,
                          color: scheme.onSurfaceVariant,
                        ),
                      ],
                    ),
                  ),
                ),
                const SizedBox(width: 12),
                _buildBreadcrumbs(scheme, textTheme),
              ],
            ),
          ),
          ConstrainedBox(
            constraints: const BoxConstraints(minHeight: 88, maxHeight: 168),
            child: _loadingBrowse
                ? SectionStateView(
                    kind: SectionStateKind.loading,
                    title: tr('Carregando pasta...'),
                    padding: const EdgeInsets.all(16),
                  )
                : _browseError != null
                    ? SectionStateView(
                        kind: SectionStateKind.error,
                        title: _browseError!,
                        actionLabel: tr('Tentar novamente'),
                        onAction: _loadDirectory,
                        padding: const EdgeInsets.all(12),
                      )
                    : _browseItems.isEmpty
                        ? SectionStateView(
                            kind: SectionStateKind.empty,
                            title: tr('Esta pasta está vazia.'),
                            padding: const EdgeInsets.all(16),
                          )
                        : ListView.separated(
                            shrinkWrap: true,
                            padding: const EdgeInsets.all(6),
                            itemCount: _browseItems.length,
                            separatorBuilder: (_, __) => Divider(
                              height: 4,
                              thickness: 0.5,
                              color:
                                  scheme.outlineVariant.withValues(alpha: 0.35),
                            ),
                            itemBuilder: (context, index) {
                              final item = _browseItems[index];
                              final isSelected = !item.isDirectory &&
                                  _selectedFile?.relativePath ==
                                      item.relativePath;
                              return Material(
                                color: isSelected
                                    ? scheme.primary.withValues(alpha: 0.15)
                                    : Colors.transparent,
                                shape: RoundedRectangleBorder(
                                  borderRadius: BorderRadius.circular(8),
                                  side: isSelected
                                      ? BorderSide(
                                          color: scheme.primary
                                              .withValues(alpha: 0.45),
                                        )
                                      : BorderSide.none,
                                ),
                                child: AccessibleSurface(
                                  key: ValueKey(
                                    'share-push-item-${item.relativePath}',
                                  ),
                                  selected: isSelected,
                                  enableInkSplash: true,
                                  alignment: Alignment.centerLeft,
                                  borderRadius: BorderRadius.circular(8),
                                  onTap: () {
                                    if (item.isDirectory) {
                                      _navigateToSubPath(item.relativePath);
                                    } else {
                                      _selectBrowseFile(item);
                                    }
                                  },
                                  child: Padding(
                                    padding: const EdgeInsets.symmetric(
                                      horizontal: 10,
                                      vertical: 9,
                                    ),
                                    child: Row(
                                      children: [
                                        ExcludeSemantics(
                                          child: Icon(
                                            item.isDirectory
                                                ? Icons.folder_outlined
                                                : _iconForFile(item),
                                            size: 20,
                                            color: isSelected
                                                ? scheme.primary
                                                : scheme.onSurfaceVariant,
                                          ),
                                        ),
                                        const SizedBox(width: 10),
                                        Expanded(
                                          child: Text.rich(
                                            TextSpan(
                                              text: item.name,
                                              style:
                                                  textTheme.bodyMedium?.copyWith(
                                                color: scheme.onSurface,
                                              ),
                                              children: [
                                                if (!item.isDirectory &&
                                                    item.formattedSize
                                                        .isNotEmpty)
                                                  TextSpan(
                                                    text:
                                                        ' · ${item.formattedSize}',
                                                    style: textTheme.bodyMedium
                                                        ?.copyWith(
                                                      color: scheme
                                                          .onSurfaceVariant,
                                                    ),
                                                  ),
                                              ],
                                            ),
                                            overflow: TextOverflow.ellipsis,
                                            maxLines: 1,
                                          ),
                                        ),
                                        if (item.isDirectory)
                                          ExcludeSemantics(
                                            child: Icon(
                                              Icons.chevron_right,
                                              size: 18,
                                              color: scheme.onSurfaceVariant,
                                            ),
                                          )
                                        else if (isSelected)
                                          ExcludeSemantics(
                                            child: Icon(
                                              Icons.check,
                                              size: 18,
                                              color: scheme.primary,
                                            ),
                                          ),
                                      ],
                                    ),
                                  ),
                                ),
                              );
                            },
                          ),
          ),
        ],
      ),
    );
  }

  Widget _buildSelectedFileChip(ColorScheme scheme, TextTheme textTheme) {
    final file = _selectedFile;
    if (file == null) return const SizedBox.shrink();

    final label = file.formattedSize.isNotEmpty
        ? '${file.name} (${file.formattedSize})'
        : file.name;

    return Align(
      alignment: Alignment.centerLeft,
      child: Container(
        key: const ValueKey('share-push-selected-file-chip'),
        padding: const EdgeInsets.only(left: 12, right: 6, top: 6, bottom: 6),
        decoration: BoxDecoration(
          color: scheme.surfaceContainerHigh,
          borderRadius: BorderRadius.circular(999),
          border: Border.all(color: scheme.outlineVariant),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(_iconForFile(file), size: 16, color: scheme.primary),
            const SizedBox(width: 8),
            Flexible(
              child: Text(
                label,
                overflow: TextOverflow.ellipsis,
                style: textTheme.labelMedium?.copyWith(
                  color: scheme.onSurface,
                ),
              ),
            ),
            const SizedBox(width: 4),
            AccessibleIconButton(
              key: const ValueKey('share-push-clear-selected-file'),
              tooltip: tr('Remover arquivo selecionado'),
              iconSize: 16,
              padding: EdgeInsets.zero,
              constraints: const BoxConstraints(minWidth: 24, minHeight: 24),
              visualDensity: VisualDensity.compact,
              onPressed: () => setState(() => _selectedFile = null),
              icon: Icon(
                Icons.close,
                size: 16,
                color: scheme.onSurfaceVariant,
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildManualPathDisclosure(ColorScheme scheme, TextTheme textTheme) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Align(
          alignment: Alignment.centerLeft,
          child: AccessibleSurface(
            key: const ValueKey('share-push-manual-path-toggle'),
            toggled: _manualPathExpanded,
            minHeight: 28,
            enableInkSplash: true,
            alignment: Alignment.centerLeft,
            borderRadius: BorderRadius.circular(8),
            onTap: () => setState(() {
              _manualPathExpanded = !_manualPathExpanded;
            }),
            child: Padding(
              padding: const EdgeInsets.symmetric(vertical: 4, horizontal: 4),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  ExcludeSemantics(
                    child: Icon(
                      _manualPathExpanded
                          ? Icons.expand_more
                          : Icons.chevron_right,
                      size: 18,
                      color: scheme.onSurfaceVariant,
                    ),
                  ),
                  const SizedBox(width: 4),
                  Text(
                    tr('Informar caminho manualmente'),
                    style: textTheme.labelMedium?.copyWith(
                      color: scheme.onSurfaceVariant,
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
        if (_manualPathExpanded) ...[
          const SizedBox(height: 8),
          TextField(
            key: const ValueKey('share-push-file-input'),
            controller: _filePathController,
            decoration: InputDecoration(
              labelText: tr('Caminho local do arquivo no PC'),
              hintText: r'C:\Users\...\documento.pdf',
              helperText: tr('Para arquivos fora das pastas compartilhadas.'),
              border: OutlineInputBorder(
                borderRadius: BorderRadius.circular(12),
              ),
            ),
            onChanged: (value) {
              if (value.trim().isNotEmpty && _selectedFile != null) {
                setState(() => _selectedFile = null);
              }
            },
            onSubmitted: (_) => _submit(),
          ),
        ],
      ],
    );
  }

  Widget _buildStatusBadge(
    bool connected,
    ColorScheme scheme,
    StatusTheme status,
    TextTheme textTheme,
  ) {
    final badgeColor = connected ? status.success : scheme.onSurfaceVariant;
    return AccessibleBadge(
      label: connected ? tr('Conectado') : tr('Offline'),
      tintColor: badgeColor,
      surfaceColor: scheme.surfaceContainer,
      leadingDot: true,
      leadingSpacing: 5,
      borderRadius: 999,
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
      textStyle: textTheme.labelSmall?.copyWith(
        fontSize: 12,
        fontWeight: FontWeight.w500,
      ),
    );
  }

  Widget _buildDevicePicker(
    ColorScheme scheme,
    StatusTheme status,
    TextTheme textTheme,
  ) {
    final validSelected = _selectedDeviceId == null ||
            _pairedDevices.any((d) => d.deviceId == _selectedDeviceId)
        ? _selectedDeviceId
        : null;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        LabeledDropdownFormField<String?>(
          fieldKey: const ValueKey('share-push-device-dropdown'),
          labelText: tr('Enviar para'),
          initialValue: validSelected,
          isExpanded: true,
          isDense: false,
          decoration: InputDecoration(
            filled: true,
            fillColor: scheme.surfaceContainerLow,
            contentPadding:
                const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
            border: OutlineInputBorder(
              borderRadius: BorderRadius.circular(12),
              borderSide: BorderSide(color: scheme.outlineVariant),
            ),
            enabledBorder: OutlineInputBorder(
              borderRadius: BorderRadius.circular(12),
              borderSide: BorderSide(color: scheme.outlineVariant),
            ),
          ),
          items: [
            DropdownMenuItem<String?>(
              value: null,
              child: Row(
                children: [
                  Icon(
                    Icons.devices_outlined,
                    size: 18,
                    color: scheme.onSurfaceVariant,
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Text(
                      tr('Todos os celulares conectados'),
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                ],
              ),
            ),
            for (final device in _pairedDevices)
              DropdownMenuItem<String?>(
                value: device.deviceId,
                child: Row(
                  children: [
                    Icon(
                      Icons.smartphone,
                      size: 18,
                      color: scheme.onSurfaceVariant,
                    ),
                    const SizedBox(width: 10),
                    Flexible(
                      child: Text(
                        device.displayName,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                    const SizedBox(width: 8),
                    _buildStatusBadge(
                      device.isConnected,
                      scheme,
                      status,
                      textTheme,
                    ),
                  ],
                ),
              ),
          ],
          onChanged: _submitting
              ? null
              : (value) {
                  setState(() {
                    _selectedDeviceId = value;
                  });
                },
        ),
        if (_devicesError != null) ...[
          const SizedBox(height: 8),
          StatusBanner(
            key: const ValueKey('share-push-devices-error'),
            tone: StatusBannerTone.error,
            icon: Icons.error_outline,
            surfaceColor: scheme.surfaceContainer,
            liveRegion: true,
            announcement: _devicesError,
            trailing: TextButton.icon(
              key: const ValueKey('share-push-retry-devices'),
              onPressed: _loadingDevices
                  ? null
                  : () => _loadPairedDevices(isRetry: true),
              icon: const Icon(Icons.refresh, size: 16),
              label: Text(tr('Tentar novamente')),
            ),
            child: Text(_devicesError!),
          ),
        ] else if (!_loadingDevices && _pairedDevices.isEmpty) ...[
          const SizedBox(height: 6),
          Text(
            tr('Nenhum celular pareado ainda. Pareie um celular pelo QR code para enviar links e arquivos.'),
            key: const ValueKey('share-push-no-devices-hint'),
            style: textTheme.bodySmall?.copyWith(
              color: scheme.onSurfaceVariant,
            ),
          ),
        ],
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final textTheme = Theme.of(context).textTheme;
    final status = StatusTheme.of(context);

    return Dialog(
      insetPadding: const EdgeInsets.symmetric(horizontal: 24, vertical: 16),
      backgroundColor: scheme.surfaceContainer,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(16),
        side: BorderSide(color: scheme.outlineVariant),
      ),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 540),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Flexible(
              child: SingleChildScrollView(
                padding: const EdgeInsets.fromLTRB(20, 20, 20, 12),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
              AccessibleSectionHeader.sheet(
                title: tr('Enviar para o celular'),
                headingLevel: 2,
                leadingSpacing: 12,
                leading: Container(
                  width: 36,
                  height: 36,
                  decoration: BoxDecoration(
                    color: scheme.primary.withValues(alpha: 0.15),
                    borderRadius: BorderRadius.circular(10),
                    border: Border.all(
                      color: scheme.primary.withValues(alpha: 0.3),
                    ),
                  ),
                  child: Icon(
                    Icons.send_to_mobile,
                    size: 20,
                    color: scheme.primary,
                  ),
                ),
                titleStyle: textTheme.titleLarge?.copyWith(
                  color: scheme.onSurface,
                  fontWeight: FontWeight.w600,
                ),
              ),
              const SizedBox(height: 14),
              _buildModeToggle(scheme, textTheme),
              const SizedBox(height: 14),
              if (_mode == _SharePushMode.url)
                TextField(
                  key: const ValueKey('share-push-url-input'),
                  controller: _urlController,
                  decoration: InputDecoration(
                    labelText: tr('Endereço (http ou https)'),
                    hintText: 'https://example.com',
                    filled: true,
                    fillColor: scheme.surfaceContainerLow,
                    border: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(12),
                    ),
                  ),
                  onSubmitted: (_) => _submit(),
                )
              else ...[
                _buildFileBrowser(scheme, textTheme),
                if (_selectedFile != null) ...[
                  const SizedBox(height: 10),
                  _buildSelectedFileChip(scheme, textTheme),
                ],
                const SizedBox(height: 8),
                _buildManualPathDisclosure(scheme, textTheme),
              ],
              const SizedBox(height: 12),
              _buildDevicePicker(scheme, status, textTheme),
              if (_errorMessage != null) ...[
                const SizedBox(height: 10),
                StatusBanner(
                  tone: StatusBannerTone.error,
                  icon: Icons.error_outline,
                  surfaceColor: scheme.surfaceContainer,
                  liveRegion: true,
                  announcement: _errorMessage,
                  child: Text(
                    _errorMessage!,
                    style: const TextStyle(fontSize: 13),
                  ),
                ),
              ],
              if (_successMessage != null) ...[
                const SizedBox(height: 10),
                StatusBanner(
                  tone: StatusBannerTone.success,
                  icon: Icons.check_circle_outline,
                  surfaceColor: scheme.surfaceContainer,
                  liveRegion: true,
                  announcement: _successMessage,
                  child: Text(
                    _successMessage!,
                    style: const TextStyle(fontSize: 13),
                  ),
                ),
              ],
                  const SizedBox(height: 12),
                  Text(
                    tr('Disponível quando aberto localmente neste PC. Arquivos ficam disponíveis por 10 minutos.'),
                    style: textTheme.bodySmall?.copyWith(
                      color: scheme.onSurfaceVariant,
                    ),
                  ),
                ],
              ),
            ),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(20, 8, 20, 16),
            child: Row(
              mainAxisAlignment: MainAxisAlignment.end,
              children: [
                TextButton(
                  onPressed: _submitting
                      ? null
                      : () => Navigator.of(context).pop(),
                  child: Text(tr('Fechar')),
                ),
                const SizedBox(width: 10),
                FilledButton.icon(
                  key: const ValueKey('share-push-submit-button'),
                  onPressed: _submitting ? null : _submit,
                  icon: _submitting
                      ? const ExcludeSemantics(
                          child: SizedBox(
                            width: 16,
                            height: 16,
                            child: CircularProgressIndicator(strokeWidth: 2),
                          ),
                        )
                      : const Icon(Icons.send, size: 18),
                  label: Text(tr('Enviar agora')),
                ),
              ],
            ),
          ),
        ],
      ),
      ),
    );
  }
}
