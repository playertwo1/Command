using System.Reflection;
using System.Diagnostics;
using System.IO;
using Command.Lib;
using Microsoft.AspNetCore.Builder;
using Microsoft.AspNetCore.Hosting;
using Microsoft.Extensions.DependencyInjection;
using Microsoft.Extensions.Hosting;
using Microsoft.Extensions.Logging;
using Microsoft.Extensions.Configuration;
using Microsoft.Extensions.Configuration.Json;
using NLog.Extensions.Logging;
using Microsoft.OpenApi.Models;

namespace Command
{
    public class Program
    {
        public static frmPrincipal? FrmPrincipal { get; private set; }
        public static IServiceProvider? HostServices { get; private set; }

        /// <summary>Primeira execucao depois de instalar pelo Command-Setup.exe.</summary>
        public static bool FirstRunAfterInstall { get; private set; }

        public static readonly AppUpdater Updater = new();

        [STAThread]
        public static void Main(string[] args)
        {
            // Precisa ser a primeira coisa: o instalador/atualizador do Velopack chama o
            // proprio exe com argumentos de hook e espera que ele saia logo. Fora de uma
            // copia instalada (zip, dotnet run) nao faz nada.
            Velopack.VelopackApp.Build()
                .OnFirstRun(_ => FirstRunAfterInstall = true)
                .OnBeforeUninstallFastCallback(_ => frmPrincipal.RemoveAutoStartIfOurs())
                .Run();

            frmPrincipal.MigrateAutoStartToCommandExe();

            Lib.Log.DropOversizedLegacyLog();

            // Bind em todas as interfaces — senão o celular na mesma rede recebe "connection
            // refused" (Kestrel sozinho escuta só em localhost). Em dev o launchSettings já
            // define ASPNETCORE_URLS, mas o .exe publicado não lê launchSettings, então
            // garantimos aqui. O usuário ainda pode sobrescrever via variável de ambiente.
            if (string.IsNullOrEmpty(Environment.GetEnvironmentVariable("ASPNETCORE_URLS")))
            {
                Environment.SetEnvironmentVariable("ASPNETCORE_URLS",
                    $"http://0.0.0.0:{Lib.PairingInfo.Port};https://0.0.0.0:{Lib.PairingInfo.ControlPort};https://127.0.0.1:{Lib.PairingInfo.UsbBridgePort}");
            }
            else
            {
                var urls = Environment.GetEnvironmentVariable("ASPNETCORE_URLS")!;
                var parsedUrls = urls.Split(';', StringSplitOptions.RemoveEmptyEntries)
                    .Select(v => Uri.TryCreate(v, UriKind.Absolute, out var uri) ? uri : null)
                    .Where(u => u != null)
                    .ToList();
                var hasControlHttps = parsedUrls.Any(uri =>
                    uri!.Scheme.Equals("https", StringComparison.OrdinalIgnoreCase) &&
                    uri.Port == Lib.PairingInfo.ControlPort);
                if (!hasControlHttps)
                    urls = $"{urls.TrimEnd(';')};https://0.0.0.0:{Lib.PairingInfo.ControlPort}";
                var hasUsbHttps = parsedUrls.Any(uri =>
                    uri!.Scheme.Equals("https", StringComparison.OrdinalIgnoreCase) &&
                    uri.Port == Lib.PairingInfo.UsbBridgePort);
                if (!hasUsbHttps)
                    urls = $"{urls.TrimEnd(';')};https://127.0.0.1:{Lib.PairingInfo.UsbBridgePort}";
                Environment.SetEnvironmentVariable("ASPNETCORE_URLS", urls);
            }

            // Modo headless: sem janela/bandeja, roda apenas o servidor web.
            // Útil para autostart silencioso, execução sem desktop ou depuração.
            // Ctrl+C encerra graciosamente via ConsoleLifetime do host.
            // Diagnóstico/headless de pareamento: imprime a URI e salva o QR em PNG, depois sai.
            if (args.Contains("--print-pairing"))
            {
                var uri = Lib.PairingInfo.BuildUri();
                Console.WriteLine(uri);
                var pngPath = Path.Combine(Path.GetTempPath(), "command-pair.png");
                File.WriteAllBytes(pngPath, Lib.PairingInfo.BuildQrPng(uri));
                Console.WriteLine("QR_PNG=" + pngPath);
                return;
            }

            if (args.Contains("--send-files"))
            {
                RunSendFilesCli(args);
                return;
            }

            if (args.Contains("--check-migration"))
            {
                RunCheckMigration();
                return;
            }

            if (args.Contains("--migrate-legacy"))
            {
                bool confirm = args.Contains("--confirm");
                RunMigrateLegacy(confirm);
                return;
            }

            if (args.Contains("--headless") || args.Contains("--no-tray"))
            {
                RunWebAppAsync(args, CancellationToken.None).GetAwaiter().GetResult();
                return;
            }

            // Cancellation token to coordinate shutdown between WinForms and the web server
            var cts = new CancellationTokenSource();

            // Inicializa e roda o servidor web em paralelo, observando o token
            var webTask = RunWebAppAsync(args, cts.Token);

            // App de bandeja: a janela fica invisível e toda a interação é pelo ícone na bandeja.
            Application.EnableVisualStyles();
            Application.SetCompatibleTextRenderingDefault(false);

            FrmPrincipal = new frmPrincipal();

            Application.Run(FrmPrincipal);

            // Solicita encerramento gracioso do servidor web e discovery
            try
            {
                cts.Cancel();
            }
            catch (ObjectDisposedException) { }

            // Garante que o servidor finalize junto
            webTask.Wait();
        }

