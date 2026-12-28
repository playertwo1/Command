using System;
using System.Collections.Generic;

namespace Command.Models
{
    public class DeckProfile
    {
        public string Id { get; set; } = System.Guid.NewGuid().ToString();
        public string Name { get; set; } = "New Profile";
        public string? Revision { get; set; }
        public int Rows { get; set; } = 3;
        public int Columns { get; set; } = 4;

        /// Quando verdadeiro, o celular usa Rows (2–6) e Columns (2–8) em vez da grade automática.
        public bool UseCustomGrid { get; set; }

        /// <summary>Cor sólida ou início do gradiente do painel.</summary>
        public string? BackgroundColor { get; set; }

        /// <summary>Segunda cor do gradiente. Vazio = cor sólida.</summary>
        public string? BackgroundColorEnd { get; set; }

        /// <summary>Imagem de fundo em base64 (PNG, JPG ou GIF).</summary>
        public string? BackgroundImageBase64 { get; set; }

        /// <summary>Espaço entre botões, em px lógicos. 4–24.</summary>
        public int Gap { get; set; } = 8;

        /// <summary>Margem da grade na tela, em px lógicos.</summary>
        public int Margin { get; set; }

        public bool IsDefault { get; set; } = false;

        /// <summary>Quando verdadeiro, o perfil atua como pasta e não aparece na navegação principal.</summary>
        public bool IsFolder { get; set; } = false;

        public List<DeckButton> Buttons { get; set; } = new List<DeckButton>();

        /// <summary>
        /// Páginas de botões do perfil. Quando ausente ou vazia, é migrada automaticamente
        /// a partir de <see cref="Buttons"/> para a Página 1.
        /// </summary>
        public List<DeckPage>? Pages { get; set; }

        /// <summary>
        /// Processos (sem .exe) que trazem este perfil para a frente quando a janela deles
        /// ganha o foco no PC. Vazio = sem troca automatica.
        /// </summary>
        public List<string>? AutoSwitchApps { get; set; }

        /// <summary>
        /// Garante que <see cref="Pages"/> contenha ao menos uma página e mantém
        /// <see cref="Buttons"/> sincronizado com a primeira página para compatibilidade.
        /// </summary>
        public void EnsurePagesNormalized()
        {
            if (Pages == null || Pages.Count == 0)
            {
                Buttons ??= new List<DeckButton>();
                Pages = new List<DeckPage>
                {
                    new DeckPage
                    {
                        Id = "page-1",
                        Name = "Page 1",
                        Buttons = Buttons,
                    },
                };
                return;
            }

            var seenIds = new HashSet<string>(StringComparer.Ordinal);
            for (int i = 0; i < Pages.Count; i++)
            {
                var page = Pages[i] ?? new DeckPage();
                if (string.IsNullOrWhiteSpace(page.Id) || !seenIds.Add(page.Id))
                    page.Id = $"page-{i + 1}";
                if (string.IsNullOrWhiteSpace(page.Name))
                    page.Name = $"Page {i + 1}";
                page.Buttons ??= new List<DeckButton>();
                Pages[i] = page;
            }

            // Keep flat Buttons synced with page 0 for legacy consumers.
            Buttons = Pages[0].Buttons;
        }

        /// <summary>Itera todos os botões de todas as páginas do perfil.</summary>
        public IEnumerable<DeckButton> AllButtons()
        {
            if (Pages != null && Pages.Count > 0)
            {
                foreach (var page in Pages)
                {
                    if (page?.Buttons == null) continue;
                    foreach (var btn in page.Buttons)
                    {
                        if (btn != null) yield return btn;
                    }
                }
                yield break;
            }

            if (Buttons == null) yield break;
            foreach (var btn in Buttons)
            {
                if (btn != null) yield return btn;
            }
        }
    }

    public class DeckPage
    {
        public string Id { get; set; } = "page-1";
        public string Name { get; set; } = "Page 1";
        public List<DeckButton> Buttons { get; set; } = new List<DeckButton>();
    }

    public class DeckButton
    {
        public string Id { get; set; } = System.Guid.NewGuid().ToString();
        public int Row { get; set; }
        public int Column { get; set; }
        public string? Label { get; set; }
        public string? IconBase64 { get; set; }
        public string? IconName { get; set; } // Material icon name
        public string? BackgroundColor { get; set; }
        public string? ActiveColor { get; set; } // Cor quando o botão está "ativo" (toggle: mute/discord ligado)
        public string? DynamicType { get; set; }
        public DeckAction? Action { get; set; }

        /// <summary>Acao do toque longo. Sem ela, o toque longo abre o editor no celular.</summary>
        public DeckAction? LongPressAction { get; set; }

