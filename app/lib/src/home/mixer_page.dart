import 'dart:async';
import 'package:command/core/core.dart';
import 'package:material_ui/material_ui.dart';
import 'home_controller.dart';

/// Um dispositivo de áudio (saída OU entrada): volume, mute e volume por app.
/// Reutilizável tanto na lista quanto no scroll único.
class MixerDeviceCard extends StatelessWidget {
  final MixerEntity item;
  final HomeController controller;
  final bool isInput;

  const MixerDeviceCard({
    super.key,
    required this.item,
    required this.controller,
    required this.isInput,
  });

  @override
  Widget build(BuildContext context) {
    final device = item.device;
    final channels = device.channels ?? [];
    final deviceTitle = device.title ?? item.id ?? tr('Desconhecido');

    return Card(
      margin: const EdgeInsets.symmetric(vertical: 4, horizontal: 8),
      child: ExpansionTile(
        leading: device.icon != null && device.icon!.isNotEmpty
            ? _buildDeviceIcon(device.icon!)
            : Icon(isInput ? Icons.mic : Icons.speaker),
        title: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: [
            Row(
              children: [
                Expanded(
                  child: Text(
                    deviceTitle,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
                AccessibleIconButton(
                  icon: Icon(
                    device.mute
                        ? (isInput ? Icons.mic_off : Icons.volume_off)
                        : (isInput ? Icons.mic : Icons.volume_up),
                    color: device.mute
                        ? CommandColors.of(context).danger
                        : null,
                  ),
                  tooltip: device.mute
                      ? tr('Desmutar {name}', {'name': deviceTitle})
                      : tr('Mutar {name}', {'name': deviceTitle}),
                  toggled: device.mute,
                  onPressed: () => controller.toggleMute(
                    item.id!,
                    device.mute,
                    isInput: isInput,
                  ),
                  padding: EdgeInsets.zero,
                  constraints: const BoxConstraints(
                    minWidth: 48,
                    minHeight: 48,
                  ),
                ),
              ],
            ),
            Watch((context) {
              final defaultId = isInput
                  ? controller.defaultInputId.value
                  : controller.defaultOutputId.value;
              final pendingId = controller.pendingDefaultDeviceId.value;
              final isDefault =
                  item.id != null && defaultId != null && item.id == defaultId;
              final colorScheme = Theme.of(context).colorScheme;
              if (isDefault) {
                return Padding(
                  padding: const EdgeInsets.only(top: 4, bottom: 2),
                  child: Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 8,
                      vertical: 3,
                    ),
                    decoration: BoxDecoration(
                      color: colorScheme.primaryContainer,
                      borderRadius: BorderRadius.circular(12),
                    ),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Icon(
                          Icons.check_circle,
                          size: 14,
                          color: colorScheme.onPrimaryContainer,
                        ),
                        const SizedBox(width: 4),
                        Text(
                          tr('Padrão'),
                          style: TextStyle(
                            fontSize: 12,
                            fontWeight: FontWeight.w600,
                            color: colorScheme.onPrimaryContainer,
                          ),
                        ),
                      ],
                    ),
                  ),
                );
              }
              if (item.id == null) return const SizedBox.shrink();
              final isPendingThis = pendingId == item.id;
              final isAnyPending = pendingId != null;
              return Align(
                alignment: Alignment.centerLeft,
                child: TextButton(
                  onPressed: isAnyPending
                      ? null
                      : () => controller.setDefaultDevice(item.id!),
                  style: TextButton.styleFrom(
                    padding: const EdgeInsets.symmetric(horizontal: 8),
                    minimumSize: const Size(48, 48),
                    tapTargetSize: MaterialTapTargetSize.padded,
                  ),
                  child: Semantics(
                    label: tr('Definir {name} como padrão', {
                      'name': deviceTitle,
                    }),
                    child: ExcludeSemantics(
                      child: isPendingThis
                          ? Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                const AccessibleProgressIndicator.decorative(
                                  size: 14,
                                  strokeWidth: 2,
                                ),
                                const SizedBox(width: 6),
                                Flexible(
                                  child: Text(
                                    tr('Definindo padrão...'),
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: const TextStyle(fontSize: 12),
                                  ),
                                ),
                              ],
                            )
                          : Text(
                              tr('Definir padrão'),
                              style: const TextStyle(fontSize: 12),
                            ),
                    ),
                  ),
                ),
              );
            }),
          ],
        ),
        subtitle: _ResponsiveSlider(
          label: deviceTitle,
          initialVolume: device.volume,
          isMuted: device.mute,
          onVolumeChange: (val) =>
              controller.setVolume(item.id!, val, isInput: isInput),
          showLabel: false,
        ),
        children: [
          if (channels.isEmpty)
            Padding(
              padding: const EdgeInsets.all(16.0),
              child: Text(tr('Nenhum app reproduzindo áudio')),
            )
          else
            ...channels.map((channel) {
              final appName = channel.description ?? 'App ${channel.id}';
              return Padding(
                padding: const EdgeInsets.symmetric(horizontal: 8.0),
                child: Row(
                  children: [
                    Expanded(
                      child: VolumeControl(
                        label: appName,
                        volume: channel.volume,
                        isMuted: channel.mute,
                        iconBase64: channel.icon,
                        onVolumeChanged: (val) => controller.setChannelVolume(
                          item.id!,
                          channel.id,
                          val,
                          isInput: isInput,
                        ),
                        onMuteToggle: () => controller.toggleChannelMute(
                          item.id!,
                          channel.id,
                          channel.mute,
                          isInput: isInput,
                        ),
                      ),
                    ),
                    if (!isInput && channel.id > 0)
                      AccessibleIconButton(
                        icon: const Icon(Icons.alt_route_rounded, size: 20),
                        tooltip: tr('Alterar saída de áudio de {name}', {
                          'name': appName,
                        }),
                        onPressed: () => _showAppOutputPicker(
                          context,
                          pid: channel.id,
                          appName: appName,
                          currentDeviceId: item.id,
                        ),
                      ),
                  ],
                ),
              );
            }),
        ],
      ),
    );
  }

  Future<void> _showAppOutputPicker(
    BuildContext context, {
    required int pid,
    required String appName,
    required String? currentDeviceId,
  }) async {
    final outputs = controller.outputs.value;
    final messenger = ScaffoldMessenger.of(context);
    final selected = await showModalBottomSheet<String>(
      context: context,
      showDragHandle: true,
      builder: (ctx) => SafeArea(
        child: ListView(
          shrinkWrap: true,
          children: [
            ListTile(
              title: Text(
                tr('Saída de áudio para {name}', {'name': appName}),
                style: Theme.of(ctx).textTheme.titleMedium,
              ),
            ),
            ListTile(
              leading: const Icon(Icons.settings_backup_restore_rounded),
              title: Text(tr('Padrão do sistema')),
              onTap: () => Navigator.of(ctx).pop(''),
            ),
            for (final out in outputs)
              if (out.id != null)
                ListTile(
                  leading: Icon(
                    out.id == currentDeviceId
                        ? Icons.check_circle
                        : Icons.speaker_rounded,
                  ),
                  title: Text(
                    out.device.title ?? out.id!,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                  selected: out.id == currentDeviceId,
                  onTap: () => Navigator.of(ctx).pop(out.id!),
                ),
          ],
        ),
      ),
    );

    if (selected == null) return;
    final ok = await controller.setAppOutputDevice(
      pid,
      selected.isEmpty ? null : selected,
    );
    if (!context.mounted) return;
    if (ok) {
      messenger.showSnackBar(
        SnackBar(
          content: Text(
            tr('Saída de áudio atualizada para {name}.', {'name': appName}),
          ),
        ),
      );
    }
  }

  Widget _buildDeviceIcon(String iconBase64) {
    final bytes = Base64ImageCache.decode(iconBase64);
    if (bytes == null) {
      return Icon(isInput ? Icons.mic : Icons.speaker, size: 32);
    }
    return AccessibleImage.memory(
      bytes,
      decorative: true,
      width: 32,
      height: 32,
      gaplessPlayback: true,
      errorBuilder: (context, error, stackTrace) {
        return Icon(isInput ? Icons.mic : Icons.speaker, size: 32);
      },
    );
  }
}

