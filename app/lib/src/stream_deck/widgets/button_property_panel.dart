import 'dart:async';
import 'dart:convert';
import 'dart:math' as math;

import 'package:command/core/core.dart';
import 'package:command/src/home/friendly_pc_error.dart';
import 'package:command/src/stream_deck/actions/action_catalog.dart';
import 'package:command/src/stream_deck/actions/action_picker.dart';
import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:material_ui/material_ui.dart';
import 'package:flutter/semantics.dart';

import '../buttons/colors.dart';
import 'editor/icon_library_picker.dart';
import 'editor/info_section.dart';
import 'editor/look_pickers.dart';
import 'editor/two_state_section.dart';

/// Editor de um botão: rótulo, ações (toque, toque longo, toque duplo), dois estados,
/// informação no botão, ícone e cores. A escolha de cada ação fica no [ActionPicker];
/// as seções maiores ficam em `editor/`.
class ButtonPropertyPanel extends StatefulWidget {
  final DeckButton button;
  final Function(DeckButton) onSave;
  final VoidCallback? onCancel;
  final List<DeckProfile> profiles;
  final String? activeProfileId;
  final int? gridRows;
  final int? gridColumns;
  final Future<void> Function(int row, int column)? onMove;
  final Future<void> Function(DeckAction action, {bool confirmed})?
  onTestAction;

  const ButtonPropertyPanel({
    super.key,
    required this.button,
    required this.onSave,
    this.onCancel,
    this.profiles = const [],
    this.activeProfileId,
    this.gridRows,
    this.gridColumns,
    this.onMove,
    this.onTestAction,
  });

  static Key stateKeyFor(DeckButton button) =>
      ValueKey((button.id, button.row, button.column));

  @override
  State<ButtonPropertyPanel> createState() => ButtonPropertyPanelState();
}

class ButtonPropertyPanelState extends State<ButtonPropertyPanel> {
  final _catalog = ActionCatalog.instance;
  late final _labelController = TextEditingController(
    text: widget.button.label,
  );
  late final String _newId = DateTime.now().millisecondsSinceEpoch.toString();
  String? _initialJson;

  /// Há mudanças no formulário que ainda não foram salvas?
  bool get isDirty =>
      _initialJson != null && jsonEncode(_compose().toJson()) != _initialJson;

  /// Ação de cada gesto. Null = nenhuma.
  late DeckAction? _tap = widget.button.action?.type == 'none'
      ? null
      : widget.button.action;
  late DeckAction? _longPress = widget.button.longPressAction;
  late DeckAction? _doubleTap = widget.button.doubleTapAction;

  late Color _color =
      parseHexColor(widget.button.backgroundColor) ?? ColorRow.palette.first;
  late Color _activeColor =
      parseHexColor(widget.button.activeColor) ??
      CommandColors.darkDefault.danger;
  late String? _icon = widget.button.iconName;
  late String? _iconBase64 = widget.button.iconBase64;

  late String? _infoType = widget.button.dynamicType;
  late Map<String, String> _infoParams = Map.of(
    widget.button.dynamicParameters ?? const {},
  );
  late TwoStateValue _twoState = TwoStateValue.of(widget.button);
  late int _row = widget.button.row;
  late int _column = widget.button.column;
  late int _columnSpan = widget.button.columnSpan;
  late int _rowSpan = widget.button.rowSpan;
  final _formKey = GlobalKey<FormState>();
  final _rowFieldKey = GlobalKey<FormFieldState<int>>();
  final _colFieldKey = GlobalKey<FormFieldState<int>>();
  bool _moving = false;
  bool _testing = false;
  late int? _fontSize = widget.button.labelFontSize;
  late String _align = widget.button.labelAlign ?? 'center';
  late String _valign = widget.button.labelVAlign ?? 'center';
  late bool _hideLabel = widget.button.hideLabel;
  late int _radius = widget.button.cornerRadius ?? -1;
  late double _border = (widget.button.borderWidth ?? 0).toDouble();
  late Color _borderColor =
      parseHexColor(widget.button.borderColor) ?? kAccentChoices.first.color;
  late String _haptic = widget.button.haptic ?? '';
  late bool _holdToPress = widget.button.holdToPress;
  late bool _holdRepeat = widget.button.holdRepeat;

