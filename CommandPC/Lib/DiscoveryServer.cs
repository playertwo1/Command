using System;
using System.Net;
using System.Net.Sockets;
using System.Text;
using System.Threading;
using System.Threading.Tasks;
using Microsoft.Extensions.Hosting;
using Microsoft.Extensions.Logging;

namespace Command.Lib
{
    internal class DiscoveryServer : BackgroundService
    {
        private const int DiscoveryPort = 7573;
        private UdpClient? udpServer;
        private readonly ILogger<DiscoveryServer> _logger;

        public DiscoveryServer(ILogger<DiscoveryServer> logger)
        {
            _logger = logger;
        }

        protected override async Task ExecuteAsync(CancellationToken token)
        {
            try
            {
                udpServer = new UdpClient(DiscoveryPort);
                _logger.LogInformation("[Discovery] Servidor iniciado na porta {Port}", DiscoveryPort);
                string computerName = Environment.MachineName;

                while (!token.IsCancellationRequested)
                {
                    try
                    {
                        var receiveTask = udpServer.ReceiveAsync();
                        var completed = await Task.WhenAny(receiveTask, Task.Delay(Timeout.Infinite, token));

                        if (completed != receiveTask)
                        {
                            // cancellation requested
                            break;
                        }

                        var result = receiveTask.Result;
                        string dataReceived = Encoding.ASCII.GetString(result.Buffer);
                        _logger.LogDebug("[Discovery] Recebido '{Data}' de {Remote}", dataReceived, result.RemoteEndPoint);

                        if ("DroidDeckDiscoveryRequest".Equals(dataReceived))
                        {
                            // Calculado a cada pedido, a partir de quem perguntou: antes era um
                            // Connect("8.8.8.8") unico no boot, que derrubava o discovery inteiro
                            // num PC sem rota para a internet, seguia anunciando o IP antigo
                            // depois de uma troca pelo DHCP e, com VPN/WSL, podia anunciar a placa
                            // errada.
                            string ipAddress = NetworkInfo.GetLocalIpFor(result.RemoteEndPoint.Address);
                            // Serializa de verdade pra escapar aspas/barras em MachineName.
                            string responseMessage = System.Text.Json.JsonSerializer.Serialize(
                                new { ip = ipAddress, name = computerName });
                            byte[] sendBytes = Encoding.UTF8.GetBytes(responseMessage);
                            await udpServer.SendAsync(sendBytes, sendBytes.Length, result.RemoteEndPoint);
                            _logger.LogDebug("[Discovery] Resposta enviada para {Remote}", result.RemoteEndPoint);
                        }
                    }
                    catch (ObjectDisposedException)
                    {
                        break; // udpServer fechado (shutdown)
                    }
                    catch (OperationCanceledException)
                    {
                        break; // cancelamento
                    }
#pragma warning disable CA1031 // UDP discovery listener must stay resilient to transient socket errors
                    catch (Exception ex)
                    {
                        // Erros transitorios NAO podem matar o listener pra sempre: no Windows
                        // um UDP recv recebe WSAECONNRESET (10054) quando um destino anterior
                        // fica inalcancavel (ICMP port-unreachable). Antes qualquer excecao dava
                        // break e o discovery parava de responder de vez. Agora loga e continua.
                        _logger.LogWarning(ex, "[Discovery] Erro transitorio no listener; continuando");
                        try { await Task.Delay(500, token); } catch (OperationCanceledException) { break; }
                    }
#pragma warning restore CA1031
                }
            }
#pragma warning disable CA1031 // Top-level discovery service fault boundary
            catch (Exception ex)
            {
                _logger.LogError(ex, "Error initializing Discovery server");
            }
#pragma warning restore CA1031
            finally
            {
                try { udpServer?.Close(); udpServer?.Dispose(); } catch (SocketException) { } catch (ObjectDisposedException) { }
            }
        }
    }
}
