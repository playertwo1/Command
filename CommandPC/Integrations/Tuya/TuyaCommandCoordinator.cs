using System;
using System.Collections.Concurrent;
using System.Collections.Generic;
using System.Linq;
using System.Text.Json;
using System.Threading;
using System.Threading.Tasks;

namespace Command.Services.Tuya
{
    /// <summary>
    /// Maquina de estados do botao de luz/tomada. O estado "ligado" so muda quando o retorno
    /// (push) confirma; o envio sozinho nunca confirma. Sem polling: quem reconcilia e o push.
    /// Segundo toque durante Sending e ignorado (evita inverter duas vezes).
    /// </summary>
    public sealed class TuyaCommandCoordinator : IDisposable
    {
        private readonly ITuyaGateway _gateway;
        private readonly TimeSpan _confirmTimeout;
        private readonly ConcurrentDictionary<(string, string), TuyaButtonState> _states = new();
        private readonly ConcurrentDictionary<(string, string), TaskCompletionSource<bool>> _waiting = new();

        public event Action<TuyaButtonState>? StateChanged;

        public TuyaCommandCoordinator(ITuyaGateway gateway, TimeSpan? confirmTimeout = null)
        {
            _gateway = gateway;
            _confirmTimeout = confirmTimeout ?? TimeSpan.FromSeconds(5);
            _gateway.StatusReported += OnReport;
            _gateway.ConnectionChanged += OnConnection;
        }

        public void Dispose()
        {
            _gateway.StatusReported -= OnReport;
            _gateway.ConnectionChanged -= OnConnection;
        }

        /// <summary>Estado atual do botao, recalculado do aparelho quando nao ha envio em curso.</summary>
        public TuyaButtonState GetState(string deviceId, string code)
        {
            var key = (deviceId, code);
            if (_states.TryGetValue(key, out var s) && (s.Phase is TuyaButtonPhase.Sending or TuyaButtonPhase.Failed))
                return s;
            return Resting(deviceId, code);
        }

        /// <summary>Brilho so e oferecido quando o aparelho declara um DP inteiro de brilho.</summary>
        public static bool SupportsBrightness(TuyaDevice device)
            => device.Functions.Any(f => f.Value.Type == "Integer" && f.Key.StartsWith("bright", StringComparison.Ordinal));

        /// <summary>Estado de cada botao ja tocado/reconciliado, para quem conecta depois.</summary>
        public IReadOnlyList<TuyaButtonState> Snapshot()
            => _states.Keys.Select(k => GetState(k.Item1, k.Item2)).ToList();

        /// <summary>DP de brilho do aparelho (prefere bright_value_v2), ou null se nao houver.</summary>
        public static string? BrightnessCode(TuyaDevice device)
        {
            var codes = device.Functions
                .Where(f => f.Value.Type == "Integer" && f.Key.StartsWith("bright", StringComparison.Ordinal))
                .Select(f => f.Key).ToList();
            return codes.Contains("bright_value_v2") ? "bright_value_v2" : codes.FirstOrDefault();
        }

        /// <summary>
        /// Converte 0..100 % na faixa real do DP (ex.: 10..1000), respeitando o passo.
        /// null se a faixa nao puder ser lida: melhor falhar do que mandar um valor errado.
        /// </summary>
        public static long? PercentToRaw(TuyaFunction fn, double percent)
        {
            try
            {
                if (double.IsNaN(percent) || string.IsNullOrWhiteSpace(fn.Values)) return null;
                using var doc = JsonDocument.Parse(fn.Values);
                var root = doc.RootElement;
                if (root.ValueKind != JsonValueKind.Object ||
                    !TryGetDouble(root, "min", out var min) || !TryGetDouble(root, "max", out var max) ||
                    max <= min)
                    return null;

                var step = 1.0;
                if (root.TryGetProperty("step", out _) && (!TryGetDouble(root, "step", out step) || step <= 0))
                    return null;

                var p = Math.Clamp(percent, 0, 100) / 100.0;
                var raw = Math.Clamp(min + Math.Round(p * (max - min) / step) * step, min, max);
                // Fora do long, o cast seria indefinido: melhor nao enviar.
                if (double.IsNaN(raw) || raw < long.MinValue || raw >= long.MaxValue) return null;
                return (long)raw;
            }
            catch (Exception ex) when (ex is JsonException or InvalidOperationException or FormatException or ArgumentException)
            {
                return null;
            }
        }