/// Lista rolável de dispositivos (um lado do split, no modo deitado).
class MixerList extends StatelessWidget {
  final List<MixerEntity> devices;
  final HomeController controller;
  final bool isInput;
  final Future<void> Function() onRefresh;

  const MixerList({
    super.key,
    required this.devices,
    required this.controller,
    required this.isInput,
    required this.onRefresh,
  });

  @override
  Widget build(BuildContext context) {
    return RefreshIndicator(
      onRefresh: onRefresh,
      child: devices.isEmpty
          ? ListView(
              children: [
                Padding(
                  padding: const EdgeInsets.all(32),
                  child: Center(
                    child: Text(
                      isInput
                          ? tr('Nenhum dispositivo de entrada encontrado.')
                          : tr('Nenhum dispositivo de saída encontrado.'),
                    ),
                  ),
                ),
              ],
            )
          : ListView.builder(
              padding: const EdgeInsets.only(bottom: 80),
              itemCount: devices.length,
              itemBuilder: (context, index) => MixerDeviceCard(
                item: devices[index],
                controller: controller,
                isInput: isInput,
              ),
            ),
    );
  }
}

class _ResponsiveSlider extends StatefulWidget {
  final String label;
  final int initialVolume;
  final bool isMuted;
  final ValueChanged<int> onVolumeChange;
  final bool showLabel;

