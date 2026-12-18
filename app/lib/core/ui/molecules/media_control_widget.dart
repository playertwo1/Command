import 'dart:async';
import 'dart:convert';
import 'package:command/core/core.dart';
import 'package:flutter/material.dart';

/// Formata segundos como `mm:ss` ou `h:mm:ss` quando >= 1 hora.
String formatMediaDuration(double seconds) {
  final safe = seconds.isFinite && seconds > 0 ? seconds.floor() : 0;
  final hours = safe ~/ 3600;
  final minutes = (safe % 3600) ~/ 60;
  final secs = safe % 60;
  final mm = minutes.toString().padLeft(2, '0');
  final ss = secs.toString().padLeft(2, '0');
  if (hours > 0) {
    return '$hours:$mm:$ss';
  }
  return '$mm:$ss';
}

class MediaControlWidget extends StatefulWidget {
  final MediaSession session;
  final ValueChanged<String> onCommand;
  final ValueChanged<double>? onSeek;

  const MediaControlWidget({
    super.key,
    required this.session,
    required this.onCommand,
    this.onSeek,
  });

  @override
  State<MediaControlWidget> createState() => _MediaControlWidgetState();
}

class _MediaControlWidgetState extends State<MediaControlWidget> {
  /// Palpite mostrado entre o toque e a chegada do estado real. O backend responde
  /// ao comando ja com o estado aplicado, entao isto cobre so o tempo de rede — nao
  /// e mais a fonte da verdade por varios segundos, como quando o app dependia do
  /// poll seguinte pra descobrir o que tinha acontecido.
  String? _optimisticPlaybackStatus;

  /// Estado real vigente quando o palpite foi feito. Enquanto o servidor nao disser
  /// algo DIFERENTE disto, o palpite continua valendo.
  String? _statusWhenGuessed;

  Timer? _optimisticTimer;
  Timer? _positionTimer;

  double _displayedPosition = 0.0;
  bool _isDragging = false;
  double? _dragPosition;
  bool _showRemaining = false;

  double get _safeDuration {
    final d = widget.session.duration;
    return d.isFinite && d > 0 ? d : 0.0;
  }

  bool get _isDisplayPlaying {
    final displayStatus =
        _optimisticPlaybackStatus ?? widget.session.playbackStatus ?? '';
    return displayStatus.toLowerCase() == 'playing';
  }

  @override
  void initState() {
    super.initState();
    _displayedPosition = _computeAnchoredPosition(widget.session);
    _syncPositionTimer();
  }

  @override
  void didUpdateWidget(MediaControlWidget oldWidget) {
    super.didUpdateWidget(oldWidget);

    if (oldWidget.session.id != widget.session.id) {
      _clearOptimistic();
      _isDragging = false;
      _dragPosition = null;
      _displayedPosition = _computeAnchoredPosition(widget.session);
      _syncPositionTimer();
      return;
    }

    // Chegou estado novo do servidor: o palpite cumpriu o papel.
    //
    // A comparacao e contra o estado de QUANDO o palpite foi feito, nao contra o
    // widget anterior. Comparar oldWidget com o novo (como antes) so limpava o
    // palpite quando o status mudava entre dois updates consecutivos — se o comando
    // falhasse e o status ficasse parado no valor antigo, os dois eram iguais, a
    // limpeza nunca acontecia, e o botao mentia ate o timer de seguranca estourar.
    if (_optimisticPlaybackStatus != null &&
        widget.session.playbackStatus != _statusWhenGuessed) {
      _clearOptimistic();
    }

    final timelineChanged =
        oldWidget.session.position != widget.session.position ||
            oldWidget.session.duration != widget.session.duration ||
            oldWidget.session.positionUpdatedAtUtc !=
                widget.session.positionUpdatedAtUtc ||
            oldWidget.session.playbackStatus != widget.session.playbackStatus;

    if (!_isDragging && timelineChanged) {
      _displayedPosition = _computeAnchoredPosition(widget.session);
    }
    _syncPositionTimer();
  }

  @override
  void dispose() {
    _optimisticTimer?.cancel();
    _positionTimer?.cancel();
    super.dispose();
  }

  double _computeAnchoredPosition(MediaSession session) {
    final duration =
        session.duration.isFinite && session.duration > 0 ? session.duration : 0.0;
    var pos = session.position.isFinite && session.position > 0
        ? session.position
        : 0.0;
    if (_isDisplayPlaying && session.positionUpdatedAtUtc != null) {
      final elapsedMs = DateTime.now()
          .toUtc()
          .difference(session.positionUpdatedAtUtc!)
          .inMilliseconds;
      if (elapsedMs > 0) {
        pos += elapsedMs / 1000.0;
      }
    }
    if (duration > 0 && pos > duration) {
      pos = duration;
    }
    return pos;
  }