        private static bool TryGetDouble(JsonElement obj, string name, out double number)
        {
            number = 0;
            return obj.TryGetProperty(name, out var element) &&
                   element.ValueKind == JsonValueKind.Number &&
                   element.TryGetDouble(out number) &&
                   double.IsFinite(number);
        }

        /// <summary>
        /// Converte o valor bruto do DP (ex.: 10..1000) em percentual 0..100.
        /// Retorna null quando a faixa ou o valor nao puderem ser interpretados.
        /// </summary>
        public static double? RawToPercent(TuyaFunction fn, object? rawValue)
        {
            if (rawValue == null || string.IsNullOrWhiteSpace(fn.Values)) return null;
            double raw;
            if (rawValue is JsonElement je)
            {
                if (je.ValueKind != JsonValueKind.Number || !je.TryGetDouble(out raw) || !double.IsFinite(raw))
                    return null;
            }
            else if (rawValue is int i) raw = i;
            else if (rawValue is long l) raw = l;
            else if (rawValue is double d && double.IsFinite(d)) raw = d;
            else if (rawValue is float f && float.IsFinite(f)) raw = f;
            else if (double.TryParse(rawValue.ToString(), System.Globalization.NumberStyles.Float,
                System.Globalization.CultureInfo.InvariantCulture, out var parsed) && double.IsFinite(parsed))
            {
                raw = parsed;
            }
            else
            {
                return null;
            }

            try
            {
                using var doc = JsonDocument.Parse(fn.Values);
                var root = doc.RootElement;
                if (root.ValueKind != JsonValueKind.Object ||
                    !TryGetDouble(root, "min", out var min) || !TryGetDouble(root, "max", out var max) ||
                    max <= min)
                    return null;

                var pct = (raw - min) / (max - min) * 100.0;
                return Math.Round(Math.Clamp(pct, 0.0, 100.0), 1);
            }
            catch (Exception ex) when (ex is JsonException or InvalidOperationException or FormatException or ArgumentException)
            {
                return null;
            }
        }

        /// <summary>Define o brilho em %. So se o aparelho declara DP de brilho; o efeito so conta quando o push confirma.</summary>
        public Task<TuyaButtonState> SetBrightnessAsync(string deviceId, double percent, CancellationToken ct = default)
        {
            var device = _gateway.GetDevice(deviceId);
            if (device == null) return Task.FromResult(Publish(new(deviceId, "bright", TuyaButtonPhase.Failed, null, "missing")));
            if (!TuyaDevicePolicy.IsAllowedCategory(device.Category))
                return Task.FromResult(Publish(new(deviceId, "bright", TuyaButtonPhase.Failed, null, "unsupported-device")));
            var code = BrightnessCode(device);
            if (code == null) return Task.FromResult(Publish(new(deviceId, "bright", TuyaButtonPhase.Failed, CurrentOn(device, "switch_led"), "unsupported")));
            var raw = PercentToRaw(device.Functions[code], percent);
            if (raw == null) return Task.FromResult(Publish(new(deviceId, code, TuyaButtonPhase.Failed, null, "bad-range")));
            return SetAsync(deviceId, code, raw.Value, ct);
        }

        public Task<TuyaButtonState> ToggleAsync(string deviceId, string code, CancellationToken ct = default)
        {
            var device = _gateway.GetDevice(deviceId);
            var current = device != null && device.Status.TryGetValue(code, out var v) && v is bool b && b;
            return SetAsync(deviceId, code, !current, ct);
        }

