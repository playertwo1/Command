import 'package:command/src/stream_deck/tuya_display.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';

/// Cobre o que o botão da Tuya mostra: ligado/desligado, nível de dimmer e cor RGB.
///
/// Estes casos não dão para validar no aparelho: cada casa tem um conjunto diferente
/// de dispositivos, e um interruptor comum (que é o que temos aqui) nunca exercita
/// dimmer nem RGB. Os `status`/`functions` abaixo são cópias do formato real que a
/// API da Tuya devolveu para uma lâmpada RGB+CCT.
void main() {
  group('tuyaIsOn', () {
    test('usa o DP do próprio botão quando é booleano', () {
      expect(tuyaIsOn({'switch_led': true}, 'switch_led'), isTrue);
      expect(tuyaIsOn({'switch_led': false}, 'switch_led'), isFalse);
    });

    test('cai no switch do aparelho quando o DP do botão não é booleano', () {
      // Botão de brilho ainda precisa saber se a luz está acesa.
      final status = {'switch_led': true, 'bright_value_v2': 500};
      expect(tuyaIsOn(status, 'bright_value_v2'), isTrue);
    });

    test('não confunde outros booleanos com liga/desliga', () {
      // Só DPs que começam com "switch" contam; do contrário um "child_lock"
      // ligado faria o botão parecer aceso.
      expect(tuyaIsOn({'child_lock': true}, 'bright_value_v2'), isFalse);
    });

    test('desligado quando não há informação', () {
      expect(tuyaIsOn(const {}, 'switch_led'), isFalse);
    });
  });

  group('tuyaLevel', () {
    final functions = {
      'switch_led': {'type': 'Boolean', 'values': '{}'},
      'bright_value_v2': {
        'type': 'Integer',
        'values': '{"min":10,"max":1000,"scale":0,"step":1}',
      },
    };

    test('escala pela faixa real do aparelho, não por 0..100', () {
      // 505 em 10..1000 é ~50%. Tratar como 0..100 daria 100% (saturado).
      final level = tuyaLevel(
        {'bright_value_v2': 505},
        functions,
        'bright_value_v2',
      );
      expect(level, closeTo(0.5, 0.01));
    });

    test('mínimo da faixa é 0%, não 1%', () {
      expect(
        tuyaLevel({'bright_value_v2': 10}, functions, 'bright_value_v2'),
        0.0,
      );
    });

    test('máximo da faixa é 100%', () {
      expect(
        tuyaLevel({'bright_value_v2': 1000}, functions, 'bright_value_v2'),
        1.0,
      );
    });

    test('acha o DP de brilho mesmo quando o botão é o de liga/desliga', () {
      final level = tuyaLevel(
        {'bright_value_v2': 505},
        functions,
        'switch_led',
      );
      expect(level, closeTo(0.5, 0.01));
    });

    test('null quando o aparelho não tem nada dimerizável', () {
      final onlySwitch = {
        'switch_1': {'type': 'Boolean', 'values': '{}'},
      };
      expect(tuyaLevel({'switch_1': true}, onlySwitch, 'switch_1'), isNull);
    });

    test('valores fora da faixa são fixados em 0..1', () {
      expect(
        tuyaLevel({'bright_value_v2': 5000}, functions, 'bright_value_v2'),
        1.0,
      );
      expect(
        tuyaLevel({'bright_value_v2': -5}, functions, 'bright_value_v2'),
        0.0,
      );
    });

    test('faixa ilegível cai no padrão em vez de sumir com o indicador', () {
      final quebrado = {
        'bright_value_v2': {'type': 'Integer', 'values': 'nao-e-json'},
      };
      // Sem faixa válida assume 0..100, então 50 vira metade.
      expect(
        tuyaLevel({'bright_value_v2': 50}, quebrado, 'bright_value_v2'),
        closeTo(0.5, 0.01),
      );
    });
  });

  group('tuyaColor', () {
    test('converte o HSV da Tuya (h 0..360, s/v 0..1000)', () {
      final status = {
        'work_mode': 'colour',
        'colour_data_v2': '{"h":0,"s":1000,"v":1000}',
      };
      final color = tuyaColor(status);
      expect(color, isNotNull);
      // Vermelho puro.
      expect(color!.r, closeTo(1.0, 0.01));
      expect(color.g, closeTo(0.0, 0.01));
      expect(color.b, closeTo(0.0, 0.01));
    });

    test('h=240 vira azul', () {
      final color = tuyaColor({
        'work_mode': 'colour',
        'colour_data_v2': '{"h":240,"s":1000,"v":1000}',
      });
      expect(color!.b, closeTo(1.0, 0.01));
      expect(color.r, closeTo(0.0, 0.01));
    });

    test('ignora a cor em modo branco', () {
      // A Tuya mantém a última cor usada preenchida mesmo em modo branco; sem esta
      // checagem uma lâmpada em branco apareceria colorida no botão.
      final status = {
        'work_mode': 'white',
        'colour_data_v2': '{"h":0,"s":1000,"v":1000}',
      };
      expect(tuyaColor(status), isNull);
    });

    test('aceita o nome antigo colour_data', () {
      final color = tuyaColor({
        'work_mode': 'colour',
        'colour_data': '{"h":120,"s":1000,"v":1000}',
      });
      expect(color, isNotNull);
      expect(color!.g, closeTo(1.0, 0.01));
    });

    test('null em JSON inválido, sem estourar', () {
      expect(
        tuyaColor({'work_mode': 'colour', 'colour_data_v2': '{{{'}),
        isNull,
      );
      expect(tuyaColor({'work_mode': 'colour', 'colour_data_v2': ''}), isNull);
      expect(tuyaColor(const {}), isNull);
    });
  });

  group('tuyaIconFor', () {
    test('luz muda de ícone conforme o estado', () {
      expect(tuyaIconFor('dj', true), Icons.lightbulb);
      expect(tuyaIconFor('dj', false), Icons.lightbulb_outline);
    });

    test('categoria desconhecida cai num ícone genérico de toggle', () {
      expect(tuyaIconFor('categoria-nova', true), Icons.toggle_on);
      expect(tuyaIconFor(null, false), Icons.toggle_off);
    });
  });

  group('tuyaPhase (aparelho fake, sem conta nem rede)', () {
    final t0 = DateTime(2026, 12, 4, 12);
    Map state({bool connected = true, bool push = true}) => {
      'connected': connected,
      'push': push,
    };
    Map dev({bool online = true, bool on = false}) => {
      'online': online,
      'status': {'switch_led': on},
    };

    TuyaPhase phase({
      Map? s,
      Map? d,
      TuyaPending? pending,
      Duration after = Duration.zero,
      bool noDevice = false,
    }) => tuyaPhase(
      state: s ?? state(),
      device: noDevice ? null : (d ?? dev()),
      code: 'switch_led',
      pending: pending,
      now: t0.add(after),
    );

    test('disponível sem toque pendente', () {
      expect(phase(), TuyaPhase.available);
    });

    test('enviando até o push trazer o novo valor', () {
      expect(
        phase(
          pending: TuyaPending(false, t0),
          after: const Duration(seconds: 1),
        ),
        TuyaPhase.sending,
      );
    });

    test('confirmado só quando o valor do aparelho muda', () {
      expect(
        phase(d: dev(on: true), pending: TuyaPending(false, t0)),
        TuyaPhase.confirmed,
      );
    });

    test(
      'falha quando o push não confirma no prazo (sem inversão otimista)',
      () {
        expect(
          phase(pending: TuyaPending(false, t0), after: tuyaConfirmTimeout),
          TuyaPhase.failed,
        );
      },
    );

    test('aparelho offline, sessão caída e aparelho desaparecido', () {
      expect(phase(d: dev(online: false)), TuyaPhase.offline);
      expect(phase(s: state(push: false)), TuyaPhase.stale);
      expect(phase(s: state(connected: false)), TuyaPhase.stale);
      expect(phase(noDevice: true), TuyaPhase.failed);
    });

    test('reconcilia ao voltar o push', () {
      expect(phase(s: state(push: false)), TuyaPhase.stale);
      expect(phase(s: state()), TuyaPhase.available);
    });

    test('rótulos do selo', () {
      expect(tuyaPhaseLabel(TuyaPhase.available), isNull);
      expect(tuyaPhaseLabel(TuyaPhase.failed), 'Falha');
      expect(tuyaPhaseLabel(TuyaPhase.stale), 'Desatualizado');
    });

    test('brilho só com DP inteiro de brilho declarado', () {
      expect(
        tuyaSupportsBrightness({
          'switch_led': {'type': 'Boolean'},
        }),
        isFalse,
      );
      expect(
        tuyaSupportsBrightness({
          'bright_value_v2': {'type': 'Integer'},
        }),
        isTrue,
      );
    });
  });

  tuyaBrightnessAndBackendTests();
}

