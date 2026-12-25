using System;
using System.Collections.Generic;
using System.Diagnostics;
using System.IO;
using System.Security.Cryptography;
using System.Text;
using System.Threading;
using System.Threading.Tasks;
using Command.Lib;
using Command.Services;
using Microsoft.Extensions.Logging;

namespace Command.Actions.Providers
{
    /// <summary>
    /// Executa scripts locais ou inline (.ps1, .py, .bat, .cmd) sob opt-in explícito do host,
    /// com timeout configurável (padrão 30s, máximo 300s), captura limitada de stdout/stderr UTF-8
    /// e registro obrigatório em trilha de auditoria de segurança.
    /// </summary>
    public sealed class ScriptProvider : IActionProvider
    {
        public const int DefaultTimeoutSeconds = 30;
        public const int MaxTimeoutSeconds = 300;
        public const int MaxOutputChars = 16384;

        private static readonly HashSet<string> AllowedExtensions = new(StringComparer.OrdinalIgnoreCase)
        {
            ".ps1", ".py", ".bat", ".cmd",
        };

        private readonly ISecurityPolicyService _securityPolicy;
        private readonly ILogger<ScriptProvider> _logger;
        private readonly string _inlineScriptsRoot;

        public ScriptProvider(
            ISecurityPolicyService securityPolicy,
            ILogger<ScriptProvider> logger,
            string? inlineScriptsRoot = null)
        {
            _securityPolicy = securityPolicy;
            _logger = logger;
            _inlineScriptsRoot = inlineScriptsRoot ?? Path.Combine(AppPaths.LocalDir, "scripts");
        }

        public string Type => "script";

        public ActionSchema Describe() => new()
        {
            Type = Type,
            Title = "Executar script",
            Icon = "code",
            Category = "Sistema",
            Description = "Executa um script (.ps1, .py, .bat, .cmd) no PC quando permitido na bandeja do Windows.",
            Fields = new()
            {
                new ActionField
                {
                    Key = "mode",
                    Label = "Modo",
                    Kind = "select",
                    Default = "file",
                    Options = new()
                    {
                        new("file", "Arquivo local"),
                        new("inline", "Script inline"),
                    },
                },
                new ActionField
                {
                    Key = "language",
                    Label = "Linguagem (inline)",
                    Kind = "select",
                    Default = "ps1",
                    Options = new()
                    {
                        new("ps1", "PowerShell (.ps1)"),
                        new("py", "Python (.py)"),
                        new("bat", "Batch (.bat)"),
                        new("cmd", "CMD (.cmd)"),
                    },
                },
                new ActionField { Key = "path", Label = "Caminho do script", Kind = "text", Hint = "C:\\Scripts\\backup.ps1" },
                new ActionField { Key = "inline", Label = "Código inline", Kind = "text" },
                new ActionField { Key = "args", Label = "Argumentos", Kind = "text", Hint = "--verbose \"meu arquivo\"" },
                new ActionField { Key = "timeoutSec", Label = "Tempo limite (s)", Kind = "number", Default = "30", Min = 1, Max = MaxTimeoutSeconds },
            },
        };

