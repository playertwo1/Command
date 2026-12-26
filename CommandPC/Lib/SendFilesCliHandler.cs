using System;
using System.Collections.Generic;
using System.IO;
using System.Linq;
using System.Net.Http;
using System.Net.Http.Json;
using System.Text;
using System.Text.Json;
using System.Threading;
using System.Threading.Tasks;
using System.Windows.Forms;
using Command.Auth;
using Command.Models;

namespace Command.Lib
{
    public sealed record SendFilesCliOptions(
        IReadOnlyList<string> FilePaths,
        string? DeviceId,
        Uri ServerBaseUri);

    /// <summary>
    /// Trata a invocação CLI "Command.exe --send-files <arquivo1> [arquivo2 ...]",
    /// usada pelo atalho "Enviar para" do Windows Explorer para encaminhar lotes ao servidor local.
    /// </summary>
    public static class SendFilesCliHandler
    {
        private static readonly JsonSerializerOptions JsonOptions = new()
        {
            PropertyNameCaseInsensitive = true,
            PropertyNamingPolicy = JsonNamingPolicy.CamelCase
        };

        public static bool IsSendFilesInvocation(string[] args) =>
            args is not null && args.Any(a => string.Equals(a, "--send-files", StringComparison.OrdinalIgnoreCase));

        public static SendFilesCliOptions ParseArguments(string[] args, string? aspNetCoreUrls = null)
        {
            var files = new List<string>();
            string? deviceId = null;
            Uri? explicitServer = null;

            for (int i = 0; i < args.Length; i++)
            {
                var arg = args[i];
                if (string.IsNullOrWhiteSpace(arg)) continue;

                if (string.Equals(arg, "--send-files", StringComparison.OrdinalIgnoreCase))
                {
                    continue;
                }

                if (string.Equals(arg, "--device", StringComparison.OrdinalIgnoreCase) && i + 1 < args.Length)
                {
                    deviceId = args[++i].Trim();
                    continue;
                }

                if (arg.StartsWith("--device=", StringComparison.OrdinalIgnoreCase))
                {
                    deviceId = arg["--device=".Length..].Trim();
                    continue;
                }

                if (string.Equals(arg, "--server", StringComparison.OrdinalIgnoreCase) && i + 1 < args.Length)
                {
                    if (Uri.TryCreate(args[++i].Trim(), UriKind.Absolute, out var parsed) && parsed.IsLoopback)
                    {
                        explicitServer = parsed;
                    }
                    continue;
                }

                if (arg.StartsWith("--server=", StringComparison.OrdinalIgnoreCase))
                {
                    if (Uri.TryCreate(arg["--server=".Length..].Trim(), UriKind.Absolute, out var parsed) && parsed.IsLoopback)
                    {
                        explicitServer = parsed;
                    }
                    continue;
                }

                files.Add(arg);
            }

            return new SendFilesCliOptions(
                files,
                string.IsNullOrWhiteSpace(deviceId) ? null : deviceId,
                explicitServer ?? ResolveLoopbackBaseUri(aspNetCoreUrls ?? Environment.GetEnvironmentVariable("ASPNETCORE_URLS")));
        }

        internal static Uri ResolveLoopbackBaseUri(string? aspNetCoreUrls)
        {
            if (!string.IsNullOrWhiteSpace(aspNetCoreUrls))
            {
                foreach (var entry in aspNetCoreUrls.Split(';', StringSplitOptions.RemoveEmptyEntries))
                {
                    if (Uri.TryCreate(entry.Trim(), UriKind.Absolute, out var uri) &&
                        string.Equals(uri.Scheme, Uri.UriSchemeHttp, StringComparison.OrdinalIgnoreCase) &&
                        uri.Port > 0)
                    {
                        return new Uri($"http://127.0.0.1:{uri.Port}/");
                    }
                }
            }

            return new Uri($"http://127.0.0.1:{PairingInfo.Port}/");
        }

        public static async Task<int> RunAsync(string[] args, CancellationToken cancellationToken = default)
        {
            using var httpClient = new HttpClient
            {
                Timeout = TimeSpan.FromSeconds(15)
            };

            return await RunAsync(
                args,
                httpClient,
                ApiKeyProvider.GetKey,
                (message, isError) => ShowDesktopMessage(message, isError),
                cancellationToken).ConfigureAwait(false);
        }

