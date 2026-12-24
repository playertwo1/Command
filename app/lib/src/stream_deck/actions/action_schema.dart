import 'package:command/core/command_client/models/action_schema_models.dart';
import 'package:material_ui/material_ui.dart';

import '../buttons/button_icons.dart';

export 'package:command/core/command_client/models/action_schema_models.dart'
    show ActionField, ActionSchema, FieldOption;

extension ActionSchemaIcon on ActionSchema {
  IconData get iconData => actionIcon(icon);
}

/// Ícone de um tipo de ação pelo nome que o PC manda. Nome desconhecido vira genérico.
IconData actionIcon(String name) => buttonIconData(name);

/// Catálogo usado quando o PC ainda roda uma versão sem /api/actions/schema.
/// Espelha o que esses servidores aceitam.
const fallbackActionCatalog = <ActionSchema>[
  ActionSchema(
    type: 'catalog_app',
    title: 'Abrir app autorizado',
    icon: 'launch',
    category: 'Sistema',
    description: 'Abre um aplicativo da lista autorizada do PC.',
    fields: [
      ActionField(
        key: 'appId',
        label: 'Aplicativo',
        kind: 'select',
        optionsSource: '/api/apps',
        required: true,
      ),
    ],
  ),
  ActionSchema(
    type: 'hotkey',
    title: 'Atalho de teclado',
    icon: 'keyboard',
    category: 'Sistema',
    editor: 'hotkey',
    privileged: true,
    fields: [
      ActionField(
        key: 'keys',
        label: 'Teclas',
        hint: '^C',
        help: '^ = Ctrl, + = Shift, % = Alt, # = Win, {ENTER}, {F5}…',
        required: true,
      ),
    ],
  ),
  ActionSchema(
    type: 'type_text',
    title: 'Digitar texto',
    icon: 'keyboard',
    category: 'Sistema',
    description: 'Digita um texto ou comando na janela em foco.',
    privileged: true,
    fields: [
      ActionField(
        key: 'text',
        label: 'Texto',
        kind: 'multiline',
        hint: 'Olá!\nTudo bem?',
        help: 'Máximo de 500 caracteres. Quebras de linha viram Enter.',
        required: true,
        max: 500,
      ),
      ActionField(
        key: 'pressEnter',
        label: 'Pressionar Enter ao final',
        kind: 'toggle',
        defaultValue: 'false',
        help: 'Envia a tecla Enter depois de digitar o texto.',
      ),
    ],
  ),
  ActionSchema(
    type: 'launch_app',
    title: 'Abrir programa',
    icon: 'launch',
    category: 'Sistema',
    privileged: true,
    fields: [
      ActionField(
        key: 'path',
        label: 'Caminho',
        hint: r'C:\Windows\System32\notepad.exe',
        required: true,
      ),
    ],
  ),
  ActionSchema(
    type: 'media',
    title: 'Mídia',
    icon: 'play',
    category: 'Mídia',
    fields: [
      ActionField(
        key: 'command',
        label: 'Comando',
        kind: 'select',
        defaultValue: 'playpause',
        options: [
          FieldOption('playpause', 'Play / Pause'),
          FieldOption('next', 'Próxima faixa'),
          FieldOption('previous', 'Faixa anterior'),
          FieldOption('stop', 'Parar'),
          FieldOption('play', 'Play'),
          FieldOption('pause', 'Pause'),
        ],
      ),
    ],
  ),
  ActionSchema(
    type: 'mixer',
    title: 'Volume e mudo',
    icon: 'volume_up',
    category: 'Mídia',
    stateful: true,
    editor: 'mixer',
  ),
  ActionSchema(
    type: 'multi',
    title: 'Multi-ação',
    icon: 'playlist_play',
    category: 'Utilidades',
    editor: 'multi',
  ),
  ActionSchema(
    type: 'discord',
    title: 'Discord',
    icon: 'headset_mic',
    category: 'Streaming',
    stateful: true,
    editor: 'discord',
    settings: 'discord',
  ),
  ActionSchema(
    type: 'obs',
    title: 'OBS Studio',
    icon: 'videocam',
    category: 'Streaming',
    stateful: true,
    settings: 'obs',
    stateEvent: 'ReceiveObsState',
    fields: [
      ActionField(
        key: 'operation',
        label: 'Ação do OBS',
        kind: 'select',
        defaultValue: 'setScene',
        options: [
          FieldOption('setScene', 'Trocar de cena'),
          FieldOption('toggleRecord', 'Gravar (alternar)'),
          FieldOption('toggleStream', 'Transmitir / Live (alternar)'),
          FieldOption('toggleVirtualCam', 'Câmera virtual (alternar)'),
          FieldOption('toggleReplayBuffer', 'Replay buffer (alternar)'),
          FieldOption('saveReplay', 'Salvar replay'),
          FieldOption('toggleInputMute', 'Mutar fonte de áudio (alternar)'),
        ],
      ),
      ActionField(
        key: 'scene',
        label: 'Cena',
        kind: 'select',
        optionsSource: '/api/obs/scenes',
        required: true,
        visibleWhen: {
          'operation': ['setScene'],
        },
      ),
      ActionField(
        key: 'inputName',
        label: 'Fonte de áudio',
        kind: 'select',
        optionsSource: '/api/obs/audio-inputs',
        required: true,
        visibleWhen: {
          'operation': ['toggleInputMute'],
        },
      ),
    ],
  ),
  ActionSchema(
    type: 'soundboard',
    title: 'Soundboard',
    icon: 'campaign',
    category: 'Streaming',
    editor: 'soundboard',
  ),
  ActionSchema(
    type: 'tuya',
    title: 'Casa inteligente (Tuya)',
    icon: 'lightbulb',
    category: 'Casa',
    stateful: true,
    editor: 'tuya',
    settings: 'tuya',
  ),
  ActionSchema(
    type: 'open_profile',
    title: 'Abrir perfil',
    icon: 'folder',
    category: 'Navegação',
    editor: 'open_profile',
  ),
  ActionSchema(
    type: 'back',
    title: 'Voltar',
    icon: 'arrow_back',
    category: 'Navegação',
    description: 'Volta ao perfil anterior.',
  ),
];
