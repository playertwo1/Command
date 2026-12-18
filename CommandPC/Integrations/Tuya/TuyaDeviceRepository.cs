using System;
using System.Collections.Generic;
using System.Linq;
using System.Text.Json;
using System.Threading;
using System.Threading.Tasks;
using Microsoft.Extensions.Logging;

namespace Command.Services.Tuya
{
    /// <summary>
    /// Leitura/escrita de dispositivos na nuvem Tuya. Sem dependencia do resto do Command
    /// de proposito: e o que permite testar contra a conta real fora do app.
    ///
    /// Cuidado com cota: enumerar UM dispositivo custa 4 chamadas (lista + specifications +
    /// status/strategy + custom-type). O tier gratuito da 26k/mes, entao a lista e para ser
    /// cacheada em disco e reconstruida so a pedido do usuario -- nunca em laco.
    /// </summary>
    public class TuyaDeviceRepository
    {
        public const int DefaultMaxConcurrency = 4;

        private readonly TuyaApiClient _api;
        private readonly ILogger _logger;
        private readonly SemaphoreSlim _requestGate;

        public TuyaDeviceRepository(TuyaApiClient api, ILogger logger, int maxConcurrency = DefaultMaxConcurrency)
        {
            _api = api;
            _logger = logger;
            var limit = Math.Max(1, maxConcurrency);
            _requestGate = new SemaphoreSlim(limit, limit);
        }

        private async Task<JsonElement> GetGatedAsync(
            string path,
            IDictionary<string, object?>? query = null,
            CancellationToken ct = default)
        {
            await _requestGate.WaitAsync(ct);
            try
            {
                return await _api.GetAsync(path, query, ct);
            }
            finally
            {
                _requestGate.Release();
            }
        }

        public async Task<List<TuyaHome>> QueryHomesAsync(CancellationToken ct = default)
        {
            var result = await GetGatedAsync("/v1.0/m/life/users/homes", null, ct);
            var homes = new List<TuyaHome>();
            if (result.ValueKind != JsonValueKind.Array) return homes;

            foreach (var h in result.EnumerateArray())
            {
                if (h.ValueKind != JsonValueKind.Object) continue; // entrada malformada: ignora, nao derruba a lista
                homes.Add(new TuyaHome
                {
                    Id = Str(h, "ownerId"),
                    Name = Str(h, "name"),
                });
            }
            return homes;
        }

        public async Task<Dictionary<string, string>> QueryRoomsAsync(string homeId, CancellationToken ct = default)
        {
            var rooms = new Dictionary<string, string>();
            try
            {
                var result = await GetGatedAsync($"/v1.0/m/life/homes/{homeId}/rooms", null, ct);
                var roomList = result;
                if (result.ValueKind == JsonValueKind.Object && result.TryGetProperty("rooms", out var nestedRooms))
                    roomList = nestedRooms;
                if (roomList.ValueKind != JsonValueKind.Array) return rooms;

                foreach (var r in roomList.EnumerateArray())
                {
                    if (r.ValueKind != JsonValueKind.Object) continue;
                    var id = IdStr(r, "room_id");
                    if (string.IsNullOrEmpty(id)) id = IdStr(r, "id");
                    var name = Str(r, "name");
                    if (!string.IsNullOrEmpty(id) && !string.IsNullOrEmpty(name))
                        rooms[id] = name;
                }
            }
            catch (OperationCanceledException) when (ct.IsCancellationRequested)
            {
                throw;
            }
#pragma warning disable CA1031 // Leitura de comodos e enriquecimento best-effort da enumeracao Tuya
            catch (Exception ex)
            {
                _logger.LogDebug("Tuya: leitura de comodos de {HomeId} falhou: {Msg}", homeId, ex.Message);
            }
#pragma warning restore CA1031
            return rooms;
        }

