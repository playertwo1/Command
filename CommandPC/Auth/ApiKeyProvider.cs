using Command.Lib;
using System;
using System.IO;
using System.Security.Cryptography;

namespace Command.Auth
{
    /// <summary>
    /// Carrega (ou gera na primeira vez) a chave de API forte usada para autenticar o app.
    /// Persistida em %LocalAppData%\Command\apikey — fora do código e do repositório.
    /// Substitui a antiga chave fixa "changeme". Cifrada com DPAPI (ver <see cref="SecretFile"/>).
    /// </summary>
    public static class ApiKeyProvider
    {
        private static readonly object _lock = new();
        private static string? _cached;

        private static string KeyFilePath
        {
            get
            {
                return Path.Combine(AppPaths.LocalDir, "apikey");
            }
        }

        /// <summary>Chave atual (gera e persiste na primeira chamada).</summary>
        public static string GetKey()
        {
            if (_cached != null) return _cached;
            lock (_lock)
            {
                if (_cached != null) return _cached;
                try
                {
                    var path = KeyFilePath;
                    if (File.Exists(path))
                    {
                        var existing = SecretFile.ReadAllText(path).Trim();
                        if (!string.IsNullOrWhiteSpace(existing))
                            return _cached = existing;
                    }
                    var generated = Generate();
                    SecretFile.WriteAllText(path, generated);
                    return _cached = generated;
                }
#pragma warning disable CA1031 // Fallback to ephemeral in-memory API key if persistence fails
                catch (Exception ex)
                {
                    // Se não der pra persistir, mantém uma chave só em memória (sessão atual).
                    Log.Warning(ex, "ApiKeyProvider: falha ao ler/persistir chave da API; usando chave em memoria");
                    return _cached ??= Generate();
                }
#pragma warning restore CA1031
            }
        }

        private static string Generate()
        {
            // 192 bits, base64url (sem +/=) para caber tranquilo em URL/QR.
            return Convert.ToBase64String(RandomNumberGenerator.GetBytes(24))
                .Replace("+", "-").Replace("/", "_").Replace("=", "");
        }
    }
}
