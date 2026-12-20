using System;
using System.Collections.Generic;
using System.Diagnostics;
using System.IO;
using System.Linq;
using System.Threading.Tasks;
using Command.Models;
using Microsoft.Extensions.Logging;

namespace Command.Services
{
    public class AppCatalogService : IAppCatalogService
    {
        private readonly ILogger<AppCatalogService> _logger;
        private readonly Dictionary<string, AppCatalogItem> _allowedApps = new(StringComparer.OrdinalIgnoreCase);

        public AppCatalogService(ILogger<AppCatalogService> logger)
        {
            _logger = logger;
            RegisterDefaultAllowedApps();
        }

        private void RegisterDefaultAllowedApps()
        {
            // Portable Windows system utilities available on any clean Windows installation.
            _allowedApps["notepad"] = new AppCatalogItem
            {
                Id = "notepad",
                Name = "Bloco de Notas",
                Description = "Editor de texto do Windows",
                Icon = "edit_note",
                CanKill = true,
                Executable = "notepad.exe",
                ProcessName = "notepad"
            };

            _allowedApps["calc"] = new AppCatalogItem
            {
                Id = "calc",
                Name = "Calculadora",
                Description = "Calculadora do Windows",
                Icon = "calculate",
                CanKill = false,
                Executable = "calc.exe",
                ProcessName = "CalculatorApp"
            };

            _allowedApps["explorer"] = new AppCatalogItem
            {
                Id = "explorer",
                Name = "Explorador de Arquivos",
                Description = "Explorador de arquivos do Windows",
                Icon = "folder",
                CanKill = false,
                Executable = "explorer.exe",
                ProcessName = "explorer"
            };

            // Optional desktop apps registered only when verified to exist on disk.
            var obsidianPath = ResolveObsidianPath();
            if (obsidianPath != null)
            {
                _allowedApps["obsidian"] = new AppCatalogItem
                {
                    Id = "obsidian",
                    Name = "Obsidian",
                    Description = "Base de conhecimento e notas",
                    Icon = "description",
                    CanKill = false,
                    Executable = obsidianPath,
                    ProcessName = "Obsidian"
                };
            }

            var editorPath = ResolveCodeEditorPath();
            if (editorPath != null)
            {
                _allowedApps["vscode"] = new AppCatalogItem
                {
                    Id = "vscode",
                    Name = "VS Code",
                    Description = "Editor de código Visual Studio Code",
                    Icon = "code",
                    CanKill = false,
                    Executable = editorPath,
                    ProcessName = "Code"
                };
            }

            RegisterStoreApp("claude", "Claude", "App Claude", "launch",
                @"shell:AppsFolder\Claude_pzs8sxrjxfjjc!Claude", "Claude");
            RegisterStoreApp("codex", "Codex", "App Codex", "code",
                @"shell:AppsFolder\OpenAI.Codex_2p2nqsd0c76g0!App", "ChatGPT");

            var local = Environment.GetFolderPath(Environment.SpecialFolder.LocalApplicationData);
            RegisterExeApp("grokbot", "Grok Bot", "terminal",
                Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.ProgramFiles), @"Grok Bot\Grok Bot.exe"), "Grok Bot");
            RegisterExeApp("orca", "Orca", "code",
                Path.Combine(local, @"Programs\orca\Orca.exe"), "Orca");
            RegisterExeApp("hermes", "Hermes Agent", "launch",
                Path.Combine(local, "hermes", "hermes-agent", "apps", "desktop", "release", "win-unpacked", "Hermes.exe"), "Hermes");