        internal static async Task<int> RunAsync(
            string[] args,
            HttpClient httpClient,
            Func<string> apiKeyProvider,
            Action<string, bool>? notifyUser,
            CancellationToken cancellationToken = default)
        {
            var options = ParseArguments(args);
            if (options.FilePaths.Count == 0)
            {
                var msg = L.Ui("Nenhum arquivo foi informado para envio ao celular.");
                Console.Error.WriteLine(msg);
                notifyUser?.Invoke(msg, true);
                return 1;
            }

            var apiKey = apiKeyProvider();
            if (string.IsNullOrWhiteSpace(apiKey))
            {
                var msg = L.Ui("Não foi possível ler a chave local do Command. Abra o Command e tente novamente.");
                Console.Error.WriteLine(msg);
                notifyUser?.Invoke(msg, true);
                return 1;
            }

            var endpoint = new Uri(options.ServerBaseUri, "api/transfers/push/batch");
            using var request = new HttpRequestMessage(HttpMethod.Post, endpoint)
            {
                Content = JsonContent.Create(
                    new SharePushBatchRequest(options.FilePaths, options.DeviceId),
                    options: JsonOptions)
            };
            request.Headers.Add("X-API-KEY", apiKey);

            HttpResponseMessage response;
            try
            {
                response = await httpClient.SendAsync(request, cancellationToken).ConfigureAwait(false);
            }
            catch (Exception ex) when (ex is HttpRequestException or TaskCanceledException)
            {
                var msg = L.Ui("O Command não está em execução neste PC. Inicie o Command primeiro e tente enviar novamente.");
                Console.Error.WriteLine(msg);
                notifyUser?.Invoke(msg, true);
                return 1;
            }

            using (response)
            {
                var body = await response.Content.ReadAsStringAsync(cancellationToken).ConfigureAwait(false);

                if (response.IsSuccessStatusCode)
                {
                    var result = TryDeserializeBatchResult(body);
                    var sentCount = result?.Payload?.Kind == "file_batch"
                        ? (result.Payload.Files?.Count ?? 0)
                        : (result?.Payload is not null ? 1 : 0);

                    if (result is not null && result.Errors.Count > 0)
                    {
                        var warning = BuildPartialErrorMessage(sentCount, result.Errors);
                        Console.Error.WriteLine(warning);
                        notifyUser?.Invoke(warning, false);
                    }
                    else
                    {
                        Console.WriteLine(sentCount == 1
                            ? L.Ui("1 arquivo enviado para o celular.")
                            : L.Ui("{count} arquivos enviados para o celular.", ("count", sentCount)));
                    }

                    return 0;
                }

                var errorSummary = BuildHttpErrorMessage((int)response.StatusCode, body);
                Console.Error.WriteLine(errorSummary);
                notifyUser?.Invoke(errorSummary, true);
                return 1;
            }
        }

        private static SharePushBatchResult? TryDeserializeBatchResult(string json)
        {
            if (string.IsNullOrWhiteSpace(json)) return null;
            try
            {
                return JsonSerializer.Deserialize<SharePushBatchResult>(json, JsonOptions);
            }
            catch (JsonException)
            {
                return null;
            }
        }

        private static string BuildPartialErrorMessage(int sentCount, IReadOnlyList<SharePushBatchItemError> errors)
        {
            var sb = new StringBuilder();
            if (sentCount == 1)
            {
                sb.AppendLine(L.Ui("1 arquivo enviado para o celular, mas {failed} item(ns) não pôde(puderam) ser enviado(s):",
                    ("failed", errors.Count)));
            }
            else
            {
                sb.AppendLine(L.Ui("{sent} arquivos enviados para o celular, mas {failed} item(ns) não pôde(puderam) ser enviado(s):",
                    ("sent", sentCount), ("failed", errors.Count)));
            }

            AppendErrorItems(sb, errors);
            return sb.ToString().TrimEnd();
        }

        private static string BuildHttpErrorMessage(int statusCode, string body)
        {
            if (!string.IsNullOrWhiteSpace(body))
            {
                try
                {
                    using var doc = JsonDocument.Parse(body);
                    var root = doc.RootElement;
                    string? message = root.TryGetProperty("message", out var msgEl) ? msgEl.GetString() : null;
                    var errors = new List<SharePushBatchItemError>();
                    if (root.TryGetProperty("errors", out var errEl) && errEl.ValueKind == JsonValueKind.Array)
                    {
                        foreach (var item in errEl.EnumerateArray())
                        {
                            errors.Add(new SharePushBatchItemError
                            {
                                FilePath = item.TryGetProperty("filePath", out var fp) ? fp.GetString() ?? string.Empty : string.Empty,
                                ErrorCode = item.TryGetProperty("errorCode", out var ec) ? ec.GetString() ?? string.Empty : string.Empty,
                                ErrorMessage = item.TryGetProperty("errorMessage", out var em) ? em.GetString() ?? string.Empty : string.Empty,
                            });
                        }
                    }

                    var sb = new StringBuilder();
                    sb.AppendLine(string.IsNullOrWhiteSpace(message)
                        ? L.Ui("Não foi possível enviar os arquivos (HTTP {status}).", ("status", statusCode))
                        : message);

                    if (errors.Count > 0)
                    {
                        AppendErrorItems(sb, errors);
                    }

                    return sb.ToString().TrimEnd();
                }
                catch (JsonException) { }
            }

            return L.Ui("Não foi possível enviar os arquivos para o celular (HTTP {status}).", ("status", statusCode));
        }

        private static void AppendErrorItems(StringBuilder sb, IReadOnlyList<SharePushBatchItemError> errors)
        {
            const int maxDisplayed = 5;
            for (int i = 0; i < Math.Min(errors.Count, maxDisplayed); i++)
            {
                var err = errors[i];
                var name = string.IsNullOrWhiteSpace(err.FilePath)
                    ? "(item)"
                    : Path.GetFileName(err.FilePath.TrimEnd(Path.DirectorySeparatorChar, Path.AltDirectorySeparatorChar));
                if (string.IsNullOrWhiteSpace(name)) name = err.FilePath;
                sb.AppendLine($"• {name}: {err.ErrorMessage}");
            }

            if (errors.Count > maxDisplayed)
            {
                sb.AppendLine(L.Ui("… e mais {more} item(ns).", ("more", errors.Count - maxDisplayed)));
            }
        }

        private static void ShowDesktopMessage(string message, bool isError)
        {
            try
            {
                if (!Environment.UserInteractive) return;
                MessageBox.Show(
                    message,
                    "Command",
                    MessageBoxButtons.OK,
                    isError ? MessageBoxIcon.Warning : MessageBoxIcon.Information);
            }
#pragma warning disable CA1031 // Best-effort CLI desktop feedback dialog
            catch (Exception ex)
            {
                Log.Debug(ex, "SendFilesCliHandler: falha ao exibir diálogo de feedback");
            }
#pragma warning restore CA1031
        }
    }
}