/// Brilho e fase publicada pelo PC (continuação da #16). Tudo com aparelho fake.
void tuyaBrightnessAndBackendTests() {
  final dimmer = {
    'switch_led': {'type': 'Boolean', 'values': '{}'},
    'bright_value_v2': {
      'type': 'Integer',
      'values': '{"min":10,"max":1000,"scale":0,"step":1}',
    },
  };

  group('tuyaBrightnessCode / tuyaSupportsBrightness', () {
    test('acha o DP de brilho e prefere o v2', () {
      expect(tuyaBrightnessCode(dimmer), 'bright_value_v2');
      final both = {
        ...dimmer,
        'bright_value': {'type': 'Integer', 'values': '{"min":0,"max":255}'},
      };
      expect(tuyaBrightnessCode(both), 'bright_value_v2');
    });

    test('sem brilho (tomada, luz simples): não oferece', () {
      final plug = {
        'switch_1': {'type': 'Boolean', 'values': '{}'},
      };
      expect(tuyaBrightnessCode(plug), isNull);
      expect(tuyaSupportsBrightness(plug), isFalse);
      expect(tuyaSupportsBrightness(dimmer), isTrue);
    });

    test('DP "bright" que não é inteiro não conta', () {
      final odd = {
        'bright_mode': {'type': 'Enum', 'values': '{}'},
      };
      expect(tuyaSupportsBrightness(odd), isFalse);
    });
  });

  group('tuyaPercentToRaw', () {
    test('mapeia 0/50/100% na faixa real 10..1000', () {
      expect(tuyaPercentToRaw(dimmer, 'bright_value_v2', 0), 10);
      expect(tuyaPercentToRaw(dimmer, 'bright_value_v2', 50), 505);
      expect(tuyaPercentToRaw(dimmer, 'bright_value_v2', 100), 1000);
    });

    test('trava fora de 0..100', () {
      expect(tuyaPercentToRaw(dimmer, 'bright_value_v2', 250), 1000);
      expect(tuyaPercentToRaw(dimmer, 'bright_value_v2', -5), 10);
    });

    test('respeita o passo', () {
      final f = {
        'b': {'type': 'Integer', 'values': '{"min":0,"max":100,"step":10}'},
      };
      expect(tuyaPercentToRaw(f, 'b', 43), 40);
    });

    test('faixa ilegível ou ausente não gera valor', () {
      expect(
        tuyaPercentToRaw(
          {
            'b': {'type': 'Integer', 'values': 'x'},
          },
          'b',
          50,
        ),
        isNull,
      );
      expect(
        tuyaPercentToRaw(
          {
            'b': {'type': 'Integer', 'values': '{"min":5}'},
          },
          'b',
          50,
        ),
        isNull,
      );
      expect(tuyaPercentToRaw(const {}, 'b', 50), isNull);
    });
  });

  group('tuyaBackendPhase + tuyaPhase com fase do PC', () {
    final now = DateTime(2026, 12, 4, 12);
    final state = {
      'connected': true,
      'push': true,
      'buttons': {
        'd1/switch_led': {
          'deviceId': 'd1',
          'code': 'switch_led',
          'phase': 'sending',
        },
        'd1/bright_value_v2': {'phase': 'failed'},
        'd2/switch_led': {'phase': 'available'},
        'd3/switch_led': {'phase': 'inventada'},
      },
    };
    final online = {
      'id': 'd1',
      'online': true,
      'status': {'switch_led': false},
    };

    test('lê a fase publicada, ignora fase desconhecida e ausente', () {
      expect(tuyaBackendPhase(state, 'd1', 'switch_led'), TuyaPhase.sending);
      expect(
        tuyaBackendPhase(state, 'd1', 'bright_value_v2'),
        TuyaPhase.failed,
      );
      expect(tuyaBackendPhase(state, 'd3', 'switch_led'), isNull);
      expect(tuyaBackendPhase(state, 'dx', 'switch_led'), isNull);
      expect(tuyaBackendPhase({'connected': true}, 'd1', 'switch_led'), isNull);
    });

    test('sending/failed/confirmed do PC valem sem toque local', () {
      for (final p in [
        TuyaPhase.sending,
        TuyaPhase.failed,
        TuyaPhase.confirmed,
      ]) {
        expect(
          tuyaPhase(
            state: state,
            device: online,
            code: 'switch_led',
            now: now,
            backend: p,
          ),
          p,
        );
      }
    });

    test('offline, desatualizado e sumido vencem a fase do PC', () {
      expect(
        tuyaPhase(
          state: state,
          device: {...online, 'online': false},
          code: 'switch_led',
          now: now,
          backend: TuyaPhase.sending,
        ),
        TuyaPhase.offline,
      );
      expect(
        tuyaPhase(
          state: {...state, 'push': false},
          device: online,
          code: 'switch_led',
          now: now,
          backend: TuyaPhase.confirmed,
        ),
        TuyaPhase.stale,
      );
      expect(
        tuyaPhase(
          state: state,
          device: null,
          code: 'switch_led',
          now: now,
          backend: TuyaPhase.sending,
        ),
        TuyaPhase.failed,
      );
    });

    test('"available" do PC cai no fallback local (toque pendente)', () {
      final pending = TuyaPending(
        false,
        now.subtract(const Duration(seconds: 1)),
      );
      expect(
        tuyaPhase(
          state: state,
          device: online,
          code: 'switch_led',
          pending: pending,
          now: now,
          backend: TuyaPhase.available,
        ),
        TuyaPhase.sending,
      );
    });
  });

  group('política e agrupamento por cômodo', () {
    test(
      'permite apenas luzes, interruptores e tomadas; bloqueia câmera e fechadura',
      () {
        expect(tuyaIsAllowedCategory('dj'), isTrue);
        expect(tuyaIsAllowedCategory('cz'), isTrue);
        expect(tuyaIsAllowedCategory('pc'), isTrue);
        expect(tuyaIsAllowedCategory('kg'), isTrue);
        expect(tuyaIsAllowedCategory('sp'), isFalse);
        expect(tuyaIsAllowedCategory('ms'), isFalse);
        expect(tuyaIsAllowedCategory(''), isFalse);
        expect(tuyaIsAllowedCategory(null), isFalse);
      },
    );

    test('permite apenas DPs seguros de luz/tomada', () {
      expect(tuyaIsAllowedFunction('switch_led', {'type': 'Boolean'}), isTrue);
      expect(tuyaIsAllowedFunction('switch_1', {'type': 'Boolean'}), isTrue);
      expect(
        tuyaIsAllowedFunction('bright_value_v2', {
          'type': 'Integer',
        }, category: 'dj'),
        isTrue,
      );
      expect(
        tuyaIsAllowedFunction('temp_value_v2', {
          'type': 'Integer',
        }, category: 'dj'),
        isTrue,
      );
      expect(
        tuyaIsAllowedFunction('colour_data_v2', {
          'type': 'Json',
        }, category: 'dj'),
        isTrue,
      );
      expect(
        tuyaIsAllowedFunction('work_mode', {'type': 'Enum'}, category: 'dj'),
        isTrue,
      );
      expect(
        tuyaIsAllowedFunction('bright_value', {
          'type': 'Integer',
        }, category: 'cz'),
        isFalse,
      );

      expect(tuyaIsAllowedFunction('child_lock', {'type': 'Boolean'}), isFalse);
      expect(
        tuyaIsAllowedFunction('countdown_1', {'type': 'Integer'}),
        isFalse,
      );
      expect(tuyaIsAllowedFunction('unlock_ble', {'type': 'Boolean'}), isFalse);
      expect(tuyaIsAllowedFunction('custom_raw', {'type': 'Raw'}), isFalse);
      expect(tuyaIsAllowedFunction('custom_str', {'type': 'String'}), isFalse);
    });

    test(
      'agrupa dispositivos permitidos por cômodo com Sem cômodo por último',
      () {
        final grouped = tuyaGroupDevicesByRoom([
          {
            'id': '1',
            'name': 'Tomada Mesa',
            'category': 'cz',
            'homeName': 'Casa A',
            'roomName': 'Escritório',
          },
          {'id': '2', 'name': 'Abajur', 'category': 'dj', 'roomName': ''},
          {
            'id': '3',
            'name': 'Luz Teto',
            'category': 'dj',
            'homeName': 'Casa A',
            'roomName': 'Sala',
          },
          {
            'id': '6',
            'name': 'Luz Sala 2',
            'category': 'dj',
            'homeName': 'Casa B',
            'roomName': 'Sala',
          },
          {'id': '4', 'name': 'Câmera', 'category': 'sp', 'roomName': 'Sala'},
          {
            'id': '5',
            'name': 'Fechadura',
            'category': 'ms',
            'roomName': 'Entrada',
          },
        ]);

        expect(grouped.keys.toList(), [
          'Casa A · Escritório',
          'Casa A · Sala',
          'Casa B · Sala',
          tuyaUnassignedRoom,
        ]);
        expect(grouped['Casa A · Sala']!.map((d) => d['id']).toList(), ['3']);
        expect(grouped[tuyaUnassignedRoom]!.map((d) => d['id']).toList(), [
          '2',
        ]);
      },
    );
  });
}