        public async Task ExecuteAsync(ActionContext context)
        {
            if (!_securityPolicy.ScriptsEnabled)
            {
                _securityPolicy.RecordAudit(context.ButtonId ?? "local", "script", allowed: false, "SCRIPTS_DISABLED");
                context.ReportFailure(ActionExecutionResult.Fail(
                    "SCRIPTS_DISABLED",
                    L.T("A execução de scripts está desativada neste PC. Clique com o botão direito no Command na bandeja do Windows e ative \"Permitir execução de scripts\".")));
                return;
            }

            var mode = context.Get("mode", "file").Trim().ToLowerInvariant();
            var rawArgs = context.Get("args");
            var timeoutSec = Math.Clamp(context.Int("timeoutSec", DefaultTimeoutSeconds), 1, MaxTimeoutSeconds);

            string scriptPath;
            string extension;

            if (mode == "inline" || (string.IsNullOrWhiteSpace(context.Get("path")) && !string.IsNullOrWhiteSpace(context.Get("inline"))))
            {
                var content = context.Get("inline");
                if (string.IsNullOrWhiteSpace(content))
                {
                    throw new ArgumentException(L.T("Conteúdo do script inline é obrigatório."));
                }

                extension = NormalizeExtension(context.Get("language", "ps1"));
                if (!AllowedExtensions.Contains(extension))
                {
                    throw new ArgumentException(L.T("Extensão de script não suportada."));
                }

                scriptPath = MaterializeInlineScript(content, extension, _inlineScriptsRoot);
            }
            else
            {
                scriptPath = context.Get("path").Trim();
                if (string.IsNullOrWhiteSpace(scriptPath))
                {
                    throw new ArgumentException(L.T("Caminho do script é obrigatório."));
                }

                extension = Path.GetExtension(scriptPath);
                if (!AllowedExtensions.Contains(extension))
                {
                    throw new ArgumentException(L.T("Extensão de script não suportada. Use .ps1, .py, .bat ou .cmd."));
                }

                if (!File.Exists(scriptPath))
                {
                    throw new ArgumentException(L.T("Arquivo de script não encontrado."));
                }
            }

            var splitArgs = SplitArguments(rawArgs);
            var startInfo = BuildProcessStartInfo(scriptPath, extension, splitArgs);

            _securityPolicy.RecordAudit(context.ButtonId ?? "local", "script", allowed: true, $"EXEC:{Path.GetFileName(scriptPath)}");
            _logger.LogInformation("ScriptProvider: executing {File} (timeout={TimeoutSec}s)", Path.GetFileName(scriptPath), timeoutSec);

            using var process = new Process { StartInfo = startInfo };
            if (!process.Start())
            {
                context.ReportFailure(ActionExecutionResult.Fail(
                    ActionExecutionResult.ExecutionFailedCode,
                    L.T("Não foi possível iniciar o processo do script.")));
                return;
            }

            using var cts = new CancellationTokenSource(TimeSpan.FromSeconds(timeoutSec));
            var stdoutTask = ReadBoundedAsync(process.StandardOutput, MaxOutputChars, cts.Token);
            var stderrTask = ReadBoundedAsync(process.StandardError, MaxOutputChars, cts.Token);

            try
            {
                await process.WaitForExitAsync(cts.Token);
            }
            catch (OperationCanceledException)
            {
                try { process.Kill(entireProcessTree: true); }
#pragma warning disable CA1031 // Best-effort process tree termination on timeout
                catch (Exception) { }
#pragma warning restore CA1031
                _securityPolicy.RecordAudit(context.ButtonId ?? "local", "script", allowed: false, $"TIMEOUT:{timeoutSec}s");
                context.ReportFailure(ActionExecutionResult.Fail(
                    "SCRIPT_TIMEOUT",
                    L.T("O script excedeu o tempo limite de {seconds}s e foi encerrado.", ("seconds", timeoutSec))));
                return;
            }

            var stdout = await SafeAwaitOutputAsync(stdoutTask);
            var stderr = await SafeAwaitOutputAsync(stderrTask);

            if (process.ExitCode != 0)
            {
                var detail = !string.IsNullOrWhiteSpace(stderr) ? stderr.Trim() : stdout.Trim();
                if (detail.Length > 240) detail = detail[..240] + "…";
                _logger.LogWarning("ScriptProvider: exited with code {ExitCode}", process.ExitCode);
                context.ReportFailure(ActionExecutionResult.Fail(
                    "SCRIPT_FAILED",
                    string.IsNullOrWhiteSpace(detail)
                        ? L.T("Script encerrou com código {code}.", ("code", process.ExitCode))
                        : L.T("Script encerrou com código {code}: {detail}", ("code", process.ExitCode), ("detail", detail))));
            }
        }

        internal static string NormalizeExtension(string raw)
        {
            var cleaned = (raw ?? "ps1").Trim().ToLowerInvariant();
            return cleaned.StartsWith('.') ? cleaned : "." + cleaned;
        }