        /// <summary>
        /// True se a origem (header Origin de uma requisição de navegador) é o próprio PC
        /// (loopback) ou um IP de LAN privada — de onde o configurador web legítimo roda.
        /// Hostnames públicos (ex.: evil.com) retornam false, barrando CORS de sites externos.
        /// </summary>
        private static bool IsLocalOrLanOrigin(string origin)
        {
            if (string.IsNullOrEmpty(origin)) return false;
            if (!Uri.TryCreate(origin, UriKind.Absolute, out var uri)) return false;
            if (uri.IsLoopback) return true;
            if (!System.Net.IPAddress.TryParse(uri.Host, out var ip)) return false; // hostname público → barra
            var b = ip.GetAddressBytes();
            if (ip.AddressFamily == System.Net.Sockets.AddressFamily.InterNetwork && b.Length == 4)
            {
                return b[0] == 10                                   // 10.0.0.0/8
                    || (b[0] == 172 && b[1] >= 16 && b[1] <= 31)    // 172.16.0.0/12
                    || (b[0] == 192 && b[1] == 168)                 // 192.168.0.0/16
                    || (b[0] == 169 && b[1] == 254)                 // 169.254.0.0/16 (link-local)
                    || b[0] == 127;                                 // 127.0.0.0/8
            }
            if (ip.AddressFamily == System.Net.Sockets.AddressFamily.InterNetworkV6)
                return ip.IsIPv6LinkLocal || ip.IsIPv6SiteLocal
                    || (b.Length == 16 && (b[0] & 0xFE) == 0xFC);   // fc00::/7 (ULA)
            return false;
        }

