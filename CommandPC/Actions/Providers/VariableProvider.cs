using System;
using System.Threading.Tasks;
using Command.Models;
using Command.Services;

namespace Command.Actions.Providers
{
    /// <summary>
    /// Ação com estado para manipular variáveis do deck (`set`, `increment`, `toggle`).
    /// Publica `ReceiveVariablesUpdate` sempre que o valor muda para atualizar rótulos `{{ vars.name }}`.
    /// </summary>
    public sealed class VariableProvider : IStatefulActionProvider
    {
        private readonly VariableService _variables;

        public VariableProvider(VariableService variables)
        {
            _variables = variables;
        }

        public string Type => "variable";
        public string StateEvent => VariableService.Event;
        public object GetState() => _variables.GetStatePayload();

        public ActionSchema Describe() => new()
        {
            Type = Type,
            Title = "Variável do deck",
            Icon = "tune",
            Category = "Utilidades",
            Stateful = true,
            Description = "Define, incrementa ou alterna uma variável persistente usada em rótulos {{ vars.nome }} e condições.",
            Fields =
            {
                ActionField.Text("name", "Nome da variável", hint: "ex.: modo_live"),
                ActionField.Select("operation", "Operação",
                    ("set", "Definir valor"),
                    ("increment", "Incrementar número"),
                    ("toggle", "Alternar booleano")),
                ActionField.Select("type", "Tipo",
                    (VariableService.TypeString, "Texto (string)"),
                    (VariableService.TypeNumber, "Número (number)"),
                    (VariableService.TypeBool, "Booleano (bool)"))
                    .When("operation", "set"),
                ActionField.Text("value", "Valor", hint: "ex.: 1, true ou Ao vivo")
                    .When("operation", "set"),
                ActionField.Number("delta", "Incremento", 1, min: -1000000, max: 1000000)
                    .When("operation", "increment"),
            },
        };

        public Task ExecuteAsync(ActionContext c)
        {
            var name = c.Get("name").Trim();
            if (!VariableService.IsValidName(name))
            {
                c.ReportFailure(ActionExecutionResult.Fail(
                    ActionExecutionResult.InvalidParametersCode,
                    "Nome da variável inválido ou ausente."));
                return Task.CompletedTask;
            }

            var operation = c.Operation("set");
            try
            {
                switch (operation)
                {
                    case "set":
                        _variables.Set(name, c.Get("type", VariableService.TypeString), c.Get("value"));
                        break;
                    case "increment":
                        _variables.Increment(name, c.Number("delta", 1));
                        break;
                    case "toggle":
                        _variables.Toggle(name);
                        break;
                    default:
                        c.ReportFailure(ActionExecutionResult.Fail(
                            ActionExecutionResult.InvalidParametersCode,
                            $"Operação de variável desconhecida: '{operation}'."));
                        break;
                }
            }
            catch (Exception ex) when (ex is ArgumentException or InvalidOperationException)
            {
                c.ReportFailure(ActionExecutionResult.Fail(
                    ActionExecutionResult.InvalidParametersCode,
                    ex.Message));
            }

            return Task.CompletedTask;
        }
    }
}