        public async Task<TuyaButtonState> SetAsync(string deviceId, string code, object? value, CancellationToken ct = default)
        {
            var key = (deviceId, code);
            var device = _gateway.GetDevice(deviceId);
            if (device == null) return Publish(new(deviceId, code, TuyaButtonPhase.Failed, null, "missing"));
            if (!TuyaDevicePolicy.IsAllowedCategory(device.Category))
                return Publish(new(deviceId, code, TuyaButtonPhase.Failed, null, "unsupported-device"));
            if (!device.Online) return Publish(new(deviceId, code, TuyaButtonPhase.Offline, null, "offline"));
            if (!_gateway.PushConnected) return Publish(new(deviceId, code, TuyaButtonPhase.Stale, CurrentOn(device, code), "push-down"));
            if (!device.Functions.TryGetValue(code, out var fn) || !TuyaDevicePolicy.IsAllowedFunction(device.Category, code, fn))
                return Publish(new(deviceId, code, TuyaButtonPhase.Failed, CurrentOn(device, code), "unsupported"));

            var tcs = new TaskCompletionSource<bool>(TaskCreationOptions.RunContinuationsAsynchronously);
            // Segundo toque enquanto envia: ignora e devolve o estado "enviando".
            if (!_waiting.TryAdd(key, tcs)) return GetState(deviceId, code);

            _expected[key] = value;
            Publish(new(deviceId, code, TuyaButtonPhase.Sending, CurrentOn(device, code)));
            try
            {
                try { await _gateway.SendCommandAsync(deviceId, code, value, ct); }
                catch (Exception ex) when (ex is not OperationCanceledException)
                {
                    return Publish(new(deviceId, code, TuyaButtonPhase.Failed, CurrentOn(device, code), "send-error"));
                }

                using var cts = CancellationTokenSource.CreateLinkedTokenSource(ct);
                cts.CancelAfter(_confirmTimeout);
                try { await tcs.Task.WaitAsync(cts.Token); }
                catch (OperationCanceledException)
                {
                    ct.ThrowIfCancellationRequested();
                    return Publish(new(deviceId, code, TuyaButtonPhase.Failed, CurrentOn(device, code), "timeout"));
                }
                return Publish(new(deviceId, code, TuyaButtonPhase.Confirmed, CurrentOn(_gateway.GetDevice(deviceId) ?? device, code)));
            }
            finally
            {
                _waiting.TryRemove(key, out _);
                _expected.TryRemove(key, out _);
            }
        }

        private readonly ConcurrentDictionary<(string, string), object?> _expected = new();

        private void OnReport(TuyaStatusReport report)
        {
            foreach (var change in report.Changes)
            {
                var key = (report.DeviceId, change.Key);
                if (_waiting.TryGetValue(key, out var tcs))
                {
                    if (_expected.TryGetValue(key, out var exp) && Same(exp, change.Value))
                        tcs.TrySetResult(true);
                }
                else
                {
                    // Mudanca externa (app, interruptor fisico): reconcilia sem enviar nada.
                    _states.TryRemove(key, out _);
                    Publish(Resting(report.DeviceId, change.Key));
                }
            }
        }

        private void OnConnection(bool connected)
        {
            // Ao cair, tudo que estava em repouso vira Stale; ao voltar, reconcilia com o ultimo estado.
            foreach (var key in _states.Keys.ToList())
                if (!_waiting.ContainsKey(key)) Publish(Resting(key.Item1, key.Item2));
        }

        private TuyaButtonState Resting(string deviceId, string code)
        {
            var device = _gateway.GetDevice(deviceId);
            if (device == null) return new(deviceId, code, TuyaButtonPhase.Failed, null, "missing");
            if (!device.Online) return new(deviceId, code, TuyaButtonPhase.Offline, CurrentOn(device, code), "offline");
            if (!_gateway.PushConnected) return new(deviceId, code, TuyaButtonPhase.Stale, CurrentOn(device, code), "push-down");
            return new(deviceId, code, TuyaButtonPhase.Available, CurrentOn(device, code));
        }

        private static bool? CurrentOn(TuyaDevice device, string code)
            => device.Status.TryGetValue(code, out var v) && v is bool b ? b : null;

        private static bool Same(object? a, object? b)
        {
            if (a is JsonElement ja) a = ja.ToString();
            if (b is JsonElement jb) b = jb.ToString();
            return Equals(a, b) || string.Equals(a?.ToString(), b?.ToString(), StringComparison.OrdinalIgnoreCase);
        }

        private TuyaButtonState Publish(TuyaButtonState state)
        {
            _states[(state.DeviceId, state.Code)] = state;
            StateChanged?.Invoke(state);
            return state;
        }
    }
}