        /// <summary>Acao do toque duplo. Com ela, o toque simples espera um instante para diferenciar.</summary>
        public DeckAction? DoubleTapAction { get; set; }

        /// <summary>Quando verdadeiro (em botões hotkey), mantém a tecla pressionada enquanto o dedo estiver no botão.</summary>
        public bool HoldToPress { get; set; }

        /// <summary>Quando verdadeiro junto com HoldToPress, repete a tecla conforme a taxa do Windows.</summary>
        public bool HoldRepeat { get; set; } = true;

        // ---- Dois estados ----

        /// <summary>
        /// Alterna entre desligado e ligado a cada toque, com o estado guardado no PC. Serve
        /// para acoes sem estado proprio (um atalho que liga/desliga algo num jogo, p.ex.).
        /// </summary>
        public bool Toggle { get; set; }

        /// <summary>Com Toggle: acao do toque quando o botao esta ligado. Null = a mesma do toque.</summary>
        public DeckAction? ActiveAction { get; set; }

        /// <summary>Rotulo e icone quando o botao esta ativo (pelo Toggle ou pelo estado da acao).</summary>
        public string? ActiveLabel { get; set; }
        public string? ActiveIconName { get; set; }
        public string? ActiveIconBase64 { get; set; }

        /// <summary>Tamanho do rótulo, 8–18. Nulo = automático.</summary>
        public int? LabelFontSize { get; set; }
        public string? LabelAlign { get; set; }
        public string? LabelVAlign { get; set; }
        public bool HideLabel { get; set; }
        public int? CornerRadius { get; set; }
        public int? BorderWidth { get; set; }
        public string? BorderColor { get; set; }
        /// <summary>off, light, medium ou heavy. Nulo = ajuste do app.</summary>
        public string? Haptic { get; set; }

        /// <summary>Parametros do botao de informacao (cidade do clima, comando, URL...).</summary>
        public Dictionary<string, string>? DynamicParameters { get; set; }

        private int _columnSpan = 1;

        /// <summary>Quantidade de colunas ocupadas pela célula visual (limitada a 1–4).</summary>
        public int ColumnSpan { get => _columnSpan; set => _columnSpan = Math.Clamp(value, 1, 4); }

        private int _rowSpan = 1;

        /// <summary>Quantidade de linhas ocupadas pela célula visual (limitada a 1–4).</summary>
        public int RowSpan { get => _rowSpan; set => _rowSpan = Math.Clamp(value, 1, 4); }

        /// <summary>Acao de um gesto: "tap" (padrao), "longPress", "doubleTap" ou "active" (Toggle ligado).</summary>
        public DeckAction? ActionFor(string? gesture) => (gesture ?? "").ToLowerInvariant() switch
        {
            "longpress" => LongPressAction,
            "doubletap" => DoubleTapAction,
            "active" => ActiveAction,
            _ => Action,
        };

        public static readonly string[] Gestures = { "tap", "longPress", "doubleTap" };

        /// <summary>Todas as acoes guardadas no botao (gestos e a do estado ligado).</summary>
        public static readonly string[] ActionSlots = { "tap", "longPress", "doubleTap", "active" };
    }

    public sealed record DeckTransfer(
        string Operation, string SourceProfileId, string ButtonId, string SourceRevision,
        string TargetProfileId, string TargetRevision, int Row, int Column,
        string? SourcePageId = null, string? TargetPageId = null);

    public sealed class ReorderProfilesRequest
    {
        public List<string>? ProfileIds { get; set; }
    }

    public class DeckAction
    {
        public string Type { get; set; } = "none"; // launchApp, media, mixer, hotkey, etc
        public Dictionary<string, string> Parameters { get; set; } = new Dictionary<string, string>();
    }

    /// <summary>Condição de estado opcional avaliada antes de executar um passo de multi-ação.</summary>
    public class StepCondition
    {
        public string? Type { get; set; }
        public string? Target { get; set; }
        public string? Value { get; set; }
        public bool Negate { get; set; }
    }

    /// <summary>Um passo de multi-ação: parameters["steps"] guarda uma lista destes em JSON.</summary>
    public class MultiStep
    {
        public string? Type { get; set; }
        public Dictionary<string, string>? Parameters { get; set; }
        public int DelayMs { get; set; }
        public bool ContinueOnError { get; set; } = false;
        public StepCondition? If { get; set; }
    }

    /// <summary>
    /// Grade física do deck. Definida pelo celular (quantos botões cabem inteiros na tela)
    /// e enviada ao PC; o configurador web usa estes valores (não há seletor manual).
    /// É global (todos os perfis compartilham a mesma grade).
    /// </summary>
    public class DeviceLayout
    {
        public int Rows { get; set; } = 3;
        public int Columns { get; set; } = 5;
    }
}