        internal static string MaterializeInlineScript(string content, string extension, string scriptsRoot)
        {
            Directory.CreateDirectory(scriptsRoot);
            var hash = Convert.ToHexString(SHA256.HashData(Encoding.UTF8.GetBytes(content))).ToLowerInvariant();
            var fullPath = Path.Combine(scriptsRoot, hash + extension);
            if (!File.Exists(fullPath))
            {
                File.WriteAllText(fullPath, content, new UTF8Encoding(encoderShouldEmitUTF8Identifier: false));
            }
            return fullPath;
        }

        internal static List<string> SplitArguments(string? rawArgs)
        {
            var result = new List<string>();
            if (string.IsNullOrWhiteSpace(rawArgs)) return result;

            var current = new StringBuilder();
            char? quote = null;

            for (int i = 0; i < rawArgs.Length; i++)
            {
                char ch = rawArgs[i];
                if (quote.HasValue)
                {
                    if (ch == '\\' && i + 1 < rawArgs.Length && rawArgs[i + 1] == quote.Value)
                    {
                        current.Append(quote.Value);
                        i++;
                    }
                    else if (ch == quote.Value)
                    {
                        quote = null;
                    }
                    else
                    {
                        current.Append(ch);
                    }
                }
                else
                {
                    if (ch == '"' || ch == '\'')
                    {
                        quote = ch;
                    }
                    else if (char.IsWhiteSpace(ch))
                    {
                        if (current.Length > 0)
                        {
                            result.Add(current.ToString());
                            current.Clear();
                        }
                    }
                    else
                    {
                        current.Append(ch);
                    }
                }
            }

            if (current.Length > 0)
            {
                result.Add(current.ToString());
            }

            return result;
        }

        internal static ProcessStartInfo BuildProcessStartInfo(string scriptPath, string extension, IReadOnlyList<string> args)
        {
            var psi = new ProcessStartInfo
            {
                UseShellExecute = false,
                CreateNoWindow = true,
                RedirectStandardOutput = true,
                RedirectStandardError = true,
                StandardOutputEncoding = Encoding.UTF8,
                StandardErrorEncoding = Encoding.UTF8,
                WorkingDirectory = Path.GetDirectoryName(scriptPath) ?? Environment.CurrentDirectory,
            };

            switch (extension.ToLowerInvariant())
            {
                case ".ps1":
                    psi.FileName = "powershell.exe";
                    psi.ArgumentList.Add("-NoProfile");
                    psi.ArgumentList.Add("-NonInteractive");
                    psi.ArgumentList.Add("-ExecutionPolicy");
                    psi.ArgumentList.Add("Bypass");
                    psi.ArgumentList.Add("-File");
                    psi.ArgumentList.Add(scriptPath);
                    foreach (var a in args) psi.ArgumentList.Add(a);
                    break;
                case ".py":
                    psi.FileName = "python";
                    psi.ArgumentList.Add(scriptPath);
                    foreach (var a in args) psi.ArgumentList.Add(a);
                    break;
                case ".bat":
                case ".cmd":
                    psi.FileName = "cmd.exe";
                    psi.ArgumentList.Add("/c");
                    psi.ArgumentList.Add(scriptPath);
                    foreach (var a in args) psi.ArgumentList.Add(a);
                    break;
                default:
                    throw new ArgumentException($"Unsupported script extension: {extension}");
            }

            return psi;
        }

        private static async Task<string> ReadBoundedAsync(StreamReader reader, int maxChars, CancellationToken ct)
        {
            var sb = new StringBuilder();
            var buffer = new char[1024];
            while (!ct.IsCancellationRequested)
            {
                int read = await reader.ReadAsync(buffer.AsMemory(0, buffer.Length), ct);
                if (read <= 0) break;
                int remaining = maxChars - sb.Length;
                if (remaining > 0)
                {
                    sb.Append(buffer, 0, Math.Min(read, remaining));
                }
            }
            return sb.ToString();
        }

        private static async Task<string> SafeAwaitOutputAsync(Task<string> task)
        {
            try { return await task; }
            catch (OperationCanceledException) { return string.Empty; }
            catch (IOException) { return string.Empty; }
        }
    }
}