        public async Task<List<TuyaDevice>> QueryDevicesAsync(string homeId, string? homeName = null, CancellationToken ct = default)
        {
            var roomsTask = QueryRoomsAsync(homeId, ct);
            var devicesTask = GetGatedAsync("/v1.0/m/life/ha/home/devices",
                new Dictionary<string, object?> { ["homeId"] = homeId }, ct);

            await Task.WhenAll(roomsTask, devicesTask);
            var rooms = await roomsTask;
            var result = await devicesTask;

            var devices = new List<TuyaDevice>();
            if (result.ValueKind != JsonValueKind.Array) return devices;

            foreach (var item in result.EnumerateArray())
            {
                if (item.ValueKind != JsonValueKind.Object) continue;
                var category = Str(item, "category");
                if (!TuyaDevicePolicy.IsAllowedCategory(category))
                {
                    _logger.LogDebug("Tuya: ignorando dispositivo {Id} de categoria nao permitida '{Category}'",
                        Str(item, "id"), category);
                    continue;
                }

                var roomId = IdStr(item, "room_id");
                if (string.IsNullOrEmpty(roomId)) roomId = IdStr(item, "roomId");
                var roomName = Str(item, "room_name");
                if (string.IsNullOrEmpty(roomName)) roomName = Str(item, "roomName");
                if (string.IsNullOrEmpty(roomName) && !string.IsNullOrEmpty(roomId) && rooms.TryGetValue(roomId, out var mappedRoom))
                    roomName = mappedRoom;

                var device = new TuyaDevice
                {
                    Id = Str(item, "id"),
                    Name = Str(item, "name"),
                    Category = category,
                    ProductName = Str(item, "product_name"),
                    HomeId = homeId,
                    HomeName = string.IsNullOrWhiteSpace(homeName) ? null : homeName,
                    RoomId = string.IsNullOrWhiteSpace(roomId) ? null : roomId,
                    RoomName = string.IsNullOrWhiteSpace(roomName) ? null : roomName,
                    Icon = Str(item, "icon"),
                    Online = item.TryGetProperty("online", out var on) && on.ValueKind == JsonValueKind.True,
                };

                // status vem como lista [{code,value}]; achatamos para um mapa code->valor.
                if (item.TryGetProperty("status", out var status) && status.ValueKind == JsonValueKind.Array)
                {
                    foreach (var s in status.EnumerateArray())
                    {
                        if (s.ValueKind != JsonValueKind.Object) continue;
                        if (s.TryGetProperty("code", out var c) && c.ValueKind == JsonValueKind.String &&
                            s.TryGetProperty("value", out var v))
                            device.Status[Str(s, "code")] = ToClr(v);
                    }
                }

                devices.Add(device);
            }

            await Task.WhenAll(devices.Select(device => EnrichDeviceAsync(device, ct)));
            return devices;
        }

        private Task EnrichDeviceAsync(TuyaDevice device, CancellationToken ct)
            => Task.WhenAll(
                LoadSpecificationsSafeAsync(device, ct),
                LoadStrategySafeAsync(device, ct));

        private async Task LoadSpecificationsSafeAsync(TuyaDevice device, CancellationToken ct)
        {
            // Falhas aqui sao degradacao, nao erro fatal: sem specification o botao ainda
            // dispara, so perde os campos guiados no editor.
            try { await LoadSpecificationsAsync(device, ct); }
            catch (OperationCanceledException) when (ct.IsCancellationRequested) { throw; }
#pragma warning disable CA1031 // Specifications sao opcionais para o editor e nao impedem o comando do dispositivo
            catch (Exception ex) { _logger.LogWarning("Tuya: specifications de {Id} falhou: {Msg}", device.Id, ex.Message); }
#pragma warning restore CA1031
        }

        private async Task LoadStrategySafeAsync(TuyaDevice device, CancellationToken ct)
        {
            try { await LoadStrategyAsync(device, ct); }
            catch (OperationCanceledException) when (ct.IsCancellationRequested) { throw; }
#pragma warning disable CA1031 // Strategy e opcional para o editor e nao impede o comando do dispositivo
            catch (Exception ex) { _logger.LogWarning("Tuya: strategy de {Id} falhou: {Msg}", device.Id, ex.Message); }
#pragma warning restore CA1031
        }

        /// <summary>Funcoes comandaveis + faixas de valor. E o que alimenta o editor de botao.</summary>
        private async Task LoadSpecificationsAsync(TuyaDevice device, CancellationToken ct)
        {
            var spec = await GetGatedAsync($"/v1.1/m/life/{device.Id}/specifications", null, ct);
            if (spec.ValueKind != JsonValueKind.Object) return;

            if (spec.TryGetProperty("functions", out var functions) && functions.ValueKind == JsonValueKind.Array)
            {
                foreach (var f in functions.EnumerateArray())
                {
                    if (f.ValueKind != JsonValueKind.Object) continue;
                    var code = Str(f, "code");
                    if (string.IsNullOrEmpty(code)) continue;
                    var fn = new TuyaFunction
                    {
                        Type = Str(f, "type"),
                        Values = Str(f, "values"),
                    };
                    if (!TuyaDevicePolicy.IsAllowedFunction(device.Category, code, fn)) continue;
                    device.Functions[code] = fn;
                }
            }
        }