            var antigravity = ResolveAntigravityPath();
            if (antigravity != null)
            {
                _allowedApps["antigravity"] = new AppCatalogItem
                {
                    Id = "antigravity",
                    Name = "Antigravity",
                    Description = "Antigravity",
                    Icon = "code",
                    CanKill = false,
                    Executable = antigravity,
                    ProcessName = "Antigravity"
                };
            }
        }

        // Só entra no catálogo se o executável existir neste PC.
        private void RegisterExeApp(string id, string name, string icon, string exePath, string processName)
        {
            if (!File.Exists(exePath)) return;
            _allowedApps[id] = new AppCatalogItem
            {
                Id = id,
                Name = name,
                Description = name,
                Icon = icon,
                CanKill = false,
                Executable = exePath,
                ProcessName = processName
            };
        }

        private void RegisterStoreApp(string id, string name, string description, string icon, string appsFolder, string processName)
        {
            _allowedApps[id] = new AppCatalogItem
            {
                Id = id,
                Name = name,
                Description = description,
                Icon = icon,
                CanKill = false,
                Executable = "explorer.exe",
                Arguments = appsFolder,
                ProcessName = processName
            };
        }

        private static string? ResolveObsidianPath()
        {
            string[] possiblePaths =
            {
                @"C:\Program Files\Obsidian\Obsidian.exe",
                Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.LocalApplicationData), @"Programs\Obsidian\Obsidian.exe")
            };

            foreach (var p in possiblePaths)
            {
                if (File.Exists(p)) return p;
            }
            return null;
        }

        private static string? ResolveAntigravityPath()
        {
            var local = Environment.GetFolderPath(Environment.SpecialFolder.LocalApplicationData);
            string[] possiblePaths =
            {
                Path.Combine(local, @"Programs\antigravity\Antigravity.exe"),
                Path.Combine(local, @"Programs\Antigravity IDE\Antigravity IDE.exe"),
            };
            foreach (var p in possiblePaths)
            {
                if (File.Exists(p)) return p;
            }
            return null;
        }

        private static string? ResolveCodeEditorPath()
        {
            var localApp = Environment.GetFolderPath(Environment.SpecialFolder.LocalApplicationData);
            string[] possiblePaths =
            {
                Path.Combine(localApp, @"Programs\Microsoft VS Code\bin\code.cmd"),
                Path.Combine(localApp, @"Programs\Microsoft VS Code\Code.exe"),
                @"C:\Program Files\Microsoft VS Code\bin\code.cmd"
            };

            foreach (var p in possiblePaths)
            {
                if (File.Exists(p)) return p;
            }
            return null;
        }

        public IReadOnlyList<AppSummaryDto> GetAllowedApps()
        {
            var list = new List<AppSummaryDto>();
            foreach (var item in _allowedApps.Values)
            {
                list.Add(BuildSummary(item));
            }
            return list;
        }

        public bool TryGetApp(string id, out AppCatalogItem item) =>
            _allowedApps.TryGetValue(id, out item!);

        public AppSummaryDto? GetAppSummary(string id)
        {
            if (_allowedApps.TryGetValue(id, out var item))
            {
                return BuildSummary(item);
            }
            return null;
        }

        private static AppSummaryDto BuildSummary(AppCatalogItem item)
        {
            bool isRunning = false;
            int? pid = null;
            DateTime? startTimeUtc = null;

            try
            {
                var processes = Process.GetProcessesByName(item.ProcessName);
                if (processes.Length > 0)
                {
                    var p = processes[0];
                    isRunning = true;
                    pid = p.Id;
                    try
                    {
                        startTimeUtc = p.StartTime.ToUniversalTime();
                    }
#pragma warning disable CA1031 // Process may exit or deny StartTime access under UAC
                    catch (Exception ex)
                    {
                        Lib.Log.Debug(ex, "AppCatalog: falha ao ler StartTime do processo {ProcessName} (PID {Pid})", item.ProcessName, pid);
                    }
#pragma warning restore CA1031
                }
            }
#pragma warning disable CA1031 // Best-effort process running status probe
            catch (Exception ex)
            {
                Lib.Log.Debug(ex, "AppCatalog: falha ao consultar processos de {ProcessName}", item.ProcessName);
            }
#pragma warning restore CA1031

            return new AppSummaryDto
            {
                Id = item.Id,
                Name = item.Name,
                Description = item.Description,
                Icon = item.Icon,
                CanKill = item.CanKill,
                IsRunning = isRunning,
                ProcessId = pid,
                StartTimeUtc = startTimeUtc
            };
        }

        public Task<AppOperationResult> LaunchAsync(string id)
        {
            if (!_allowedApps.TryGetValue(id, out var app))
            {
                return Task.FromResult(new AppOperationResult
                {
                    Success = false,
                    ErrorMessage = $"Aplicativo com ID '{id}' não está na allowlist de programas autorizados."
                });
            }

            try
            {
                _logger.LogInformation("Iniciando app autorizado '{Id}' ({Name})", app.Id, app.Name);
                var startInfo = new ProcessStartInfo
                {
                    FileName = app.Executable,
                    Arguments = app.Arguments ?? "",
                    UseShellExecute = true
                };

                var proc = Process.Start(startInfo);
                return Task.FromResult(new AppOperationResult
                {
                    Success = true,
                    ProcessId = proc?.Id
                });
            }
#pragma warning disable CA1031 // Launch fault boundary returns structured AppOperationResult
            catch (Exception ex)
            {
                _logger.LogError(ex, "Falha ao iniciar app '{Id}'", id);
                return Task.FromResult(new AppOperationResult
                {
                    Success = false,
                    ErrorMessage = $"Falha ao iniciar o aplicativo: {ex.Message}"
                });
            }
#pragma warning restore CA1031
        }

        public async Task<AppOperationResult> KillAsync(string id, int? expectedPid = null, DateTime? expectedStartTimeUtc = null)
        {
            if (!_allowedApps.TryGetValue(id, out var app))
            {
                return new AppOperationResult
                {
                    Success = false,
                    ErrorMessage = $"Aplicativo '{id}' não encontrado na allowlist."
                };
            }

            // Regra F4-03 / Segurança: Apenas apps explicitamente autorizados para encerramento
            if (!app.CanKill)
            {
                _logger.LogWarning("Tentativa de encerramento recusada para app protegido '{Id}'", id);
                return new AppOperationResult
                {
                    Success = false,
                    ErrorMessage = $"O aplicativo '{app.Name}' está protegido e não pode ser encerrado remotamente."
                };
            }

            try
            {
                var processes = Process.GetProcessesByName(app.ProcessName);
                if (processes.Length == 0)
                {
                    return new AppOperationResult
                    {
                        Success = false,
                        ErrorMessage = $"Nenhum processo '{app.ProcessName}' encontrado em execução."
                    };
                }

                // Localiza o processo específico se PID foi passado
                Process? targetProc = null;
                if (expectedPid.HasValue)
                {
                    targetProc = processes.FirstOrDefault(p => p.Id == expectedPid.Value);
                    if (targetProc == null)
                    {
                        return new AppOperationResult
                        {
                            Success = false,
                            ErrorMessage = $"A instância com PID {expectedPid.Value} não foi encontrada ou já foi encerrada."
                        };
                    }

                    // Validação de PID reuse com base no tempo de início (F4-03 / F4-05)
                    if (expectedStartTimeUtc.HasValue)
                    {
                        try
                        {
                            var procStartUtc = targetProc.StartTime.ToUniversalTime();
                            if (Math.Abs((procStartUtc - expectedStartTimeUtc.Value).TotalSeconds) > 5)
                            {
                                return new AppOperationResult
                                {
                                    Success = false,
                                    ErrorMessage = "O PID foi reutilizado por outra instância recente. Operação abortada por segurança."
                                };
                            }
                        }
#pragma warning disable CA1031 // Best-effort PID reuse check when StartTime is inaccessible
                        catch (Exception ex)
                        {
                            Lib.Log.Debug(ex, "AppCatalog: falha ao validar StartTime do PID {Pid}", expectedPid.Value);
                        }
#pragma warning restore CA1031
                    }
                }
                else
                {
                    targetProc = processes[0];
                }

                int killedPid = targetProc.Id;
                _logger.LogInformation("Encerrando processo autorizado '{Name}' (PID: {Pid})", app.ProcessName, killedPid);

                // Tentativa de fechamento gracioso
                targetProc.CloseMainWindow();

                // Aguarda até 1s
                for (int i = 0; i < 10; i++)
                {
                    if (targetProc.HasExited) break;
                    await Task.Delay(100);
                }

                if (!targetProc.HasExited)
                {
                    targetProc.Kill();
                }

                return new AppOperationResult
                {
                    Success = true,
                    ProcessId = killedPid
                };
            }
#pragma warning disable CA1031 // Kill fault boundary returns structured AppOperationResult
            catch (Exception ex)
            {
                _logger.LogError(ex, "Erro ao encerrar processo do app '{Id}'", id);
                return new AppOperationResult
                {
                    Success = false,
                    ErrorMessage = $"Falha ao encerrar processo: {ex.Message}"
                };
            }
#pragma warning restore CA1031
        }
    }
}