  const _ResponsiveSlider({
    required this.label,
    required this.initialVolume,
    required this.isMuted,
    required this.onVolumeChange,
    this.showLabel = true,
  });

  @override
  State<_ResponsiveSlider> createState() => _ResponsiveSliderState();
}

class _ResponsiveSliderState extends State<_ResponsiveSlider> {
  late int _currentVolume;
  bool _isDragging = false;
  Timer? _debounceTimer;

  @override
  void initState() {
    super.initState();
    _currentVolume = widget.initialVolume;
  }

  @override
  void didUpdateWidget(_ResponsiveSlider oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!_isDragging && oldWidget.initialVolume != widget.initialVolume) {
      _currentVolume = widget.initialVolume;
    }
  }

  @override
  void dispose() {
    _debounceTimer?.cancel();
    super.dispose();
  }

  void _onVolumeChanged(double value) {
    setState(() {
      _isDragging = true;
      _currentVolume = value.toInt();
    });

    _debounceTimer?.cancel();
    _debounceTimer = Timer(const Duration(milliseconds: 300), () {
      widget.onVolumeChange(_currentVolume);
    });
  }

  void _onVolumeChangeEnd(double value) {
    setState(() {
      _isDragging = false;
    });

    _debounceTimer?.cancel();
    widget.onVolumeChange(value.toInt());
  }

  @override
  Widget build(BuildContext context) {
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Expanded(
          child: LabeledSlider(
            label: tr('Volume de {name}', {'name': widget.label}),
            value: _currentVolume.toDouble(),
            min: 0,
            max: 100,
            valueLabel: '$_currentVolume%',
            semanticFormatterCallback: (val) => '${val.round()}%',
            onChanged: _onVolumeChanged,
            onChangeEnd: _onVolumeChangeEnd,
          ),
        ),
        if (widget.showLabel)
          Padding(
            padding: const EdgeInsets.only(left: 8.0),
            child: Text('$_currentVolume%'),
          ),
      ],
    );
  }
}
