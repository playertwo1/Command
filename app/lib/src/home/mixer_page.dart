import 'dart:async';
import 'dart:convert';
import 'package:command/core/core.dart';
import 'package:flutter/material.dart';
import 'home_controller.dart';
import 'media_session_match.dart';

/// Um dispositivo de áudio (saída OU entrada): volume, mute, controle de mídia
/// e volume por app. Reutilizável tanto na lista quanto no scroll único.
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

    // Find media session
    MediaSession? deviceMediaSession;
    var mediaAmbiguous = false;
    for (final channel in channels) {
      String? appName = channel.description;
      if (appName != null && appName.contains(':')) {
        appName = appName.split(':')[0].trim();
      }

      final match =
          matchMediaSession(appName, controller.mediaSessions.value);
      if (match is MediaSessionFound) {
        deviceMediaSession = match.session;
        break;
      }
      if (match is MediaSessionAmbiguous) mediaAmbiguous = true;
    }
    // Só avisa se nenhuma outra fonte serviu: nunca escolhe uma "parecida".
    if (deviceMediaSession != null) mediaAmbiguous = false;

    return Card(
      margin: const EdgeInsets.symmetric(vertical: 4, horizontal: 8),
      child: ExpansionTile(
        leading: device.icon != null && device.icon!.isNotEmpty
            ? _buildDeviceIcon(device.icon!)
            : Icon(isInput ? Icons.mic : Icons.speaker),
        title: Row(
          children: [
            Expanded(
              child: Text(
                device.title ?? item.id ?? tr('Desconhecido'),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
            ),
            Watch((context) {
              final defaultId = isInput
                  ? controller.defaultInputId.value
                  : controller.defaultOutputId.value;
              final isDefault =
                  item.id != null && defaultId != null && item.id == defaultId;
              final colorScheme = Theme.of(context).colorScheme;
              if (isDefault) {
                return Container(
                  margin: const EdgeInsets.only(right: 4),
                  padding:
                      const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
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
                          fontSize: 11,
                          fontWeight: FontWeight.w600,
                          color: colorScheme.onPrimaryContainer,
                        ),
                      ),
                    ],
                  ),
                );
              }
              if (item.id == null) return const SizedBox.shrink();
              return TextButton(
                onPressed: () => controller.setDefaultDevice(item.id!),
                style: TextButton.styleFrom(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                  minimumSize: Size.zero,
                  tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                ),
                child: Text(
                  tr('Definir padrão'),
                  style: const TextStyle(fontSize: 12),
                ),
              );
            }),
            AccessibleIconButton(
              icon: Icon(
                device.mute
                    ? (isInput ? Icons.mic_off : Icons.volume_off)
                    : (isInput ? Icons.mic : Icons.volume_up),
                color: device.mute ? Colors.red : null,
              ),
              tooltip: device.mute
                  ? tr('Desmutar {name}', {'name': device.title ?? item.id ?? tr('Desconhecido')})
                  : tr('Mutar {name}', {'name': device.title ?? item.id ?? tr('Desconhecido')}),
              toggled: device.mute,
              onPressed: () => controller.toggleMute(
                item.id!,
                device.mute,
                isInput: isInput,
              ),
              padding: EdgeInsets.zero,
              constraints: const BoxConstraints(),
            ),
          ],
        ),
        subtitle: _ResponsiveSlider(
          label: device.title ?? item.id ?? tr('Desconhecido'),
          initialVolume: device.volume,
          isMuted: device.mute,
          onVolumeChange: (val) => controller.setVolume(
            item.id!,
            val,
            isInput: isInput,
          ),
          showLabel: false,
        ),
        children: [
          if (deviceMediaSession != null && deviceMediaSession.id != null)
            Builder(
              builder: (context) {
                final session = deviceMediaSession!;
                return MediaControlWidget(
                  session: session,
                  onCommand: (command) async {
                    final error =
                        await controller.sendMediaCommand(session.id!, command);
                    if (error != null && context.mounted) {
                      ScaffoldMessenger.of(context)
                        ..hideCurrentSnackBar()
                        ..showSnackBar(SnackBar(content: Text(error)));
                    }
                  },
                );
              },
            )
          else if (mediaAmbiguous)
            Padding(
              padding: const EdgeInsets.all(16.0),
              child: Text(tr(
                  'Mais de uma fonte de mídia combina com este app. Controle pelo player para não mexer na errada.')),
            ),
          if (channels.isEmpty)
            Padding(
              padding: const EdgeInsets.all(16.0),
              child: Text(tr('Nenhum app reproduzindo áudio')),
            )
          else
            ...channels.map((channel) {
              return Padding(
                padding: const EdgeInsets.symmetric(horizontal: 8.0),
                child: VolumeControl(
                  label: channel.description ?? 'App ${channel.id}',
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
              );
            }),
        ],
      ),
    );
  }

  Widget _buildDeviceIcon(String iconBase64) {
    try {
      String base64String = iconBase64;
      if (base64String.startsWith('data:image')) {
        base64String = base64String.split(',')[1];
      }

      final bytes = base64Decode(base64String);
      return AccessibleImage.memory(
        bytes,
        decorative: true,
        width: 32,
        height: 32,
        errorBuilder: (context, error, stackTrace) {
          return Icon(isInput ? Icons.mic : Icons.speaker, size: 32);
        },
      );
    } catch (e) {
      return Icon(isInput ? Icons.mic : Icons.speaker, size: 32);
    }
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
                    child: Text(isInput
                        ? tr('Nenhum dispositivo de entrada encontrado.')
                        : tr('Nenhum dispositivo de saída encontrado.')),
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
