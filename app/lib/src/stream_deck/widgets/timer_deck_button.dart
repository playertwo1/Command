import 'dart:async';

import 'package:command/core/core.dart';
import 'package:command/src/services/signalr_service.dart';
import 'package:material_ui/material_ui.dart';
import '../buttons/button_look.dart';
import '../buttons/colors.dart';

/// Botão de timer/cronômetro/pomodoro/contador. O PC manda o estado só quando algo
/// muda; aqui o tempo anda sozinho a partir do instante em que o estado chegou.
class TimerDeckButton extends StatefulWidget {
  final DeckButton button;
  final VoidCallback onTap;
  final VoidCallback onLongPress;
  final VoidCallback? onDoubleTap;
  final String? onLongPressHint;
  final String? onDoubleTapHint;
  final Color? color;
  final Color? activeColor;
  final bool failed;

  const TimerDeckButton({
    super.key,
    required this.button,
    required this.onTap,
    required this.onLongPress,
    this.onDoubleTap,
    this.onLongPressHint,
    this.onDoubleTapHint,
    this.color,
    this.activeColor,
    this.failed = false,
  });

  static const stateEvent = 'ReceiveTimerState';

  @override
  State<TimerDeckButton> createState() => _TimerDeckButtonState();
}

class _TimerDeckButtonState extends State<TimerDeckButton> {
  Timer? _ticker;
  bool _wasFinished = false;
  String? _lastPhase;
  bool _seen = false;

  Map<String, String> get _params =>
      widget.button.action?.parameters ?? const {};

  /// Timer exibido: o do próprio botão ou o de outro ("zerar" ao lado do relógio).
  String get _timerId {
    final target = _params['target'];
    return (target == null || target.isEmpty || target == 'self')
        ? widget.button.id
        : target;
  }

  @override
  void dispose() {
    _ticker?.cancel();
    super.dispose();
  }

  /// Liga o relógio local só enquanto algo está correndo.
  void _syncTicker(bool running) {
    if (running && _ticker == null) {
      _ticker = Timer.periodic(const Duration(milliseconds: 500), (_) {
        if (mounted) setState(() {});
      });
    } else if (!running && _ticker != null) {
      _ticker!.cancel();
      _ticker = null;
    }
  }

  /// Vibra quando uma contagem termina ou o pomodoro troca de fase.
  void _alertOnTransition(Map<String, dynamic> t) {
    final finished = t['finished'] == true;
    final phase = t['phase'] as String?;
    final changedPhase =
        _lastPhase != null && phase != null && phase != _lastPhase;
    // Na primeira leitura só registra: abrir o deck com um timer já terminado não vibra.
    if (_seen && ((finished && !_wasFinished) || changedPhase)) {
      ThemeController.instance.alertFeedback();
    }
    _wasFinished = finished;
    _lastPhase = t['mode'] == 'pomodoro' ? phase : null;
    _seen = true;
  }

  @override
  Widget build(BuildContext context) {
    return Watch((context) {
      final all = Injector.get<SignalRService>().stateOf(
        TimerDeckButton.stateEvent,
      );
      final receivedAt =
          (all['_receivedAt'] as num?)?.toInt() ??
          DateTime.now().millisecondsSinceEpoch;
      final raw = all[_timerId];
      final t = raw is Map
          ? Map<String, dynamic>.from(raw)
          : <String, dynamic>{};

      final running = t['running'] == true;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) {
          _syncTicker(running);
          _alertOnTransition(t);
        }
      });