  /// Ações que refletem um estado ligado/desligado (e portanto têm "cor de ativo").
  bool get _isStatefulAction => _catalog.find(_tap?.type)?.stateful ?? false;

  bool get _isMixerSlider =>
      _infoType == 'slider' ||
      _infoType == 'mixer_slider' ||
      _infoType == 'display_brightness_slider';

  bool get _showsActive =>
      !_isMixerSlider && (_isStatefulAction || _twoState.toggle);

  /// No navegador o painel roda no configurador (localhost); fora dele, no celular.
  bool get _remote => !kIsWeb;

  @override
  void initState() {
    super.initState();
    _catalog.load();
    _initialJson = jsonEncode(_compose().toJson());
  }

  @override
  void didUpdateWidget(covariant ButtonPropertyPanel oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.button.id != oldWidget.button.id ||
        widget.button.row != oldWidget.button.row ||
        widget.button.column != oldWidget.button.column) {
      _row = widget.button.row;
      _column = widget.button.column;
      _syncInitialPosition(_row, _column);
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted) return;
        _rowFieldKey.currentState?.didChange(_row);
        _colFieldKey.currentState?.didChange(_column);
      });
    }
  }

  void _syncInitialPosition(int row, int column) {
    final initial = _initialJson;
    if (initial == null) return;
    final decoded = Map<String, dynamic>.from(jsonDecode(initial) as Map);
    decoded['row'] = row;
    decoded['column'] = column;
    _initialJson = jsonEncode(decoded);
  }

  Future<void> _moveTo(int targetRow, int targetColumn) async {
    final onMove = widget.onMove;
    if (onMove == null || _moving) return;
    if (targetRow == _row && targetColumn == _column) return;
    _moving = true;
    try {
      await onMove(targetRow, targetColumn);
      if (!mounted) return;
      setState(() {
        _row = targetRow;
        _column = targetColumn;
        _syncInitialPosition(targetRow, targetColumn);
      });
      _rowFieldKey.currentState?.didChange(targetRow);
      _colFieldKey.currentState?.didChange(targetColumn);
      final view = View.maybeOf(context);
      if (view != null) {
        final announcement = tr(
          'Botão movido para linha {row}, coluna {column}.',
          {'row': targetRow + 1, 'column': targetColumn + 1},
        );
        unawaited(
          SemanticsService.sendAnnouncement(
            view,
            announcement,
            Directionality.of(context),
          ),
        );
      }
    } catch (_) {
      if (mounted) {
        _rowFieldKey.currentState?.didChange(_row);
        _colFieldKey.currentState?.didChange(_column);
      }
      rethrow;
    } finally {
      _moving = false;
    }
  }

  @override
  void dispose() {
    _labelController.dispose();
    super.dispose();
  }

  DeckButton _compose() {
    final hasInfo = _infoType != null && _infoType!.isNotEmpty;
    final activeLabel = _twoState.activeLabel.trim();
    return DeckButton(
      id: widget.button.id.isEmpty ? _newId : widget.button.id,
      row: _row,
      column: _column,
      label: _labelController.text,
      backgroundColor: colorToHex(_color),
      activeColor: _showsActive ? colorToHex(_activeColor) : null,
      iconName: _icon,
      iconBase64: _iconBase64,
      dynamicType: _infoType,
      dynamicParameters: hasInfo && _infoParams.isNotEmpty
          ? Map.of(_infoParams)
          : null,
      action: _isMixerSlider ? null : _tap,
      longPressAction: _isMixerSlider ? null : _longPress,
      doubleTapAction: _isMixerSlider ? null : _doubleTap,
      toggle: !_isMixerSlider && _twoState.toggle,
      activeAction: !_isMixerSlider && _twoState.toggle
          ? _twoState.activeAction
          : null,
      activeLabel: _showsActive && activeLabel.isNotEmpty ? activeLabel : null,
      activeIconName: _showsActive ? _twoState.activeIcon : null,
      activeIconBase64: _showsActive ? _twoState.activeIconBase64 : null,
      columnSpan: _columnSpan,
      rowSpan: _rowSpan,
      labelFontSize: _fontSize,
      labelAlign: _align,
      labelVAlign: _valign,
      hideLabel: _hideLabel,
      cornerRadius: _radius < 0 ? null : _radius,
      borderWidth: _border.round() == 0 ? null : _border.round(),
      borderColor: _border.round() == 0 ? null : colorToHex(_borderColor),
      haptic: _haptic.isEmpty ? null : _haptic,
      holdToPress: !_isMixerSlider && _tap?.type == 'hotkey' && _holdToPress,
      holdRepeat: _holdRepeat,
    );
  }

  void _save() {
    if (_formKey.currentState != null && !_formKey.currentState!.validate()) {
      return;
    }
    final button = _compose();
    setState(() => _initialJson = jsonEncode(button.toJson()));
    widget.onSave(button);
  }

  void _delete() {
    widget.onSave(
      DeckButton(
        id: '',
        row: _row,
        column: _column,
        label: '',
        backgroundColor: '',
      ),
    );
  }

  /// Preenche o rótulo com a sugestão da ação, se ele estiver vazio ou no padrão.
  void _suggestLabel(String label) {
    final current = _labelController.text.trim();
    if (current.isEmpty ||
        current == tr('Novo botão') ||
        current == 'Novo botão' ||
        current == 'New Button') {
      _labelController.text = label;
    }
  }

  void _suggestIcon(String base64) => setState(() {
    _iconBase64 = base64;
    _icon = null;
  });

  Future<void> _pickImage() async {
    final image = await pickButtonImage();
    if (image != null) _suggestIcon(image);
  }

  ActionPicker _picker(
    String label,
    DeckAction? initial,
    ValueChanged<DeckAction?> onChanged,
  ) => ActionPicker(
    label: label,
    initial: initial,
    onChanged: onChanged,
    remote: _remote,
    profiles: widget.profiles,
    activeProfileId: widget.activeProfileId,
    suggestLabel: _suggestLabel,
    suggestIcon: _suggestIcon,
  );

  @override
  Widget build(BuildContext context) {
    // Watch: o catálogo do PC chega depois do primeiro build e pode mudar os campos.
    return Watch((context) {
      _catalog.schemas.value;
      return Column(
        children: [
          Expanded(
            child: Form(
              key: _formKey,
              child: SingleChildScrollView(
                padding: const EdgeInsets.all(16),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      widget.button.id.isEmpty
                          ? tr('Novo botão')
                          : tr('Editar botão'),
                      style: Theme.of(context).textTheme.titleLarge,
                    ),
                    const SizedBox(height: 24),
                    TextField(
                      controller: _labelController,
                      decoration: InputDecoration(
                        labelText: tr('Rótulo'),
                        border: const OutlineInputBorder(),
                      ),
                    ),
                    const SizedBox(height: 16),
                    DropdownButtonFormField<String>(
                      initialValue: '${_columnSpan}x$_rowSpan',
                      decoration: InputDecoration(
                        labelText: tr('Tamanho na grade'),
                        border: const OutlineInputBorder(),
                      ),
                      items: const [
                        DropdownMenuItem(value: '1x1', child: Text('1 × 1')),
                        DropdownMenuItem(value: '2x1', child: Text('2 × 1')),
                        DropdownMenuItem(value: '1x2', child: Text('1 × 2')),
                        DropdownMenuItem(value: '2x2', child: Text('2 × 2')),
                      ],
                      onChanged: (value) {
                        if (value == null) return;
                        final span = value.split('x');
                        setState(() {
                          _columnSpan = int.parse(span[0]);
                          _rowSpan = int.parse(span[1]);
                        });
                      },
                    ),
                    if (_canShowPositionControls) ...[
                      const SizedBox(height: 16),
                      _buildPositionSection(),
                    ],
                    const SizedBox(height: 16),
                    if (!_isMixerSlider) ...[
                      _picker(
                        tr('Ação'),
                        _tap,
                        (a) => setState(() => _tap = a),
                      ),
                      if (_tap?.type == 'hotkey') ...[
                        const SizedBox(height: 8),
                        SwitchListTile(
                          contentPadding: EdgeInsets.zero,
                          dense: true,
                          title: Text(tr('Manter pressionado enquanto segura')),
                          subtitle: Text(tr('Ideal para push-to-talk e jogos')),
                          value: _holdToPress,
                          onChanged: (v) => setState(() => _holdToPress = v),
                        ),
                        if (_holdToPress)
                          SwitchListTile(
                            contentPadding: EdgeInsets.zero,
                            dense: true,
                            title: Text(tr('Repetir tecla enquanto segura')),
                            value: _holdRepeat,
                            onChanged: (v) => setState(() => _holdRepeat = v),
                          ),
                      ],
                      const SizedBox(height: 16),
                      _buildGestures(),
                      const SizedBox(height: 12),
                      TwoStateSection(
                        value: _twoState,
                        statefulAction: _isStatefulAction,
                        actionPicker: _picker,
                        onChanged: (v) => setState(() => _twoState = v),
                      ),
                      const SizedBox(height: 12),
                    ],
                    InfoSection(
                      type: _infoType,
                      params: _infoParams,
                      savedType: widget.button.dynamicType,
                      remote: _remote,
                      onChanged: (type, params) => setState(() {
                        _infoType = type;
                        _infoParams = params;
                        if ((type == 'slider' ||
                                type == 'mixer_slider' ||
                                type == 'display_brightness_slider') &&
                            _columnSpan == 1 &&
                            _rowSpan == 1) {
                          _columnSpan = 2;
                        }
                      }),
                    ),
                    const SizedBox(height: 32),
                    ..._buildLook(),
                    const SizedBox(height: 24),
                  ],
                ),
              ),
            ),
          ),
          _buildActionBar(),
        ],
      );
    });
  }

  bool get _canShowPositionControls =>
      widget.button.id.isNotEmpty &&
      widget.onMove != null &&
      widget.gridRows != null &&
      widget.gridColumns != null &&
      widget.gridRows! > 0 &&
      widget.gridColumns! > 0;

  /// Controles de posição (linha, coluna e deslocamento direcional) acessíveis por teclado e clique.
  Widget _buildPositionSection() {
    final gridRows = widget.gridRows!;
    final gridCols = widget.gridColumns!;
    final rowSpan = _rowSpan.clamp(1, gridRows);
    final colSpan = _columnSpan.clamp(1, gridCols);
    final maxRow = math.max(0, gridRows - rowSpan);
    final maxCol = math.max(0, gridCols - colSpan);

    final rowOptions = <int>[
      for (var r = 0; r <= maxRow; r++) r,
      if (_row > maxRow) _row,
    ];
    final colOptions = <int>[
      for (var c = 0; c <= maxCol; c++) c,
      if (_column > maxCol) _column,
    ];

    final canMoveUp = _row > 0;
    final canMoveDown = _row + rowSpan < gridRows;
    final canMoveLeft = _column > 0;
    final canMoveRight = _column + colSpan < gridCols;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          tr('Posição na grade'),
          style: const TextStyle(fontWeight: FontWeight.bold),
        ),
        const SizedBox(height: 8),
        Row(
          children: [
            Expanded(
              child: DropdownButtonFormField<int>(
                key: _rowFieldKey,
                initialValue: _row,
                isExpanded: true,
                decoration: InputDecoration(
                  labelText: tr('Linha'),
                  border: const OutlineInputBorder(),
                ),
                items: [
                  for (final r in rowOptions)
                    DropdownMenuItem(value: r, child: Text('${r + 1}')),
                ],
                onChanged: (value) {
                  if (value == null) return;
                  _moveTo(value, _column);
                },
              ),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: DropdownButtonFormField<int>(
                key: _colFieldKey,
                initialValue: _column,
                isExpanded: true,
                decoration: InputDecoration(
                  labelText: tr('Coluna'),
                  border: const OutlineInputBorder(),
                ),
                items: [
                  for (final c in colOptions)
                    DropdownMenuItem(value: c, child: Text('${c + 1}')),
                ],
                onChanged: (value) {
                  if (value == null) return;
                  _moveTo(_row, value);
                },
              ),
            ),
          ],
        ),
        const SizedBox(height: 8),
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            IconButton.outlined(
              key: const ValueKey('nudge-up'),
              icon: const Icon(Icons.arrow_upward),
              tooltip: tr('Mover para cima'),
              onPressed: canMoveUp ? () => _moveTo(_row - 1, _column) : null,
            ),
            IconButton.outlined(
              key: const ValueKey('nudge-down'),
              icon: const Icon(Icons.arrow_downward),
              tooltip: tr('Mover para baixo'),
              onPressed: canMoveDown ? () => _moveTo(_row + 1, _column) : null,
            ),
            IconButton.outlined(
              key: const ValueKey('nudge-left'),
              icon: const Icon(Icons.arrow_back),
              tooltip: tr('Mover para a esquerda'),
              onPressed: canMoveLeft ? () => _moveTo(_row, _column - 1) : null,
            ),
            IconButton.outlined(
              key: const ValueKey('nudge-right'),
              icon: const Icon(Icons.arrow_forward),
              tooltip: tr('Mover para a direita'),
              onPressed: canMoveRight ? () => _moveTo(_row, _column + 1) : null,
            ),
          ],
        ),
      ],
    );
  }

  /// Toque longo e toque duplo, recolhidos quando não usados.
  Widget _buildGestures() {
    final used = _longPress != null || _doubleTap != null;
    String title(DeckAction a) => _catalog.find(a.type)?.title ?? a.type;
    return Card(
      margin: EdgeInsets.zero,
      child: ExpansionTile(
        initiallyExpanded: used,
        shape: const Border(),
        leading: const Icon(Icons.touch_app_outlined),
        title: Text(tr('Toque longo e toque duplo')),
        subtitle: Text(
          used
              ? [
                  if (_longPress != null)
                    tr('Longo: {action}', {'action': title(_longPress!)}),
                  if (_doubleTap != null)
                    tr('Duplo: {action}', {'action': title(_doubleTap!)}),
                ].join(' · ')
              : tr('Opcional'),
          style: const TextStyle(fontSize: 12),
        ),
        childrenPadding: const EdgeInsets.fromLTRB(12, 0, 12, 12),
        children: [
          Text(
            _remote
                ? tr(
                    'Com um toque longo definido, segure o botão para executá-lo. Para '
                    'editar o botão depois, use o lápis (modo de edição) na barra do deck.',
                  )
                : tr(
                    'Com um toque longo definido, segurar o botão no celular executa a '
                    'ação; o celular edita pelo modo de edição (lápis na barra do deck).',
                  ),
            style: TextStyle(
              fontSize: 12,
              color: Theme.of(context).colorScheme.onSurfaceVariant,
            ),
          ),
          const SizedBox(height: 12),
          _picker(
            tr('Toque longo'),
            _longPress,
            (a) => setState(() => _longPress = a),
          ),
          const SizedBox(height: 20),
          _picker(
            tr('Toque duplo'),
            _doubleTap,
            (a) => setState(() => _doubleTap = a),
          ),
        ],
      ),
    );
  }

  /// Ícone e cores.
  List<Widget> _buildLook() {
    const bold = TextStyle(fontWeight: FontWeight.bold);
    return [
      Row(
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        children: [
          Text(tr('Ícone'), style: bold),
          TextButton.icon(
            onPressed: _pickImage,
            icon: const Icon(Icons.upload_file),
            label: Text(tr('Imagem própria')),
          ),
        ],
      ),
      const SizedBox(height: 8),
      if (_iconBase64 != null) ...[
        ImagePreview(
          base64: _iconBase64!,
          onRemove: () => setState(() => _iconBase64 = null),
        ),
        const SizedBox(height: 8),
      ],
      IconLibraryPicker(
        selectedBuiltIn: _icon,
        selectedBase64: _iconBase64,
        onSelectBuiltIn: (name) => setState(() {
          _icon = name;
          if (name != null) _iconBase64 = null;
        }),
        onSelectBase64: _suggestIcon,
      ),
      const SizedBox(height: 24),
      Text(tr('Cor de fundo'), style: bold),
      const SizedBox(height: 8),
      ColorRow(selected: _color, onSelect: (c) => setState(() => _color = c)),
      const SizedBox(height: 8),
      HexColorField(
        color: _color,
        onChanged: (c) => setState(() => _color = c),
      ),
      const SizedBox(height: 16),
      Text(tr('Rótulo'), style: bold),
      SwitchListTile(
        contentPadding: EdgeInsets.zero,
        title: Text(tr('Ocultar rótulo')),
        value: _hideLabel,
        onChanged: (value) => setState(() => _hideLabel = value),
      ),
      if (!_hideLabel) ...[
        Text(tr('Tamanho: ${_fontSize ?? tr('automático')}')),
        LabeledSlider(
          label: tr('Tamanho do rótulo'),
          min: 8,
          max: 18,
          divisions: 10,
          value: (_fontSize ?? 12).toDouble(),
          valueLabel: '${_fontSize ?? 12}',
          semanticFormatterCallback: (val) => '${val.round()}',
          onChanged: (value) => setState(() => _fontSize = value.round()),
        ),
        TextButton(
          onPressed: () => setState(() => _fontSize = null),
          child: Text(tr('Tamanho automático')),
        ),
        DropdownButtonFormField<String>(
          initialValue: _align,
          decoration: InputDecoration(
            labelText: tr('Alinhamento horizontal'),
            border: const OutlineInputBorder(),
          ),
          items: [
            DropdownMenuItem(value: 'left', child: Text(tr('Esquerda'))),
            DropdownMenuItem(value: 'center', child: Text(tr('Centro'))),
            DropdownMenuItem(value: 'right', child: Text(tr('Direita'))),
          ],
          onChanged: (value) => setState(() => _align = value ?? 'center'),
        ),
        const SizedBox(height: 8),
        DropdownButtonFormField<String>(
          initialValue: _valign,
          decoration: InputDecoration(
            labelText: tr('Alinhamento vertical'),
            border: const OutlineInputBorder(),
          ),
          items: [
            DropdownMenuItem(value: 'top', child: Text(tr('Topo'))),
            DropdownMenuItem(value: 'center', child: Text(tr('Centro'))),
            DropdownMenuItem(value: 'bottom', child: Text(tr('Base'))),
          ],
          onChanged: (value) => setState(() => _valign = value ?? 'center'),
        ),
      ],
      const SizedBox(height: 16),
      Text(tr('Cantos e borda'), style: bold),
      const SizedBox(height: 8),
      Wrap(
        spacing: 8,
        children: [
          ChoiceChip(
            label: Text(tr('Tema')),
            selected: _radius < 0,
            onSelected: (_) => setState(() => _radius = -1),
          ),
          ChoiceChip(
            label: Text(tr('Quadrado')),
            selected: _radius == 0,
            onSelected: (_) => setState(() => _radius = 0),
          ),
          ChoiceChip(
            label: Text(tr('Arredondado')),
            selected: _radius == 16,
            onSelected: (_) => setState(() => _radius = 16),
          ),
          ChoiceChip(
            label: Text(tr('Pílula')),
            selected: _radius == 40,
            onSelected: (_) => setState(() => _radius = 40),
          ),
        ],
      ),
      Text(tr('Espessura da borda: {n}', {'n': _border.round()})),
      LabeledSlider(
        label: tr('Espessura da borda'),
        min: 0,
        max: 6,
        divisions: 6,
        value: _border,
        semanticFormatterCallback: (val) => '${val.round()} px',
        onChanged: (value) => setState(() => _border = value),
      ),
      if (_border > 0)
        HexColorField(
          color: _borderColor,
          onChanged: (c) => setState(() => _borderColor = c),
        ),
      const SizedBox(height: 8),
      DropdownButtonFormField<String>(
        initialValue: _haptic,
        decoration: InputDecoration(
          labelText: tr('Vibração ao tocar'),
          border: const OutlineInputBorder(),
        ),
        items: [
          DropdownMenuItem(value: '', child: Text(tr('Padrão do app'))),
          DropdownMenuItem(value: 'off', child: Text(tr('Desligada'))),
          DropdownMenuItem(value: 'light', child: Text(tr('Leve'))),
          DropdownMenuItem(value: 'medium', child: Text(tr('Média'))),
          DropdownMenuItem(value: 'heavy', child: Text(tr('Forte'))),
        ],
        onChanged: (value) => setState(() => _haptic = value ?? ''),
      ),
      // Cor de "ativo": ações que refletem estado e botões de dois estados.
      if (_showsActive) ...[
        const SizedBox(height: 20),
        Text(switch (_tap?.type) {
          'discord' => tr('Cor quando ativo (mutado/ensurdecido)'),
          'timer' => tr('Cor quando a contagem termina'),
          'windows' => tr('Cor quando o dispositivo é o padrão'),
          _ => tr('Cor quando ativo'),
        }, style: bold),
        const SizedBox(height: 8),
        ColorRow(
          selected: _activeColor,
          onSelect: (c) => setState(() => _activeColor = c),
        ),
        const SizedBox(height: 8),
        HexColorField(
          color: _activeColor,
          onChanged: (c) => setState(() => _activeColor = c),
        ),
        const SizedBox(height: 12),
        ActivePreview(
          color: _color,
          activeColor: _activeColor,
          icons: ActivePreview.iconsFor(_tap),
        ),
      ],
    ];
  }

  bool get _canTestAction =>
      !_isMixerSlider &&
      _tap != null &&
      !_testing &&
      !(_remote && ActionPicker.isPrivileged(_tap!));

  void _showSnack(String message) {
    if (!mounted) return;
    ScaffoldMessenger.of(
      context,
    ).showSnackBar(SnackBar(content: Text(message)));
  }

  bool _isConfirmationRequiredError(Object error) {
    if (error is! DioException) return false;
    if (error.response?.statusCode != 409) return false;
    final data = error.response?.data;
    if (data is Map) {
      final code = data['code']?.toString() ?? data['error']?.toString() ?? '';
      return code.isEmpty || code.toUpperCase().contains('CONFIRM');
    }
    return true;
  }

  Future<void> _testAction() async {
    if (!_canTestAction) return;
    if (!(_formKey.currentState?.validate() ?? true)) return;
    final action = _tap;
    if (action == null) return;

    final executor =
        widget.onTestAction ??
        (DeckAction a, {bool confirmed = false}) =>
            Injector.get<CommandClient>().executeAction(
              a,
              confirmed: confirmed,
            );

    setState(() => _testing = true);
    try {
      await executor(action, confirmed: false);
      if (!mounted) return;
      _showSnack(tr('Ação executada com sucesso.'));
    } catch (e) {
      if (!mounted) return;
      if (_isConfirmationRequiredError(e)) {
        setState(() => _testing = false);
        final confirmed = await showDialog<bool>(
          context: context,
          builder: (ctx) => AlertDialog(
            title: Text(tr('Confirmar teste da ação')),
            content: Text(
              tr(
                'Esta ação requer confirmação antes de ser executada no PC. Deseja continuar?',
              ),
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.of(ctx).pop(false),
                child: Text(tr('Cancelar')),
              ),
              FilledButton(
                onPressed: () => Navigator.of(ctx).pop(true),
                child: Text(tr('Executar')),
              ),
            ],
          ),
        );
        if (confirmed == true && mounted) {
          setState(() => _testing = true);
          try {
            await executor(action, confirmed: true);
            if (!mounted) return;
            _showSnack(tr('Ação executada com sucesso.'));
          } catch (retryError) {
            if (!mounted) return;
            _showSnack(
              tr('Falha ao testar ação: {error}', {
                'error': friendlyPcError(retryError),
              }),
            );
          }
        }
      } else {
        _showSnack(
          tr('Falha ao testar ação: {error}', {'error': friendlyPcError(e)}),
        );
      }
    } finally {
      if (mounted) setState(() => _testing = false);
    }
  }

  Widget _buildActionBar() {
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(16),
      color: Theme.of(context).cardColor,
      child: Wrap(
        alignment: WrapAlignment.end,
        crossAxisAlignment: WrapCrossAlignment.center,
        spacing: 8,
        runSpacing: 8,
        children: [
          if (widget.button.id.isNotEmpty)
            TextButton(
              onPressed: _delete,
              style: TextButton.styleFrom(
                foregroundColor: CommandColors.of(context).danger,
              ),
              child: Text(tr('Limpar botão')),
            ),
          OutlinedButton.icon(
            onPressed: _canTestAction ? _testAction : null,
            icon: _testing
                ? SizedBox(
                    width: 16,
                    height: 16,
                    child: AccessibleProgressIndicator(
                      strokeWidth: 2,
                      semanticsLabel: tr('Testando ação...'),
                    ),
                  )
                : const Icon(Icons.play_arrow, size: 18),
            label: Text(tr('Testar')),
          ),
          if (widget.onCancel != null)
            TextButton(onPressed: widget.onCancel, child: Text(tr('Cancelar'))),
          ElevatedButton(onPressed: _save, child: Text(tr('Salvar'))),
        ],
      ),
    );
  }
}
