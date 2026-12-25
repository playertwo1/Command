using System;
using System.Collections.Generic;
using System.Linq;
using System.Threading;
using System.Threading.Tasks;
using Command.Hubs;
using Microsoft.AspNetCore.SignalR;
using Microsoft.Extensions.Logging;

namespace Command.Services.Sliders
{
    public sealed class SliderService
    {
        private readonly IReadOnlyList<ISliderTargetAdapter> _orderedAdapters;
        private readonly Dictionary<string, ISliderTargetAdapter> _adapters;
        private readonly SliderWriteThrottler _throttler;
        private readonly IHubContext<DeckHub> _hubContext;
        private readonly ILogger<SliderService> _logger;

        public SliderService(
            IEnumerable<ISliderTargetAdapter> adapters,
            SliderWriteThrottler throttler,
            IHubContext<DeckHub> hubContext,
            ILogger<SliderService> logger)
        {
            _orderedAdapters = adapters.ToList();
            _adapters = _orderedAdapters.ToDictionary(a => a.TargetId, StringComparer.OrdinalIgnoreCase);
            _throttler = throttler;
            _hubContext = hubContext;
            _logger = logger;
        }

        public async Task<IReadOnlyList<SliderTargetCategoryDto>> GetTargetsAsync(CancellationToken ct = default)
        {
            ct.ThrowIfCancellationRequested();

            var tasks = new Task<SliderTargetCategoryDto>[_orderedAdapters.Count];
            for (int i = 0; i < _orderedAdapters.Count; i++)
            {
                tasks[i] = LoadCategoryAsync(_orderedAdapters[i], ct);
            }

            return await Task.WhenAll(tasks).ConfigureAwait(false);
        }

        private async Task<SliderTargetCategoryDto> LoadCategoryAsync(ISliderTargetAdapter adapter, CancellationToken ct)
        {
            IReadOnlyList<SliderTargetItemDto> items = Array.Empty<SliderTargetItemDto>();
            bool available = adapter.IsAvailable;
            if (available)
            {
                try
                {
                    items = await adapter.ListItemsAsync(ct).ConfigureAwait(false);
                }
                catch (OperationCanceledException) when (ct.IsCancellationRequested)
                {
                    throw;
                }
#pragma warning disable CA1031 // Isolate individual adapter enumeration errors so other slider targets remain listed
                catch (Exception ex)
                {
                    _logger.LogWarning(ex, "Slider: falha ao listar itens do alvo {Target}", adapter.TargetId);
                    available = false;
                    items = Array.Empty<SliderTargetItemDto>();
                }
#pragma warning restore CA1031
            }

            return new SliderTargetCategoryDto
            {
                Target = adapter.TargetId,
                Label = adapter.Label,
                Min = adapter.Min,
                Max = adapter.Max,
                Step = adapter.Step,
                Unit = adapter.Unit,
                Available = available,
                Items = items,
            };
        }

        public async Task<SliderValueDto> GetValueAsync(string target, string entityId, CancellationToken ct = default)
        {
            var adapter = ResolveAdapter(target);
            var cleanEntityId = ValidateEntityId(entityId);
            return await adapter.GetValueAsync(cleanEntityId, ct).ConfigureAwait(false);
        }

        public async Task<SliderValueDto> SetValueAsync(string target, string entityId, double value, CancellationToken ct = default)
        {
            var adapter = ResolveAdapter(target);
            var cleanEntityId = ValidateEntityId(entityId);
            if (!double.IsFinite(value))
            {
                throw new SliderTargetInvalidException("invalid_value", "Slider value must be a finite number.");
            }

            var key = $"{adapter.TargetId}:{cleanEntityId}";
            var (executed, result) = await _throttler.ExecuteAsync(
                key,
                adapter.MinWriteInterval,
                token => adapter.SetValueAsync(cleanEntityId, value, token),
                ct).ConfigureAwait(false);

            if (!executed || result == null)
            {
                return new SliderValueDto
                {
                    Target = adapter.TargetId,
                    EntityId = cleanEntityId,
                    Value = Math.Clamp(value, adapter.Min, adapter.Max),
                    Min = adapter.Min,
                    Max = adapter.Max,
                    Step = adapter.Step,
                    Unit = adapter.Unit,
                    Available = true,
                    Throttled = true,
                    UpdatedAtUtc = DateTime.UtcNow,
                };
            }

            await BroadcastValueAsync(result).ConfigureAwait(false);
            return result;
        }

        private ISliderTargetAdapter ResolveAdapter(string target)
        {
            if (string.IsNullOrWhiteSpace(target))
            {
                throw new SliderTargetInvalidException("invalid_target", "Slider target is required.");
            }

            if (!_adapters.TryGetValue(target.Trim(), out var adapter))
            {
                throw new SliderTargetInvalidException("unknown_target", $"Unknown slider target '{target}'.");
            }

            return adapter;
        }

        private static string ValidateEntityId(string entityId)
        {
            if (string.IsNullOrWhiteSpace(entityId))
            {
                throw new SliderTargetInvalidException("invalid_entity", "Slider entityId is required.");
            }

            return entityId.Trim();
        }

        private async Task BroadcastValueAsync(SliderValueDto value)
        {
            try
            {
                await _hubContext.Clients.All.SendAsync(DeckHub.SliderValueEvent, value).ConfigureAwait(false);
            }
#pragma warning disable CA1031 // Best-effort SignalR broadcast must not fail slider HTTP writes
            catch (Exception ex)
            {
                _logger.LogDebug(ex, "Slider: falha ao transmitir {Event} para {Target}/{EntityId}",
                    DeckHub.SliderValueEvent, value.Target, value.EntityId);
            }
#pragma warning restore CA1031
        }
    }
}