        internal static async Task<Microsoft.AspNetCore.Http.IResult?> AuthorizeDiagnosticsAccessAsync(
            Microsoft.AspNetCore.Http.HttpContext ctx)
        {
            var isAuthenticated = ctx.User?.Identity?.IsAuthenticated == true;
            if (!isAuthenticated)
            {
                var pairedAuth = await Microsoft.AspNetCore.Authentication.AuthenticationHttpContextExtensions
                    .AuthenticateAsync(ctx, "PairedDevice");
                isAuthenticated = pairedAuth.Succeeded;
            }

            if (!isAuthenticated)
            {
                if (Command.Services.ActionPolicy.IsUsbBridgeRequest(ctx))
                    return Microsoft.AspNetCore.Http.Results.StatusCode(403);

                var ip = ctx.Connection.RemoteIpAddress;
                if (ip == null || !System.Net.IPAddress.IsLoopback(ip))
                    return Microsoft.AspNetCore.Http.Results.StatusCode(401);

                var secFetchSite = ctx.Request.Headers["Sec-Fetch-Site"].ToString();
                if (!string.IsNullOrEmpty(secFetchSite) &&
                    secFetchSite != "same-origin" && secFetchSite != "none")
                    return Microsoft.AspNetCore.Http.Results.StatusCode(403);
                var origin = ctx.Request.Headers["Origin"].ToString();
                if (!string.IsNullOrEmpty(origin) && !IsLocalOrLanOrigin(origin))
                    return Microsoft.AspNetCore.Http.Results.StatusCode(403);
            }

            return null;
        }

