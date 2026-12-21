using System;
using System.Collections.Generic;
using System.Threading.Tasks;
using Command.Lib.Input;
using Command.Services;

namespace Command.Actions.Providers
{
    /// <summary>Abre um programa, arquivo ou URL. Privilegiada: so nasce no configurador.</summary>
    public class LaunchAppProvider : IActionProvider
    {
        private readonly IAppActivator _activator;

        public LaunchAppProvider(IAppActivator activator) => _activator = activator;

        public string Type => "launch_app";
        public IReadOnlyCollection<string> Aliases => new[] { "launchapp" };

        public ActionSchema Describe() => new()
        {
            Type = Type,
            Title = "Abrir programa",
            Icon = "launch",
            Category = "Sistema",
            Description = "Abre um programa, arquivo ou endereço no PC.",
            Fields =
            {
                ActionField.Text("path", "Caminho", @"C:\Windows\System32\notepad.exe",
                    "Também aceita um arquivo ou uma URL.", required: true),
                ActionField.Text("arguments", "Argumentos (opcional)"),
            },
        };

        public Task ExecuteAsync(ActionContext c)
        {
            var path = c.Get("path");
            if (path.Length > 0) _activator.LaunchApp(path, c.Get("arguments"));
            return Task.CompletedTask;
        }
    }

    /// <summary>Traz uma janela para a frente pelo titulo. Privilegiada.</summary>
    public class ActivateWindowProvider : IActionProvider
    {
        private readonly IAppActivator _activator;

        public ActivateWindowProvider(IAppActivator activator) => _activator = activator;

        public string Type => "activatewindow";

        public ActionSchema Describe() => new()
        {
            Type = Type,
            Title = "Ativar janela",
            Icon = "web_asset",
            Category = "Sistema",
            Fields = { ActionField.Text("windowName", "Título exato da janela", required: true) },
        };

        public Task ExecuteAsync(ActionContext c)
        {
            _activator.ActivateWindow(c.Get("windowName"));
            return Task.CompletedTask;
        }
    }

    /// <summary>Atalho de teclado via SendInput. Privilegiada.</summary>
    public class HotkeyProvider : IActionProvider
    {
        private readonly IAppActivator _activator;

        public HotkeyProvider(IAppActivator activator) => _activator = activator;

        public string Type => "hotkey";

        public ActionSchema Describe() => new()
        {
            Type = Type,
            Title = "Atalho de teclado",
            Icon = "keyboard",
            Category = "Sistema",
            Editor = "hotkey",
            Fields =
            {
                ActionField.Text("keys", "Teclas", "^C", "^ = Ctrl, + = Shift, % = Alt, # = Win, {ENTER}, {F5}…", required: true),
            },
        };

        public Task ExecuteAsync(ActionContext c)
        {
            var keys = c.Get("keys");
            if (keys.Length == 0) return Task.CompletedTask;
            // Ctrl+C vindo do celular vira ^c. Atalho antigo do configurador segue na sintaxe SendKeys.
            if (KeyAllowlist.TryNormalizeAndValidate(keys, out var sequence, out _))
                _activator.SendKeys(sequence);
            else
                _activator.SendKeys(keys);
            return Task.CompletedTask;
        }
    }

    /// <summary>Digita texto arbitrario via SendInput/Unicode na janela em foco. Privilegiada.</summary>
    public class TypeTextProvider : IActionProvider
    {
        public const int MaxTextLength = 500;

        private readonly IRemoteInputInjector _injector;

        public TypeTextProvider(IRemoteInputInjector injector) =>
            _injector = injector ?? throw new ArgumentNullException(nameof(injector));

        public string Type => "type_text";

        public ActionSchema Describe() => new()
        {
            Type = Type,
            Title = "Digitar texto",
            Icon = "keyboard",
            Category = "Sistema",
            Description = "Digita um texto ou comando na janela em foco.",
            Fields =
            {
                ActionField.Multiline(
                    "text",
                    "Texto",
                    "Olá!\nTudo bem?",
                    "Máximo de 500 caracteres. Quebras de linha viram Enter.",
                    required: true,
                    maxLength: MaxTextLength),
                ActionField.Toggle(
                    "pressEnter",
                    "Pressionar Enter ao final",
                    def: false,
                    help: "Envia a tecla Enter depois de digitar o texto."),
            },
        };

        public static bool TryValidate(string? text, out string? error)
        {
            if (string.IsNullOrEmpty(text))
            {
                error = "Texto obrigatório.";
                return false;
            }
            if (text.Length > MaxTextLength)
            {
                error = $"O texto excede o limite de {MaxTextLength} caracteres.";
                return false;
            }
            error = null;
            return true;
        }

        public Task ExecuteAsync(ActionContext context)
        {
            var text = context.Get("text");
            if (!TryValidate(text, out var error))
                throw new ArgumentException(error);

            var pressEnter = string.Equals(context.Get("pressEnter"), "true", StringComparison.OrdinalIgnoreCase);
            return Task.Run(() =>
            {
                _injector.SendText(text);
                if (pressEnter)
                    _injector.SendKey("{ENTER}");
            });
        }
    }

    /// <summary>Abre um id da allowlist. Sem caminho livre, entao o celular pode criar o botao.</summary>
    public class CatalogAppProvider : IActionProvider
    {
        private readonly IAppCatalogService _catalog;
        private readonly IInstalledAppDiscoveryService _installed;
        private readonly IInstalledAppLauncher _launcher;

        public CatalogAppProvider(IAppCatalogService catalog, IInstalledAppDiscoveryService installed, IInstalledAppLauncher launcher)
        { _catalog = catalog; _installed = installed; _launcher = launcher; }

        public string Type => "catalog_app";

        public ActionSchema Describe() => new()
        {
            Type = Type,
            Title = "Abrir app",
            Icon = "launch",
            Category = "Sistema",
            Description = "Abre um aplicativo da lista autorizada.",
            Fields = { ActionField.Dynamic("appId", "Aplicativo", "/api/apps") },
        };

        public Task ExecuteAsync(ActionContext c)
        {
            var id = c.Get("appId");
            if (InstalledAppIds.TryParse(id, out var installedId))
            {
                var app = _installed.Find(installedId);
                if (app != null && InstalledAppLaunchPolicy.IsAllowed(app.Target, app.Arguments)) _launcher.Launch(app);
                return Task.CompletedTask;
            }
            return id.Length == 0 ? Task.CompletedTask : _catalog.LaunchAsync(id);
        }
    }

    /// <summary>
    /// Acoes que so o app executa (navegar entre perfis). Ficam no schema para aparecerem no
    /// seletor de tipo; se chegarem ao servidor, nao ha o que fazer.
    /// </summary>
    public class ClientOnlyProvider : IActionProvider
    {
        private readonly ActionSchema _schema;

        public ClientOnlyProvider(ActionSchema schema) => _schema = schema;

        public string Type => _schema.Type;
        public ActionSchema Describe() => _schema;
        public Task ExecuteAsync(ActionContext c) => Task.CompletedTask;

        public static IEnumerable<IActionProvider> All() => new IActionProvider[]
        {
            new ClientOnlyProvider(new ActionSchema
            {
                Type = "open_profile", Title = "Abrir perfil", Icon = "folder", Category = "Navegação",
                Description = "Abre outro perfil como uma pasta.", Editor = "open_profile",
            }),
            new ClientOnlyProvider(new ActionSchema
            {
                Type = "back", Title = "Voltar", Icon = "arrow_back", Category = "Navegação",
                Description = "Volta ao perfil anterior.",
            }),
        };
    }
}
