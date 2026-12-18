using System;
using System.Threading.Tasks;
using Command.Services;
using Command.Services.Tuya;
using Command.Lib;
using Microsoft.AspNetCore.Mvc;

namespace Command.Controllers
{
    [Route("api/[controller]")]
    [ApiController]
    public class TuyaController : ControllerBase
    {
        private readonly TuyaService _tuya;

        public TuyaController(TuyaService tuya)
        {
            _tuya = tuya;
        }

        public class PairDto
        {
            /// <summary>Codigo obtido no app: Eu -> Config -> Conta e seguranca -> Codigo de usuario.</summary>
            public string? UserCode { get; set; }
        }

        public class CommandDto
        {
            public string? DeviceId { get; set; }
            public string? Code { get; set; }
            public object? Value { get; set; }
        }

        /// <summary>Passo 1 do pareamento: devolve o conteudo do QR para o app renderizar.</summary>
        [HttpPost("pair/start")]
        public async Task<IActionResult> StartPairing([FromBody] PairDto dto)
        {
            if (string.IsNullOrWhiteSpace(dto?.UserCode))
                return BadRequest(new { error = L.T("userCode obrigatorio") });

            try { return Ok(await _tuya.StartPairingAsync(dto.UserCode!.Trim())); }
#pragma warning disable CA1031 // Fronteira HTTP da integracao Tuya traduz falhas de API/rede em 502
            catch (Exception ex) { return StatusCode(502, new { error = L.T(ex.Message) }); }
#pragma warning restore CA1031
        }

        /// <summary>
        /// Passo 2: o configurador chama em laco. scanned=false enquanto o usuario nao escaneou
        /// (nao e erro); 410 quando o QR expirou e outro precisa ser gerado.
        /// </summary>
        [HttpPost("pair/poll")]
        public async Task<IActionResult> PollPairing()
        {
            try { return Ok(new { scanned = await _tuya.PollPairingAsync() }); }
            catch (InvalidOperationException ex) { return StatusCode(410, new { error = L.T(ex.Message) }); }
#pragma warning disable CA1031 // Fronteira HTTP da integracao Tuya traduz falhas de API/rede em 502
            catch (Exception ex) { return StatusCode(502, new { error = L.T(ex.Message) }); }
#pragma warning restore CA1031
        }

        [HttpGet("state")]
        public IActionResult State() => Ok(_tuya.GetStatePayload());

        [HttpPost("connect")]
        public async Task<IActionResult> Connect()
        {
            try { await _tuya.ConnectAsync(); return Ok(_tuya.GetStatePayload()); }
#pragma warning disable CA1031 // Fronteira HTTP da integracao Tuya traduz falhas de API/rede em 502
            catch (Exception ex) { return StatusCode(502, new { error = L.T(ex.Message) }); }
#pragma warning restore CA1031
        }

        /// <summary>Reenumera na nuvem. Caro em cota: so a pedido explicito do usuario.</summary>
        [HttpPost("devices/refresh")]
        public async Task<IActionResult> RefreshDevices()
        {
            try { await _tuya.RefreshDevicesAsync(); return Ok(_tuya.GetStatePayload()); }
#pragma warning disable CA1031 // Fronteira HTTP da integracao Tuya traduz falhas de API/rede em 502
            catch (Exception ex) { return StatusCode(502, new { error = L.T(ex.Message) }); }
#pragma warning restore CA1031
        }

        /// <summary>Usado pelo botao "testar" do editor.</summary>
        [HttpPost("command")]
        public async Task<IActionResult> Command([FromBody] CommandDto dto)
        {
            if (string.IsNullOrWhiteSpace(dto?.DeviceId) || string.IsNullOrWhiteSpace(dto?.Code))
                return BadRequest(new { error = L.T("deviceId e code obrigatorios") });

            var device = _tuya.GetDevice(dto.DeviceId!);
            if (device == null)
                return BadRequest(new { error = L.T("Dispositivo Tuya desconhecido.") });

            if (!TuyaDevicePolicy.IsAllowedCategory(device.Category))
                return BadRequest(new { error = L.T("Categoria de dispositivo Tuya nao permitida.") });

            if (!TuyaDevicePolicy.TryPrepareCommand(device, dto.Code!, dto.Value, out _, out var validationError))
                return BadRequest(new { error = L.T(validationError ?? "Funcao Tuya nao permitida.") });

            if (dto.Code!.StartsWith("bright", StringComparison.Ordinal) && TuyaCommandCoordinator.BrightnessCode(device) == null)
                return BadRequest(new { error = L.T("Dispositivo nao suporta brilho.") });

            try
            {
                await _tuya.SendCommandAsync(dto.DeviceId!, dto.Code!, dto.Value);
                return Ok();
            }
#pragma warning disable CA1031 // Fronteira HTTP da integracao Tuya traduz falhas de API/rede em 502
            catch (Exception ex) { return StatusCode(502, new { error = L.T(ex.Message) }); }
#pragma warning restore CA1031
        }

        /// <summary>
        /// Celular pareado com FullControl (autenticado) ou configurador local: os dois passam.
        /// O IP de origem nao concede nada -- o celular chega por LAN/Tailscale, nunca por loopback,
        /// e exigir loopback fazia a revogacao responder 403 sempre no Android. Visualizacao
        /// (ViewerOnly) e requisicao sem autenticacao continuam recusadas.
        /// </summary>
        private bool CanRevoke =>
            ActionPolicy.IsLocal(HttpContext.Connection.RemoteIpAddress) ||
            (User?.Identity?.IsAuthenticated == true &&
             (User.FindFirst("device_id") == null ||
              string.Equals(User.FindFirst("device_role")?.Value, "FullControl", StringComparison.OrdinalIgnoreCase)));

        /// <summary>Revoga a sessao local da conta Tuya (configurador local ou celular com controle total).</summary>
        [HttpPost("revoke")]
        public async Task<IActionResult> Revoke()
        {
            if (!CanRevoke)
                return StatusCode(403, new { error = L.T("Revogacao exige o configurador local ou um dispositivo com controle total.") });

            try
            {
                await _tuya.RevokeAsync();
                return Ok(_tuya.GetStatePayload());
            }
            catch (InvalidOperationException ex)
            {
                return StatusCode(500, new { error = L.T(ex.Message) });
            }
        }
    }
}