        public static IHostBuilder CreateHostBuilder(string[] args)
        {
            // Em dev (dotnet run a partir de Command/) o wwwroot fonte está no diretório
            // atual; no .exe publicado, ao lado do executável. Preferir o diretório atual
            // evita servir uma cópia velha de bin/ (que o build cria ao copiar o wwwroot).
            var cwd = Directory.GetCurrentDirectory();
            var contentRoot = File.Exists(Path.Combine(cwd, "wwwroot", "index.html"))
                ? cwd
                : AppContext.BaseDirectory;
            return Host.CreateDefaultBuilder(args)
                .UseContentRoot(contentRoot)
                .ConfigureLogging(logging =>
                {
                    logging.ClearProviders();
                    logging.AddConsole();
                    try
                    {
                        logging.AddNLog();
                    }
#pragma warning disable CA1031 // Bootstrap logging fallback: host must still start if NLog provider fails to initialize
                    catch { }
#pragma warning restore CA1031
                })
                .ConfigureWebHostDefaults(webBuilder =>
                {
                    webBuilder.UseContentRoot(contentRoot)
                              .UseWebRoot(Path.Combine(contentRoot, "wwwroot"));
                    webBuilder.ConfigureKestrel(options => options.ConfigureHttpsDefaults(https =>
                        https.ServerCertificate = Lib.BridgeCertificateProvider.GetCertificate()));
                    webBuilder.ConfigureServices(services =>
                    {
                        // Variáveis de app/versão
                        services.AddControllers()
                                .AddJsonOptions(options =>
                                {
                                    options.JsonSerializerOptions.PropertyNamingPolicy = System.Text.Json.JsonNamingPolicy.CamelCase;
                                    options.JsonSerializerOptions.PropertyNameCaseInsensitive = true;
                                });

                        // Authentication: API Key
                        services.AddAuthentication("ApiKey")
                                .AddScheme<Microsoft.AspNetCore.Authentication.AuthenticationSchemeOptions, Command.Auth.ApiKeyAuthenticationHandler>("ApiKey", null)
                                .AddScheme<Microsoft.AspNetCore.Authentication.AuthenticationSchemeOptions, Command.Auth.PairedDeviceAuthenticationHandler>("PairedDevice", null);
                        services.AddSingleton(Command.Auth.ControlPairingTicketStore.Shared);
                        services.AddSingleton(Command.Auth.PairedDeviceCredentialStore.Shared);
                        services.AddAuthorization(Command.Auth.AuthPolicies.Configure);

                        services.AddSingleton<Command.Audio.IAudioDeviceEnumerator, Command.Audio.NAudioDeviceEnumerator>();
                        services.AddSingleton<Command.Services.MixerService>();
                        services.AddSingleton<Command.Services.IServerLogDiagnosticsService, Command.Services.ServerLogDiagnosticsService>();
                        services.AddSingleton<Command.Services.INetworkDiagnosticsService, Command.Services.NetworkDiagnosticsService>();
                        // Cliente HTTP p/ integrações externas (ex.: busca de sons no MyInstants).
                        services.AddHttpClient();

                        // Conditional Discovery registration (respects env/config)
                        try
                        {
                            var cfg = new Microsoft.Extensions.Configuration.ConfigurationBuilder()
                                        .AddJsonFile("appsettings.json", optional: true)
                                        .AddEnvironmentVariables()
                                        .Build();
                            var enableDiscovery = cfg["EnableDiscovery"];
                            if (!string.IsNullOrEmpty(enableDiscovery) && enableDiscovery.ToLowerInvariant() == "true")
                            {
                                services.AddHostedService<Command.Lib.DiscoveryServer>();
                                Console.WriteLine("[Discovery] Serviço registrado.");
                            }
                            else
                            {
                                Console.WriteLine("[Discovery] Serviço desativado (config).");
                            }

                            var enableMdns = cfg["EnableMdns"];
                            if (string.IsNullOrEmpty(enableMdns) || enableMdns.ToLowerInvariant() != "false")
                            {
                                services.AddHostedService<Command.Lib.Mdns.MdnsDiscoveryServer>();
                                Console.WriteLine("[mDNS] Serviço registrado.");
                            }
                            else
                            {
                                Console.WriteLine("[mDNS] Serviço desativado (config).");
                            }
                        }
#pragma warning disable CA1031 // Best-effort config read during discovery bootstrap
                        catch (Exception ex)
                        {
                            Console.WriteLine($"[Discovery] Erro lendo config: {ex.Message}");
                        }
#pragma warning restore CA1031

                        services.AddSwaggerGen(c =>
                        {
                            string appName = Assembly.GetExecutingAssembly().GetName().Name!;
                            string version = "v" + Assembly.GetExecutingAssembly().GetName().Version!.ToString().Replace(".", "").Replace("0", "");
                            c.SwaggerDoc("v1", new OpenApiInfo { Title = appName, Version = version });
                        });
                        services.AddCors(options =>
                        {
                            options.AddPolicy(name: "_myAllowSpecificOrigins", policy =>
                            {
                                // SEGURANÇA: não refletir qualquer origem. Só o próprio host
                                // (loopback) e IPs de LAN privada — que é de onde o configurador
                                // web legítimo roda. Sites públicos (evil.com) são barrados, o que
                                // impede um site que a vítima visite de ler respostas da API.
                                // Sem AllowCredentials: a auth é por header X-API-KEY, não cookie.
                                policy.SetIsOriginAllowed(IsLocalOrLanOrigin)
                                      .AllowAnyHeader()
                                      .AllowAnyMethod();
                            });
                        });

                        // Servicos do Command, por area (ver ServiceRegistration.cs).
                        if (System.OperatingSystem.IsWindows())
                        {
                            services.AddDeckCore()
                                    .AddActionProviders()
                                    .AddIntegrations();
                        }

                        services.AddSignalR();
                    });

                    webBuilder.Configure(app =>
                    {
                        var env = app.ApplicationServices.GetRequiredService<IHostEnvironment>();
                        string appName = Assembly.GetExecutingAssembly().GetName().Name!;
                        string version = "v" + Assembly.GetExecutingAssembly().GetName().Version!.ToString().Replace(".", "").Replace("0", "");

                        if (env.IsDevelopment())
                        {
                            app.UseDeveloperExceptionPage();
                            app.UseSwagger();
                            app.UseSwaggerUI(c => c.SwaggerEndpoint("/swagger/v1/swagger.json", $"{appName} {version}"));
                        }

                        // Idioma da resposta (Accept-Language) para L.T.
                        app.UseLanguage();

                        // Enable static files for Web Editor
                        app.UseDefaultFiles();
                        app.UseStaticFiles();

                        app.UseRouting();
                        app.UseCors("_myAllowSpecificOrigins"); // CORS em qualquer ambiente (web client)
                        app.UseWebSockets();
                        app.UseAuthentication();
                        // SEGURANÇA (Ponte USB porta 4789): tráfego via `adb reverse` chega em 127.0.0.1,
                        // mas origina-se de um dispositivo externo. Exige autenticação PairedDevice-only
                        // e bloqueia explicitamente /api/pairing/local-key e privilégios locais.
                        app.Use(async (ctx, next) =>
                        {
                            if (Command.Services.ActionPolicy.IsUsbBridgeRequest(ctx))
                            {
                                var path = ctx.Request.Path.Value ?? string.Empty;
                                if (path.StartsWith("/api/pairing/local-key", StringComparison.OrdinalIgnoreCase))
                                {
                                    ctx.Response.StatusCode = 403;
                                    return;
                                }

                                var isPing = path.Equals("/api/ping", StringComparison.OrdinalIgnoreCase) ||
                                             path.Equals("/api/v1/ping", StringComparison.OrdinalIgnoreCase);
                                if (!isPing)
                                {
                                    var pairedAuth = await Microsoft.AspNetCore.Authentication.AuthenticationHttpContextExtensions
                                        .AuthenticateAsync(ctx, "PairedDevice");
                                    if (!pairedAuth.Succeeded || pairedAuth.Principal?.FindFirst("device_id") == null)
                                    {
                                        ctx.Response.StatusCode = 401;
                                        return;
                                    }
                                    ctx.User = pairedAuth.Principal;
                                }
                            }
                            await next();
                        });
                        app.UseAuthorization();
                        app.UseEndpoints(endpoints =>
                        {
                            // Endpoint leve de conectividade e latência/ping (Command v0.2 - S8)
                            endpoints.MapGet("/api/ping", () =>
                                Microsoft.AspNetCore.Http.Results.Ok(new
                                {
                                    ok = true,
                                    name = Environment.MachineName,
                                    hostName = Environment.MachineName,
                                    serverTimeUtc = DateTime.UtcNow,
                                    status = "ok",
                                }))
                                .AllowAnonymous();
                            endpoints.MapGet("/api/v1/ping", () =>
                                Microsoft.AspNetCore.Http.Results.Ok(new
                                {
                                    ok = true,
                                    name = Environment.MachineName,
                                    hostName = Environment.MachineName,
                                    serverTimeUtc = DateTime.UtcNow,
                                    status = "ok",
                                }))
                                .AllowAnonymous();

                            // Entrega a API key APENAS para quem acessa via loopback (o próprio PC).
                            // Deixa o configurador web (servido pelo PC) autenticar sem QR.
                            endpoints.MapGet("/api/pairing/local-key", (Microsoft.AspNetCore.Http.HttpContext ctx) =>
                            {
                                if (Command.Services.ActionPolicy.IsUsbBridgeRequest(ctx))
                                    return Microsoft.AspNetCore.Http.Results.StatusCode(403);

                                var ip = ctx.Connection.RemoteIpAddress;
                                if (ip == null || !System.Net.IPAddress.IsLoopback(ip))
                                    return Microsoft.AspNetCore.Http.Results.StatusCode(403);

                                // SEGURANÇA: bloqueia leitura por site cross-site (o navegador da
                                // vítima faz fetch a partir de 127.0.0.1, mas o browser marca a
                                // requisição). Sec-Fetch-Site é um header proibido — JS não forja.
                                // Fetch de outro site vem "cross-site"; o configurador servido aqui
                                // vem "same-origin"/"none". Sem esse gate, qualquer site leria a chave.
                                var secFetchSite = ctx.Request.Headers["Sec-Fetch-Site"].ToString();
                                if (!string.IsNullOrEmpty(secFetchSite) &&
                                    secFetchSite != "same-origin" && secFetchSite != "none")
                                    return Microsoft.AspNetCore.Http.Results.StatusCode(403);
                                var origin = ctx.Request.Headers["Origin"].ToString();
                                if (!string.IsNullOrEmpty(origin) && !IsLocalOrLanOrigin(origin))
                                    return Microsoft.AspNetCore.Http.Results.StatusCode(403);

                                return Microsoft.AspNetCore.Http.Results.Ok(new { key = Command.Auth.ApiKeyProvider.GetKey() });
                            }).AllowAnonymous();

                            // Diagnóstico de rede somente leitura: acessível via loopback ou cliente LAN autenticado.
                            endpoints.MapGet("/api/v1/diagnostics/network", async (
                                Microsoft.AspNetCore.Http.HttpContext ctx,
                                Command.Services.INetworkDiagnosticsService diagnostics,
                                CancellationToken ct) =>
                            {
                                var authError = await AuthorizeDiagnosticsAccessAsync(ctx);
                                if (authError != null) return authError;

                                var report = await diagnostics.RunAsync(ct);
                                return Microsoft.AspNetCore.Http.Results.Ok(report);
                            }).AllowAnonymous();

                            // Tail de logs do servidor com redação por padrão: mesma guarda de auth/loopback do diagnóstico de rede.
                            endpoints.MapGet("/api/v1/diagnostics/logs", async (
                                Microsoft.AspNetCore.Http.HttpContext ctx,
                                Command.Services.IServerLogDiagnosticsService logDiagnostics,
                                int? limit,
                                string? minLevel,
                                bool? sanitize,
                                CancellationToken ct) =>
                            {
                                var authError = await AuthorizeDiagnosticsAccessAsync(ctx);
                                if (authError != null) return authError;

                                var effectiveLimit = limit ?? Command.Services.ServerLogDiagnosticsService.DefaultLimit;
                                var effectiveSanitize = sanitize ?? true;
                                var response = await Task.Run(
                                    () => logDiagnostics.GetRecentLogs(
                                        limit: effectiveLimit,
                                        minLevel: minLevel,
                                        sanitize: effectiveSanitize),
                                    ct);
                                return Microsoft.AspNetCore.Http.Results.Ok(response);
                            }).AllowAnonymous();

                            // Telemetria de hardware (Command)
                            endpoints.MapGet("/api/metrics", (Command.Services.SystemMonitorService monitor) =>
                                Microsoft.AspNetCore.Http.Results.Ok(monitor.GetMetricsSnapshot()));
                            endpoints.MapGet("/api/v1/metrics", (Command.Services.SystemMonitorService monitor) =>
                                Microsoft.AspNetCore.Http.Results.Ok(monitor.GetMetricsSnapshot()));

                            // Serviços do Windows sob allowlist (Command v0.2 - S3)
                            endpoints.MapGet("/api/services", (Command.Services.IWindowsServiceMonitor svc, string? names) =>
                            {
                                var filter = !string.IsNullOrWhiteSpace(names) ? names.Split(',', StringSplitOptions.TrimEntries | StringSplitOptions.RemoveEmptyEntries) : null;
                                return Microsoft.AspNetCore.Http.Results.Ok(svc.GetServicesStatus(filter));
                            });
                            endpoints.MapGet("/api/v1/services", (Command.Services.IWindowsServiceMonitor svc, string? names) =>
                            {
                                var filter = !string.IsNullOrWhiteSpace(names) ? names.Split(',', StringSplitOptions.TrimEntries | StringSplitOptions.RemoveEmptyEntries) : null;
                                return Microsoft.AspNetCore.Http.Results.Ok(svc.GetServicesStatus(filter));
                            });

                            // Top processos por CPU e RAM (Command v0.2 - S3)
                            endpoints.MapGet("/api/processes/top", (Command.Services.ITopProcessesService procs, int? count) =>
                                Microsoft.AspNetCore.Http.Results.Ok(procs.GetTopProcesses(count ?? 5)));
                            endpoints.MapGet("/api/v1/processes/top", (Command.Services.ITopProcessesService procs, int? count) =>
                                Microsoft.AspNetCore.Http.Results.Ok(procs.GetTopProcesses(count ?? 5)));

                            endpoints.MapControllers();
                            endpoints.MapHub<Command.Hubs.DeckHub>("/deckHub");
                        });
                    });
                });
        }

