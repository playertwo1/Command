using System;
using System.IO;
using System.Runtime.CompilerServices;
using Command.Lib;
using Xunit;

[assembly: CollectionBehavior(DisableTestParallelization = true)]

namespace Command.Tests
{
    /// <summary>
    /// Roda antes de qualquer teste: aponta as pastas de dados do servidor para um
    /// diretorio temporario. Sem isso, os testes de integracao sobem o servidor real e leem
    /// (e migram) a chave, os segredos e os perfis de quem esta desenvolvendo.
    /// </summary>
    internal static class TestEnvironment
    {
        [ModuleInitializer]
        internal static void IsolateDataDir()
        {
            var dir = Path.Combine(Path.GetTempPath(), "command-tests-" + Guid.NewGuid().ToString("N"));
            Environment.SetEnvironmentVariable(AppPaths.DataDirEnvVar, dir);

            // O servidor de teste não abre portas UDP (descoberta e mDNS em todas as interfaces).
            // Cada cópia do repositório gera um testhost.exe num caminho novo, e o Firewall do
            // Windows pedia permissão de novo a cada vez. As variáveis valem mais que o appsettings.json.
            Environment.SetEnvironmentVariable("EnableDiscovery", "false");
            Environment.SetEnvironmentVariable("EnableMdns", "false");
        }
    }
}