  void _syncPositionTimer() {
    final shouldTick = !widget.session.ambiguous &&
        !_isDragging &&
        _isDisplayPlaying &&
        _safeDuration > 0;
    if (shouldTick) {
      _positionTimer ??= Timer.periodic(const Duration(seconds: 1), (_) {
        if (!mounted || _isDragging) return;
        final duration = _safeDuration;
        if (duration <= 0 || !_isDisplayPlaying) {
          _positionTimer?.cancel();
          _positionTimer = null;
          return;
        }
        setState(() {
          _displayedPosition =
              (_displayedPosition + 1.0).clamp(0.0, duration);
        });
      });
    } else {
      _positionTimer?.cancel();
      _positionTimer = null;
    }
  }

  void _clearOptimistic() {
    _optimisticTimer?.cancel();
    _optimisticTimer = null;
    _optimisticPlaybackStatus = null;
    _statusWhenGuessed = null;
  }

  void _handlePlayPause() {
    final currentStatus =
        _optimisticPlaybackStatus ?? widget.session.playbackStatus ?? '';
    final isPlaying = currentStatus.toLowerCase() == 'playing';

    setState(() {
      _optimisticTimer?.cancel();
      _statusWhenGuessed = widget.session.playbackStatus;
      _optimisticPlaybackStatus = isPlaying ? 'Paused' : 'Playing';

      // Rede de seguranca: se nenhuma atualizacao chegar (backend fora do ar, comando
      // recusado), o botao volta a mostrar o estado real em vez de ficar mentindo.
      _optimisticTimer = Timer(const Duration(seconds: 4), () {
        if (mounted) {
          setState(() {
            _clearOptimistic();
            _syncPositionTimer();
          });
        }
      });
      _syncPositionTimer();
    });

    widget.onCommand('playpause');
  }

  void _handleSeekStart(double value) {
    setState(() {
      _isDragging = true;
      _dragPosition = value;
      _syncPositionTimer();
    });
  }

  void _handleSeekChanged(double value) {
    setState(() {
      _isDragging = true;
      _dragPosition = value;
    });
  }

  void _handleSeekEnd(double value) {
    final duration = _safeDuration;
    final clamped =
        duration > 0 ? value.clamp(0.0, duration) : 0.0;
    setState(() {
      _isDragging = false;
      _dragPosition = null;
      _displayedPosition = clamped;
      _syncPositionTimer();
    });
    widget.onSeek?.call(clamped);
  }