        private static async Task RunWebAppAsync(string[] args, CancellationToken token)
        {
            var host = CreateHostBuilder(args).Build();
            HostServices = host.Services;
            try
            {
                await host.RunAsync(token);
            }
            finally
            {
                HostServices = null;
            }
        }

        private static void RunSendFilesCli(string[] args)
        {
            var files = args
                .Where(a => !string.IsNullOrWhiteSpace(a) && !a.StartsWith("--", StringComparison.Ordinal))
                .Select(a => a.Trim())
                .Where(File.Exists)
                .Distinct(StringComparer.OrdinalIgnoreCase)
                .Take(32)
                .ToList();

            if (files.Count == 0)
            {
                Environment.ExitCode = 0;
                return;
            }

            try
            {
                using var http = new System.Net.Http.HttpClient { Timeout = TimeSpan.FromSeconds(10) };
                using var req = new System.Net.Http.HttpRequestMessage(
                    System.Net.Http.HttpMethod.Post,
                    $"http://127.0.0.1:{Lib.PairingInfo.Port}/api/v1/transfers/push/batch");
                req.Headers.Add("X-API-KEY", Auth.ApiKeyProvider.GetKey());
                var json = System.Text.Json.JsonSerializer.Serialize(new { filePaths = files });
                req.Content = new System.Net.Http.StringContent(json, System.Text.Encoding.UTF8, "application/json");
                using var resp = http.SendAsync(req).GetAwaiter().GetResult();
                Environment.ExitCode = resp.IsSuccessStatusCode ? 0 : 1;
            }
#pragma warning disable CA1031 // CLI forwarder exits cleanly with non-zero code if host is not running.
            catch (Exception ex)
            {
                Console.Error.WriteLine($"[SendTo] Falha ao encaminhar arquivos para o Command em execução: {ex.Message}");
                Environment.ExitCode = 1;
            }
#pragma warning restore CA1031
        }