      return _render(t, receivedAt);
    });
  }

  Widget _render(Map<String, dynamic> t, int receivedAt) {
    final mode = (t['mode'] as String?) ?? _params['mode'] ?? 'countdown';
    final running = t['running'] == true;
    final finished = t['finished'] == true;
    var elapsed = (t['elapsedMs'] as num?)?.toInt() ?? 0;
    if (running) {
      elapsed += DateTime.now().millisecondsSinceEpoch - receivedAt;
    }
    final duration =
        (t['durationMs'] as num?)?.toInt() ??
        ((double.tryParse(_params['durationMin'] ?? '') ?? 5) * 60000).round();

    String big;
    String small;
    double? progress;
    IconData icon;
    switch (mode) {
      case 'counter':
        big = '${(t['count'] as num?)?.toInt() ?? 0}';
        small = tr('Contador');
        icon = Icons.exposure_plus_1;
        break;
      case 'stopwatch':
        big = _clock(elapsed, roundUp: false);
        small = running
            ? tr('Cronômetro')
            : (elapsed > 0 ? tr('Pausado') : tr('Cronômetro'));
        icon = Icons.timer_outlined;
        break;
      case 'pomodoro':
        final remaining = (duration - elapsed).clamp(0, duration);
        big = _clock(remaining);
        final cycles = (t['cycles'] as num?)?.toInt() ?? 0;
        small = '${t['phase'] == 'break' ? tr('Pausa') : tr('Foco')} · $cycles';
        progress = duration > 0 ? elapsed / duration : null;
        icon = t['phase'] == 'break' ? Icons.coffee : Icons.psychology;
        break;
      default:
        final remaining = (duration - elapsed).clamp(0, duration);
        big = _clock(remaining);
        small = finished ? tr('Fim!') : (running ? tr('Timer') : tr('Pausado'));
        if (!running && !finished && elapsed == 0) small = tr('Timer');
        progress = duration > 0 ? elapsed / duration : null;
        icon = Icons.hourglass_bottom;
    }

    final op = (_params['operation'] ?? 'toggle').toLowerCase();
    final label = (widget.button.label?.isNotEmpty ?? false)
        ? widget.button.label!
        : switch (op) {
            'reset' => tr('Zerar'),
            'skip' => tr('Pular'),
            'decrement' => '−',
            _ => small,
          };

    return DeckTile(
      color: widget.color,
      active: finished,
      activeColor: widget.activeColor,
      failed: widget.failed,
      onTap: widget.onTap,
      onLongPress: widget.onLongPress,
      onDoubleTap: widget.onDoubleTap,
      onLongPressHint: widget.onLongPressHint,
      onDoubleTapHint: widget.onDoubleTapHint,
      radius: widget.button.cornerRadius?.toDouble(),
      borderWidth: widget.button.borderWidth?.toDouble(),
      borderColor: parseHexColor(widget.button.borderColor),
      haptic: widget.button.haptic,
      child: LayoutBuilder(
        builder: (context, c) {
          final fg = DeckTile.foregroundOf(context);
          final textScaler = MediaQuery.textScalerOf(context);
          final textWidth = c.maxWidth.isFinite
              ? (c.maxWidth - 8).clamp(0.0, double.infinity).toDouble()
              : 64.0;
          // The tile frame applies its own inset before this child. Account for
          // the additional padding below when deciding whether the icon fits.
          final contentHeight = c.maxHeight.isFinite
              ? (c.maxHeight - 8).clamp(0.0, double.infinity).toDouble()
              : double.infinity;
          final numberPreferred = (textWidth * 0.36)
              .clamp(12.0, 22.0)
              .toDouble();
          final labelPreferred = (textWidth * 0.2).clamp(12.0, 14.0).toDouble();
          final numberSize = ButtonLook.fitWordsFontSize(
            big,
            numberPreferred,
            textWidth,
            textScaler,
          );
          final labelSize = ButtonLook.fitWordsFontSize(
            label,
            labelPreferred,
            textWidth,
            textScaler,
          );
          final compact = contentHeight < 72 || textWidth < 72;

          return Padding(
            padding: const EdgeInsets.all(4),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                if (!compact) ...[
                  Icon(op == 'reset' ? Icons.restart_alt : icon, size: 16),
                  const SizedBox(height: 2),
                ],
                Text(
                  big,
                  maxLines: 1,
                  softWrap: false,
                  overflow: TextOverflow.ellipsis,
                  textAlign: TextAlign.center,
                  style: TextStyle(
                    fontSize: numberSize,
                    fontWeight: FontWeight.bold,
                    fontFeatures: const [FontFeature.tabularFigures()],
                  ),
                ),
                const SizedBox(height: 2),
                Text(
                  label,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  textAlign: TextAlign.center,
                  style: TextStyle(
                    fontSize: labelSize,
                    color: fg.withValues(alpha: 0.75),
                  ),
                ),
                if (progress != null && contentHeight >= 80) ...[
                  const SizedBox(height: 4),
                  SizedBox(
                    width: textWidth * 0.8,
                    child: ExcludeSemantics(
                      child: ClipRRect(
                        borderRadius: BorderRadius.circular(2),
                        child: LinearProgressIndicator(
                          value: progress.clamp(0.0, 1.0),
                          minHeight: 3,
                          backgroundColor: fg.withValues(alpha: 0.15),
                          valueColor: AlwaysStoppedAnimation(
                            fg.withValues(alpha: 0.8),
                          ),
                        ),
                      ),
                    ),
                  ),
                ],
              ],
            ),
          );
        },
      ),
    );
  }

  /// mm:ss, ou h:mm:ss a partir de uma hora. Arredonda para cima numa contagem
  /// regressiva não mostrar 00:00 com tempo sobrando.
  static String _clock(int ms, {bool roundUp = true}) {
    final total = roundUp ? (ms / 1000).ceil() : ms ~/ 1000;
    final h = total ~/ 3600;
    final m = (total % 3600) ~/ 60;
    final s = total % 60;
    String two(int v) => v.toString().padLeft(2, '0');
    return h > 0 ? '$h:${two(m)}:${two(s)}' : '${two(m)}:${two(s)}';
  }
}
