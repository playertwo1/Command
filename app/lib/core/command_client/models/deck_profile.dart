import 'package:json_annotation/json_annotation.dart';
import 'deck_button.dart';

part 'deck_profile.g.dart';

@JsonSerializable()
class DeckPage {
  @JsonKey(name: 'id')
  final String id;

  @JsonKey(name: 'name')
  final String name;

  @JsonKey(name: 'buttons', defaultValue: <DeckButton>[])
  final List<DeckButton> buttons;

  const DeckPage({
    required this.id,
    this.name = 'Page 1',
    this.buttons = const [],
  });

  DeckPage copyWith({String? id, String? name, List<DeckButton>? buttons}) =>
      DeckPage(
        id: id ?? this.id,
        name: name ?? this.name,
        buttons: buttons ?? this.buttons,
      );

  factory DeckPage.fromJson(Map<String, dynamic> json) =>
      _$DeckPageFromJson(json);

  Map<String, dynamic> toJson() => _$DeckPageToJson(this);
}

@JsonSerializable()
class DeckProfile {
  @JsonKey(name: 'id')
  final String id;

  final String? revision;

  @JsonKey(name: 'name')
  final String name;

  @JsonKey(name: 'rows')
  final int rows;

  @JsonKey(name: 'columns')
  final int columns;

  /// Grade escolhida pelo usuário. Falso mantém o encaixe automático na tela.
  @JsonKey(name: 'useCustomGrid', defaultValue: false)
  final bool useCustomGrid;

  @JsonKey(name: 'backgroundColor')
  final String? backgroundColor;

  @JsonKey(name: 'backgroundColorEnd')
  final String? backgroundColorEnd;

  @JsonKey(name: 'backgroundImageBase64')
  final String? backgroundImageBase64;

  @JsonKey(name: 'gap', defaultValue: 8)
  final int gap;

  @JsonKey(name: 'margin', defaultValue: 0)
  final int margin;

  @JsonKey(name: 'isDefault')
  final bool isDefault;

  /// Quando verdadeiro, o perfil funciona como pasta e não entra nas páginas principais.
  @JsonKey(name: 'isFolder', defaultValue: false)
  final bool isFolder;

  @JsonKey(name: 'buttons')
  final List<DeckButton> buttons;

  /// Páginas de botões deste perfil. Quando ausente ou vazia, usa [buttons] como Página 1.
  @JsonKey(name: 'pages')
  final List<DeckPage>? pages;

  /// Processos (sem .exe) que trazem este perfil para a frente quando ganham o foco no PC.
  @JsonKey(name: 'autoSwitchApps')
  final List<String>? autoSwitchApps;

  DeckProfile({
    required this.id,
    this.revision,
    this.name = 'New Profile',
    this.rows = 3,
    this.columns = 4,
    this.useCustomGrid = false,
    this.backgroundColor,
    this.backgroundColorEnd,
    this.backgroundImageBase64,
    int gap = 8,
    int margin = 0,
    this.isDefault = false,
    this.isFolder = false,
    this.buttons = const [],
    this.pages,
    this.autoSwitchApps,
  }) : gap = gap.clamp(4, 24).toInt(),
       margin = margin.clamp(0, 32).toInt();

  /// Páginas efetivas do perfil (migra [buttons] para Página 1 quando [pages] é nulo/vazio).
  List<DeckPage> get effectivePages {
    final p = pages;
    if (p != null && p.isNotEmpty) return p;
    return [DeckPage(id: 'page-1', name: 'Page 1', buttons: buttons)];
  }

  /// Todos os botões de todas as páginas do perfil.
  List<DeckButton> get allButtons {
    final p = pages;
    if (p == null || p.isEmpty) return buttons;
    return [for (final page in p) ...page.buttons];
  }

  /// Retorna uma cópia do perfil com a lista de páginas atualizada (sincronizando [buttons] com a Página 1).
  DeckProfile withPages(List<DeckPage> nextPages) {
    final normalized = nextPages.isEmpty
        ? [const DeckPage(id: 'page-1', name: 'Page 1')]
        : nextPages;
    return copyWith(pages: normalized, buttons: normalized.first.buttons);
  }

  /// Cópia com campos trocados, preservando os demais.
  DeckProfile copyWith({
    String? name,
    int? rows,
    int? columns,
    bool? useCustomGrid,
    String? backgroundColor,
    String? backgroundColorEnd,
    String? backgroundImageBase64,
    int? gap,
    int? margin,
    bool clearBackgroundImage = false,
    bool? isFolder,
    List<DeckButton>? buttons,
    List<DeckPage>? pages,
    List<String>? autoSwitchApps,
  }) => DeckProfile(
    id: id,
    revision: revision,
    name: name ?? this.name,
    rows: rows ?? this.rows,
    columns: columns ?? this.columns,
    useCustomGrid: useCustomGrid ?? this.useCustomGrid,
    backgroundColor: backgroundColor ?? this.backgroundColor,
    backgroundColorEnd: backgroundColorEnd ?? this.backgroundColorEnd,
    backgroundImageBase64: clearBackgroundImage
        ? null
        : backgroundImageBase64 ?? this.backgroundImageBase64,
    gap: gap ?? this.gap,
    margin: margin ?? this.margin,
    isDefault: isDefault,
    isFolder: isFolder ?? this.isFolder,
    buttons: buttons ?? this.buttons,
    pages: pages ?? this.pages,
    autoSwitchApps: autoSwitchApps ?? this.autoSwitchApps,
  );

  factory DeckProfile.fromJson(Map<String, dynamic> json) =>
      _$DeckProfileFromJson(json);

  Map<String, dynamic> toJson() => _$DeckProfileToJson(this);
}