        private static void RunCheckMigration()
        {
            var service = new Services.LegacyDataMigrationService(
                Microsoft.Extensions.Logging.Abstractions.NullLogger<Services.LegacyDataMigrationService>.Instance);
            var plan = service.BuildPlan();
            Console.WriteLine($"[Migration Plan] HasLegacyData: {plan.HasLegacyData}");
            Console.WriteLine($"  Legacy Roaming: {plan.LegacyRoamingPath}");
            Console.WriteLine($"  Legacy Local:   {plan.LegacyLocalPath}");
            Console.WriteLine($"  Target Roaming: {plan.TargetRoamingPath}");
            Console.WriteLine($"  Target Local:   {plan.TargetLocalPath}");
            Console.WriteLine($"  Candidate Count: {plan.Candidates.Count}");
            foreach (var item in plan.Candidates)
            {
                Console.WriteLine($"    [{item.ItemType}] {item.RelativePath} ({item.SizeBytes} B) - TargetExists: {item.TargetExists}");
            }
            Environment.ExitCode = 0;
        }

        private static void RunMigrateLegacy(bool confirm)
        {
            if (!confirm)
            {
                Console.Error.WriteLine("[ERRO] A migração de dados legados requer o parâmetro --confirm para confirmação explícita.");
                Environment.ExitCode = 1;
                return;
            }

            var service = new Services.LegacyDataMigrationService(
                Microsoft.Extensions.Logging.Abstractions.NullLogger<Services.LegacyDataMigrationService>.Instance);
            var result = service.ExecuteMigrationAsync(explicitConsent: true).GetAwaiter().GetResult();
            Console.WriteLine($"[Migration Result] Success: {result.Success}");
            Console.WriteLine($"  Migrated: {result.MigratedCount}");
            Console.WriteLine($"  Skipped:  {result.SkippedCount}");
            Console.WriteLine($"  Failed:   {result.FailedCount}");
            if (!result.Success)
            {
                Console.Error.WriteLine($"  Error: {result.ErrorMessage}");
                Environment.ExitCode = 2;
                return;
            }
            Environment.ExitCode = 0;
        }
    }
}
