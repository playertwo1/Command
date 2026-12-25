using System.Text.RegularExpressions;

namespace Command.Models
{
    public static class VariableTypes
    {
        public const string String = "string";
        public const string Number = "number";
        public const string Bool = "bool";

        public static bool IsValid(string? type) =>
            type is String or Number or Bool;
    }

    public static class VariableLimits
    {
        public const int MaxNameLength = 64;
        public const int MaxValueLength = 512;
        public const int MaxVariables = 200;

        public static readonly Regex NamePattern = new(@"^[A-Za-z0-9_.]{1,64}$", RegexOptions.Compiled);
    }

    /// <summary>
    /// Variável personalizada tipada persistida em variables.json e sincronizada com clientes via SignalR.
    /// </summary>
    public class UserVariable
    {
        public string Name { get; set; } = string.Empty;
        public string Type { get; set; } = VariableTypes.String;
        public string Value { get; set; } = string.Empty;
        public string InitialValue { get; set; } = string.Empty;

        public UserVariable Clone() => new()
        {
            Name = Name,
            Type = Type,
            Value = Value,
            InitialValue = InitialValue,
        };
    }

    public class UpsertVariableRequest
    {
        public string? Name { get; set; }
        public string Type { get; set; } = VariableTypes.String;
        public string? Value { get; set; }
        public string? InitialValue { get; set; }
    }
}