  @override
  Widget build(BuildContext context) {
    final isPlaying = _isDisplayPlaying;
    final duration = _safeDuration;
    final hasDuration = duration > 0;
    final currentPos = (_isDragging
            ? (_dragPosition ?? _displayedPosition)
            : _displayedPosition)
        .clamp(0.0, hasDuration ? duration : 1.0);
    final canSeek = !widget.session.ambiguous &&
        widget.session.canSeek &&
        hasDuration &&
        widget.onSeek != null;
    final remaining = hasDuration ? (duration - currentPos).clamp(0.0, duration) : 0.0;
    final timeStyle = Theme.of(context).textTheme.bodySmall?.copyWith(
          fontFeatures: const [FontFeature.tabularFigures()],
          color: Theme.of(context).colorScheme.onSurfaceVariant,
        );

    return Card(
      margin: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
      child: Padding(
        padding: const EdgeInsets.all(12.0),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            // Track info with album art
            Row(
              children: [
                // Album art
                if (widget.session.thumbnailBase64 != null &&
                    widget.session.thumbnailBase64!.isNotEmpty)
                  _buildAlbumArt()
                else
                  Container(
                    width: 56,
                    height: 56,
                    decoration: BoxDecoration(
                      color: Theme.of(context).colorScheme.surfaceContainerHighest,
                      borderRadius: BorderRadius.circular(8),
                    ),
                    child: Icon(Icons.music_note,
                        size: 32, color: Theme.of(context).colorScheme.onSurfaceVariant),
                  ),
                const SizedBox(width: 12),
                // Track and artist
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        widget.session.title ?? tr('Faixa desconhecida'),
                        style:
                            Theme.of(context).textTheme.titleMedium?.copyWith(
                                  fontWeight: FontWeight.bold,
                                ),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                      const SizedBox(height: 4),
                      Text(
                        widget.session.artist ?? tr('Artista desconhecido'),
                        style: Theme.of(context).textTheme.bodySmall,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ],
                  ),
                ),
              ],
            ),
            if (widget.session.resolvedByPlaying) ...[
              const SizedBox(height: 8),
              Text(
                tr('Mais de uma aba usa este player. Os comandos vão para a que está tocando agora: {title}.', {'title': widget.session.title ?? tr('Faixa desconhecida')}),
                style: Theme.of(context).textTheme.bodySmall,
              ),
            ],
            if (widget.session.ambiguous) ...[
              const SizedBox(height: 8),
              Text(
                tr('Mais de uma aba ou janela usa este player e o Windows não as distingue. Nenhuma (ou mais de uma) está tocando, então os controles ficam desligados para não pausar a errada.'),
                style: Theme.of(context).textTheme.bodySmall,
              ),
            ],
            const SizedBox(height: 8),
            // Seek bar and elapsed/remaining timestamps
            SliderTheme(
              data: SliderTheme.of(context).copyWith(
                trackHeight: 4,
                thumbShape: const RoundSliderThumbShape(enabledThumbRadius: 6),
                overlayShape: const RoundSliderOverlayShape(overlayRadius: 14),
              ),
              child: LabeledSlider(
                sliderKey: const Key('media-seek-slider'),
                label: tr('Posição de reprodução'),
                value: hasDuration ? currentPos : 0.0,
                min: 0.0,
                max: hasDuration ? duration : 1.0,
                semanticFormatterCallback: formatMediaDuration,
                onChangeStart: canSeek ? _handleSeekStart : null,
                onChanged: canSeek ? _handleSeekChanged : null,
                onChangeEnd: canSeek ? _handleSeekEnd : null,
              ),
            ),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 12),
              child: Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  Text(
                    formatMediaDuration(hasDuration ? currentPos : 0.0),
                    key: const Key('media-elapsed-time'),
                    style: timeStyle,
                  ),
                  GestureDetector(
                    onTap: hasDuration
                        ? () => setState(() => _showRemaining = !_showRemaining)
                        : null,
                    child: Semantics(
                      button: hasDuration,
                      label: tr('Alternar tempo restante'),
                      child: Text(
                        _showRemaining && hasDuration
                            ? '-${formatMediaDuration(remaining)}'
                            : formatMediaDuration(duration),
                        key: const Key('media-duration-time'),
                        style: timeStyle,
                      ),
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 4),
            // Media control buttons
            Row(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                AccessibleIconButton(
                  icon: const Icon(Icons.skip_previous),
                  tooltip: tr('Faixa anterior'),
                  onPressed: !widget.session.ambiguous && widget.session.canGoPrevious
                      ? () => widget.onCommand('previous')
                      : null,
                  iconSize: 48,
                ),
                const SizedBox(width: 16),
                AccessibleIconButton(
                  icon: Icon(
                    isPlaying ? Icons.pause : Icons.play_arrow,
                  ),
                  tooltip: isPlaying ? tr('Pausar') : tr('Reproduzir'),
                  toggled: isPlaying,
                  onPressed: !widget.session.ambiguous && widget.session.canPlayPause
                      ? _handlePlayPause
                      : null,
                  iconSize: 48,
                ),
                const SizedBox(width: 16),
                AccessibleIconButton(
                  icon: const Icon(Icons.skip_next),
                  tooltip: tr('Próxima faixa'),
                  onPressed: !widget.session.ambiguous && widget.session.canGoNext
                      ? () => widget.onCommand('next')
                      : null,
                  iconSize: 48,
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildAlbumArt() {
    try {
      String base64String = widget.session.thumbnailBase64!;
      if (base64String.startsWith('data:image')) {
        base64String = base64String.split(',')[1];
      }

      final bytes = base64Decode(base64String);
      return ClipRRect(
        borderRadius: BorderRadius.circular(8),
        child: Image.memory(
          bytes,
          width: 56,
          height: 56,
          fit: BoxFit.cover,
          errorBuilder: (context, error, stackTrace) {
            return Container(
              width: 56,
              height: 56,
              decoration: BoxDecoration(
                color: Theme.of(context).colorScheme.surfaceContainerHighest,
                borderRadius: BorderRadius.circular(8),
              ),
              child: Icon(Icons.music_note, size: 32, color: Theme.of(context).colorScheme.onSurfaceVariant),
            );
          },
        ),
      );
    } catch (e) {
      return Container(
        width: 56,
        height: 56,
        decoration: BoxDecoration(
          color: Theme.of(context).colorScheme.surfaceContainerHighest,
          borderRadius: BorderRadius.circular(8),
        ),
        child: Icon(Icons.music_note, size: 32, color: Theme.of(context).colorScheme.onSurfaceVariant),
      );
    }
  }
}
