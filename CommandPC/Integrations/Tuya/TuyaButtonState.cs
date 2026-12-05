using System;

namespace Command.Services.Tuya
{
    /// <summary>
    /// Fase do botao de luz/tomada. Ordem normal: Available -> Sending -> Confirmed | Failed.
    /// Offline/Stale cobrem aparelho fora do ar e sessao de push caida; ao voltar, reconcilia.
    /// </summary>
    public enum TuyaButtonPhase
    {
        Available,
        Sending,
        Confirmed,
        Failed,
        Offline,
        Stale,
    }

    /// <summary>Estado publicado ao deck para um par (aparelho, DP). Nunca carrega segredo.</summary>
    public sealed record TuyaButtonState(
        string DeviceId,
        string Code,
        TuyaButtonPhase Phase,
        bool? On = null,
        string? Reason = null);
}
