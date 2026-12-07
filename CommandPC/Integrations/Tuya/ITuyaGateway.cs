using System;
using System.Threading;
using System.Threading.Tasks;

namespace Command.Services.Tuya
{
    /// <summary>
    /// Fronteira entre a logica de estado do botao e a nuvem/MQTT da Tuya. Existe para testar
    /// com um aparelho fake: nada aqui exige conta, chave de API ou dispositivo real.
    /// </summary>
    public interface ITuyaGateway
    {
        /// <summary>true enquanto o push (MQTT) esta conectado.</summary>
        bool PushConnected { get; }

        /// <summary>Ultimo estado conhecido do aparelho, ou null se ele sumiu da conta.</summary>
        TuyaDevice? GetDevice(string deviceId);

        /// <summary>Envia o comando. Sucesso aqui NAO confirma o efeito: so o push confirma.</summary>
        Task SendCommandAsync(string deviceId, string code, object? value, CancellationToken ct = default);

        /// <summary>Relato de estado vindo do push.</summary>
        event Action<TuyaStatusReport>? StatusReported;

        /// <summary>Push conectou (true) ou caiu (false).</summary>
        event Action<bool>? ConnectionChanged;
    }
}