        /// <summary>
        /// Monta o mapa dpId -> code. Sem isso os relatos do MQTT de aparelho com suporte local
        /// chegam como dpId numerico e nao ha como saber que 20 significa switch_1.
        /// </summary>
        private async Task LoadStrategyAsync(TuyaDevice device, CancellationToken ct)
        {
            var result = await GetGatedAsync($"/v1.0/m/life/devices/{device.Id}/status", null, ct);
            if (result.ValueKind != JsonValueKind.Object) return;

            var supportLocal = true;
            if (result.TryGetProperty("dpStatusRelationDTOS", out var rels) && rels.ValueKind == JsonValueKind.Array)
            {
                foreach (var rel in rels.EnumerateArray())
                {
                    if (rel.ValueKind != JsonValueKind.Object) continue;
                    if (!(rel.TryGetProperty("supportLocal", out var sl) && sl.ValueKind == JsonValueKind.True))
                    {
                        // Um unico DP sem suporte local rebaixa o aparelho inteiro: e assim que
                        // o SDK de origem decide, e e o que define o topico MQTT la na frente.
                        supportLocal = false;
                        break;
                    }

                    var dpId = rel.TryGetProperty("dpId", out var d) ? d.ToString() : null;
                    var statusCode = Str(rel, "statusCode");
                    if (!string.IsNullOrEmpty(dpId) && !string.IsNullOrEmpty(statusCode))
                        device.DpIdToCode[dpId] = statusCode;
                }
            }

            if (supportLocal)
            {
                // custom-type ligado significa relato por code, nao por dpId.
                try
                {
                    var custom = await GetGatedAsync($"/v1.0/m/life/ha/{device.Id}/code/custom-type", null, ct);
                    if (custom.ValueKind == JsonValueKind.True) supportLocal = false;
                }
                catch (OperationCanceledException) when (ct.IsCancellationRequested)
                {
                    throw;
                }
#pragma warning disable CA1031 // Consulta de custom-type e enriquecimento opcional por dispositivo
                catch (Exception ex)
                {
                    _logger.LogDebug("Tuya: custom-type de {Id}: {Msg}", device.Id, ex.Message);
                }
#pragma warning restore CA1031
            }

            device.SupportLocal = supportLocal;
            if (!supportLocal) device.DpIdToCode.Clear();
        }

        public Task SendCommandAsync(string deviceId, string code, object? value)
        {
            var command = new Dictionary<string, object?> { ["code"] = code, ["value"] = value };
            return SendCommandsAsync(deviceId, new List<Dictionary<string, object?>> { command });
        }

        public async Task SendCommandsAsync(string deviceId, IReadOnlyList<Dictionary<string, object?>> commands)
        {
            await _api.PostAsync($"/v1.1/m/thing/{deviceId}/commands", null,
                new Dictionary<string, object?> { ["commands"] = commands });
        }

        // Os leitores abaixo nunca lancam: a nuvem pode devolver elemento de outro tipo ou texto
        // com UTF-16 invalido, e uma entrada ruim nao pode derrubar a enumeracao inteira.
        private static string Str(JsonElement el, string name)
        {
            if (el.ValueKind != JsonValueKind.Object || !el.TryGetProperty(name, out var v)) return "";
            return SafeString(v);
        }

        private static string IdStr(JsonElement el, string name)
        {
            if (el.ValueKind != JsonValueKind.Object || !el.TryGetProperty(name, out var v)) return "";
            return v.ValueKind switch
            {
                JsonValueKind.String => SafeString(v),
                JsonValueKind.Number => v.GetRawText(),
                _ => "",
            };
        }

        private static string SafeString(JsonElement v)
        {
            if (v.ValueKind != JsonValueKind.String) return "";
            try { return v.GetString() ?? ""; }
            catch (InvalidOperationException) { return ""; }
        }

        internal static object? ToClr(JsonElement v) => v.ValueKind switch
        {
            JsonValueKind.True => true,
            JsonValueKind.False => false,
            JsonValueKind.Number => v.TryGetInt64(out var l) ? l : v.TryGetDouble(out var d) ? d : v.GetRawText(),
            JsonValueKind.String => SafeString(v),
            JsonValueKind.Null or JsonValueKind.Undefined => null,
            _ => v.GetRawText(),
        };
    }
}
