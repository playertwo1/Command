using System.Threading.Tasks;
using Command.Services;

namespace Command.Actions.Providers
{
    /// <summary>
    /// Ação de variável personalizada: define, soma, subtrai, alterna ou restaura uma
    /// variável armazenada no <see cref="VariableService"/>.
    /// </summary>
    public class VariableProvider : IStatefulActionProvider
    {
        private readonly VariableService _variables;

        public VariableProvider(VariableService variables) => _variables = variables;

        public string Type => "variable";

        public string StateEvent => VariableService.Event;

        public object GetState() => _variables.GetState();

        public ActionSchema Describe() => new()
        {
            Type = Type,
            Title = "Variável",
            Icon = "code",
            Category = "Utilidades",
            Stateful = false,
            Description = "Altera o valor de uma variável personalizada (texto, número ou booleano) exibida em rótulos e condições.",
            Fields =
            {
                ActionField.Dynamic(
                    "name",
                    "Variável",
                    "/api/variables/options",
                    help: "Nome da variável personalizada (letras, números, _ e .).",
                    allowCustom: true),
                ActionField.Select(
                    "operation",
                    "Operação",
                    ("set", "Definir valor"),
                    ("increment", "Somar"),
                    ("decrement", "Subtrair"),
                    ("toggle", "Alternar (verdadeiro/falso)"),
                    ("reset", "Restaurar valor inicial")),
                ActionField.Text(
                    "value",
                    "Valor",
                    hint: "Ex.: Ao vivo, 10, true")
                    .When("operation", "set"),
                ActionField.Number(
                    "step",
                    "Passo",
                    1,
                    min: 0.0001,
                    max: 1000000)
                    .When("operation", "increment", "decrement"),
            },
        };

        public Task ExecuteAsync(ActionContext c)
        {
            var name = c.Get("name");
            var operation = c.Operation("set");
            var value = c.Get("value");
            var step = c.Number("step", 1);

            _variables.ApplyOperation(name, operation, value, step);
            return Task.CompletedTask;
        }
    }
}
