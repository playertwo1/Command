using System;
using System.Collections.Generic;
using System.Globalization;
using System.IO;
using System.IO.Compression;
using System.Linq;
using System.Text;
using System.Text.Json;
using Command.Models;

namespace Command.Services
{
    /// <summary>
    /// Importa arquivos exportados do Bitfocus Companion (.companionconfig em JSON puro ou gzip)
    /// convertendo páginas não vazias em perfis do Command, preservando grade, rótulos, cores,
    /// ícones (até 2 MB) e ações suportadas, registrando ações não suportadas em SkippedActions.
    /// </summary>
    public static class CompanionProfileImporter
    {
        public const long MaxDecompressedBytes = BackupService.MaxSize; // 50 MB
        public const int MaxIconBytes = 2 * 1024 * 1024; // 2 MB

        private static readonly JsonSerializerOptions JsonOptions = new()
        {
            PropertyNamingPolicy = JsonNamingPolicy.CamelCase,
            PropertyNameCaseInsensitive = true,
        };

        /// <summary>Descomprime um stream gzip aplicando limite estrito de 50 MB.</summary>
        public static byte[] DecompressGzipBounded(Stream gzipStream, long maxBytes = MaxDecompressedBytes)
        {
            ArgumentNullException.ThrowIfNull(gzipStream);
            using var gzip = new GZipStream(gzipStream, CompressionMode.Decompress, leaveOpen: true);
            using var output = new MemoryStream();
            var buffer = new byte[16 * 1024];
            long total = 0;
            int read;
            while ((read = gzip.Read(buffer, 0, buffer.Length)) > 0)
            {
                total += read;
                if (total > maxBytes)
                    throw new InvalidDataException("Arquivo Companion descomprimido excede o limite máximo de 50 MB.");
                output.Write(buffer, 0, read);
            }
            return output.ToArray();
        }

        /// <summary>Detecta se um payload de texto parece ser YAML (ex.: Companion v4+ YAML).</summary>
        public static bool LooksLikeYaml(ReadOnlySpan<byte> payload)
        {
            var trimmed = TrimUtf8BomAndWhitespace(payload);
            if (trimmed.IsEmpty || trimmed[0] == (byte)'{' || trimmed[0] == (byte)'[')
                return false;

            var previewLen = Math.Min(trimmed.Length, 256);
            var preview = Encoding.UTF8.GetString(trimmed.Slice(0, previewLen));
            var firstLine = preview.Split('\n', 2)[0].Trim();
            if (firstLine == "---")
                return true;

            return preview.StartsWith("version:", StringComparison.OrdinalIgnoreCase) ||
                   preview.StartsWith("type:", StringComparison.OrdinalIgnoreCase) ||
                   preview.StartsWith("pages:", StringComparison.OrdinalIgnoreCase) ||
                   preview.StartsWith("page:", StringComparison.OrdinalIgnoreCase) ||
                   preview.StartsWith("controls:", StringComparison.OrdinalIgnoreCase);
        }

        /// <summary>Detecta se o payload começa com objeto JSON ('{') após BOM/espaços.</summary>
        public static bool LooksLikeJsonObject(ReadOnlySpan<byte> payload)
        {
            var trimmed = TrimUtf8BomAndWhitespace(payload);
            return !trimmed.IsEmpty && trimmed[0] == (byte)'{';
        }

        /// <summary>Lê e converte um payload JSON do Bitfocus Companion.</summary>
        public static BackupReadResult ReadJson(ReadOnlyMemory<byte> jsonPayload)
        {
            if (jsonPayload.Length > MaxDecompressedBytes)
                throw new InvalidDataException("Arquivo Companion excede o limite máximo de 50 MB.");

            if (LooksLikeYaml(jsonPayload.Span))
                throw new InvalidDataException("Exportação Companion em YAML não é suportada; exporte no formato JSON (.companionconfig).");

            JsonDocument doc;
            try
            {
                doc = JsonDocument.Parse(jsonPayload);
            }
            catch (JsonException ex)
            {
                throw new InvalidDataException("Arquivo Companion JSON inválido ou corrompido.", ex);
            }

            using (doc)
            {
                return ParseDocument(doc.RootElement);
            }
        }

        private static BackupReadResult ParseDocument(JsonElement root)
        {
            if (root.ValueKind != JsonValueKind.Object)
                throw new InvalidDataException("Arquivo Companion inválido: objeto JSON esperado na raiz.");

            var exportType = GetString(root, "type")?.ToLowerInvariant();
            var hasPages = root.TryGetProperty("pages", out var pagesEl) && pagesEl.ValueKind == JsonValueKind.Object;
            var hasSinglePage = root.TryGetProperty("page", out var singlePageEl) && singlePageEl.ValueKind == JsonValueKind.Object;
            var hasTopControls = root.TryGetProperty("controls", out var topControlsEl) && topControlsEl.ValueKind == JsonValueKind.Object;

            if (!hasPages && !hasSinglePage && !hasTopControls)
                throw new InvalidDataException("O arquivo JSON não é uma exportação válida do Bitfocus Companion.");

            var result = new BackupReadResult { Format = "companion" };
            var pageEntries = new List<ParsedPage>();

            if (exportType == "page" || (!hasPages && hasSinglePage))
            {
                var pageObj = hasSinglePage ? singlePageEl : root;
                var pageName = GetString(pageObj, "name") ?? GetString(root, "name") ?? "Companion Page 1";
                var controls = CollectPageControls(pageObj, topControlsEl, hasTopControls, pageKey: "1", isSinglePage: true);
                pageEntries.Add(new ParsedPage("1", pageName, ExtractGridSize(pageObj, root), controls));
            }
            else if (hasPages)
            {
                foreach (var pageProp in pagesEl.EnumerateObject())
                {
                    if (pageProp.Value.ValueKind != JsonValueKind.Object)
                        continue;

                    var pageKey = pageProp.Name;
                    var pageObj = pageProp.Value;
                    var pageName = GetString(pageObj, "name") ?? $"Companion Page {pageKey}";
                    var controls = CollectPageControls(pageObj, topControlsEl, hasTopControls, pageKey: pageKey, isSinglePage: false);
                    pageEntries.Add(new ParsedPage(pageKey, pageName, ExtractGridSize(pageObj, root), controls));
                }
            }
            else if (hasTopControls)
            {
                var pageName = GetString(root, "name") ?? "Companion Page 1";
                var controls = CollectPageControls(root, topControlsEl, hasTopControls: true, pageKey: "1", isSinglePage: true);
                pageEntries.Add(new ParsedPage("1", pageName, ExtractGridSize(root, root), controls));
            }

            // Pre-assign safe Command profile IDs for all non-empty pages so internal set_page actions resolve cleanly.
            var pageKeyToProfileId = new Dictionary<string, string>(StringComparer.OrdinalIgnoreCase);
            var nonEmptyPages = new List<ParsedPage>();
            int seq = 0;
            foreach (var page in pageEntries)
            {
                if (page.Controls.Count == 0)
                    continue;

                seq++;
                var profileId = BuildSafeProfileId(page.PageKey, page.Name, seq);
                pageKeyToProfileId[page.PageKey] = profileId;
                nonEmptyPages.Add(page);
            }

            foreach (var page in nonEmptyPages)
            {
                var profileId = pageKeyToProfileId[page.PageKey];
                var (rows, cols) = ResolveGridDimensions(page.GridSize, page.Controls);
                var profile = new DeckProfile
                {
                    Id = profileId,
                    Name = page.Name,
                    Rows = rows,
                    Columns = cols,
                    Buttons = new List<DeckButton>(),
                };

                int btnIndex = 0;
                foreach (var ctrl in page.Controls)
                {
                    btnIndex++;
                    var converted = ConvertControl(ctrl, profile, btnIndex, pageKeyToProfileId, result);
                    if (converted != null)
                    {
                        profile.Buttons.Add(converted);
                        result.ConvertedButtons++;
                    }
                }

                // Skip pages whose controls all turned out empty (no label, icon, or mapped action).
                if (profile.Buttons.Count > 0)
                    result.Profiles.Add(profile);
            }

            if (result.Profiles.Count == 0)
                throw new InvalidDataException("Arquivo Companion não contém páginas com botões válidos.");

            return result;
        }

        private static List<ParsedControl> CollectPageControls(
            JsonElement pageObj,
            JsonElement topControlsEl,
            bool hasTopControls,
            string pageKey,
            bool isSinglePage)
        {
            var list = new List<ParsedControl>();

            // Format A: page.controls["row"]["col"] = { type, style, steps, ... }
            if (pageObj.TryGetProperty("controls", out var pageControls) && pageControls.ValueKind == JsonValueKind.Object)
            {
                foreach (var rowProp in pageControls.EnumerateObject())
                {
                    if (int.TryParse(rowProp.Name, NumberStyles.Integer, CultureInfo.InvariantCulture, out var rowIdx) &&
                        rowProp.Value.ValueKind == JsonValueKind.Object)
                    {
                        foreach (var colProp in rowProp.Value.EnumerateObject())
                        {
                            if (int.TryParse(colProp.Name, NumberStyles.Integer, CultureInfo.InvariantCulture, out var colIdx) &&
                                colProp.Value.ValueKind == JsonValueKind.Object)
                            {
                                list.Add(new ParsedControl(rowIdx, colIdx, colProp.Value));
                            }
                        }
                    }
                    else if (TryParseLocationKey(rowProp.Name, out var parsedPage, out var r, out var c) &&
                             rowProp.Value.ValueKind == JsonValueKind.Object &&
                             (isSinglePage || string.Equals(parsedPage, pageKey, StringComparison.OrdinalIgnoreCase)))
                    {
                        list.Add(new ParsedControl(r, c, rowProp.Value));
                    }
                }
            }

            // Format B: top-level controls["page/row/col"] or controls["bank:page/row/col"]
            if (list.Count == 0 && hasTopControls)
            {
                foreach (var ctrlProp in topControlsEl.EnumerateObject())
                {
                    if (ctrlProp.Value.ValueKind != JsonValueKind.Object)
                        continue;

                    if (TryParseLocationKey(ctrlProp.Name, out var parsedPage, out var r, out var c))
                    {
                        if (isSinglePage || string.Equals(parsedPage, pageKey, StringComparison.OrdinalIgnoreCase))
                            list.Add(new ParsedControl(r, c, ctrlProp.Value));
                    }
                }
            }

            return list;
        }

        private static bool TryParseLocationKey(string key, out string pageKey, out int row, out int col)
        {
            pageKey = "1";
            row = 0;
            col = 0;
            if (string.IsNullOrWhiteSpace(key))
                return false;

            var normalized = key;
            var colonIdx = normalized.IndexOf(':');
            if (colonIdx >= 0 && colonIdx + 1 < normalized.Length)
                normalized = normalized[(colonIdx + 1)..];

            var parts = normalized.Split('/');
            if (parts.Length == 3 &&
                int.TryParse(parts[1], NumberStyles.Integer, CultureInfo.InvariantCulture, out row) &&
                int.TryParse(parts[2], NumberStyles.Integer, CultureInfo.InvariantCulture, out col))
            {
                pageKey = parts[0];
                return true;
            }

            if (parts.Length == 2 &&
                int.TryParse(parts[0], NumberStyles.Integer, CultureInfo.InvariantCulture, out row) &&
                int.TryParse(parts[1], NumberStyles.Integer, CultureInfo.InvariantCulture, out col))
            {
                pageKey = "1";
                return true;
            }

            return false;
        }

        private static (int Rows, int Cols)? ExtractGridSize(JsonElement pageObj, JsonElement root)
        {
            JsonElement gridEl;
            if (pageObj.TryGetProperty("gridSize", out gridEl) && gridEl.ValueKind == JsonValueKind.Object)
                return ParseGridSizeObject(gridEl);
            if (root.TryGetProperty("gridSize", out gridEl) && gridEl.ValueKind == JsonValueKind.Object)
                return ParseGridSizeObject(gridEl);

            var rows = GetIntNullable(pageObj, "rows");
            var cols = GetIntNullable(pageObj, "columns", "cols");
            if (rows.HasValue && cols.HasValue)
                return (Math.Clamp(rows.Value, 1, 8), Math.Clamp(cols.Value, 1, 8));

            return null;
        }

        private static (int Rows, int Cols)? ParseGridSizeObject(JsonElement gridEl)
        {
            var minRow = GetIntNullable(gridEl, "minRow") ?? 0;
            var maxRow = GetIntNullable(gridEl, "maxRow");
            var minCol = GetIntNullable(gridEl, "minColumn", "minCol") ?? 0;
            var maxCol = GetIntNullable(gridEl, "maxColumn", "maxCol");

            if (maxRow.HasValue && maxCol.HasValue)
            {
                int rows = Math.Clamp(maxRow.Value - minRow + 1, 1, 8);
                int cols = Math.Clamp(maxCol.Value - minCol + 1, 1, 8);
                return (rows, cols);
            }
            return null;
        }

        private static (int Rows, int Cols) ResolveGridDimensions((int Rows, int Cols)? explicitGrid, List<ParsedControl> controls)
        {
            if (explicitGrid.HasValue)
                return explicitGrid.Value;

            int maxRow = 2; // minimum 3 rows default
            int maxCol = 4; // minimum 5 cols default
            foreach (var c in controls)
            {
                if (c.Row > maxRow) maxRow = c.Row;
                if (c.Col > maxCol) maxCol = c.Col;
            }

            return (Math.Clamp(maxRow + 1, 1, 8), Math.Clamp(maxCol + 1, 1, 8));
        }

        private static DeckButton? ConvertControl(
            ParsedControl ctrl,
            DeckProfile profile,
            int index,
            Dictionary<string, string> pageKeyToProfileId,
            BackupReadResult result)
        {
            var el = ctrl.Element;
            int row = Math.Clamp(ctrl.Row, 0, profile.Rows - 1);
            int col = Math.Clamp(ctrl.Col, 0, profile.Columns - 1);

            string? label = null;
            string? bgColor = null;
            string? iconData = null;

            if (el.TryGetProperty("style", out var styleEl) && styleEl.ValueKind == JsonValueKind.Object)
            {
                label = GetString(styleEl, "text", "label", "title");
                bgColor = ExtractColorHex(styleEl, "bgcolor", "backgroundColor", "color");
                iconData = ExtractIconDataUrl(styleEl);
            }
            else
            {
                label = GetString(el, "text", "label", "title");
                bgColor = ExtractColorHex(el, "bgcolor", "backgroundColor");
                iconData = ExtractIconDataUrl(el);
            }

            var rawActions = ExtractRawActions(el);
            var mappedSteps = new List<DeckAction>();
            foreach (var actionEl in rawActions)
            {
                var mapped = MapAction(actionEl, pageKeyToProfileId, out var rawType);
                if (mapped != null)
                {
                    mappedSteps.Add(mapped);
                }
                else
                {
                    result.SkippedActions.Add(new SkippedImportItem
                    {
                        ProfileName = profile.Name,
                        ButtonLabel = label ?? $"({row},{col})",
                        ActionType = rawType ?? "companion.unknown",
                        Reason = "unsupported_companion_action",
                    });
                }
            }

            DeckAction? finalAction = null;
            if (mappedSteps.Count == 1)
            {
                finalAction = mappedSteps[0];
            }
            else if (mappedSteps.Count > 1)
            {
                var stepsPayload = mappedSteps.Select(s => new
                {
                    type = s.Type,
                    parameters = s.Parameters,
                }).ToList();
                finalAction = new DeckAction
                {
                    Type = "multi",
                    Parameters = new Dictionary<string, string>
                    {
                        ["steps"] = JsonSerializer.Serialize(stepsPayload, JsonOptions),
                    },
                };
            }

            if (finalAction == null && string.IsNullOrWhiteSpace(label) && string.IsNullOrWhiteSpace(iconData))
                return null;

            return new DeckButton
            {
                Id = $"{profile.Id}_b{index}",
                Row = row,
                Column = col,
                Label = label,
                BackgroundColor = bgColor,
                IconBase64 = iconData,
                Action = finalAction,
            };
        }

        private static List<JsonElement> ExtractRawActions(JsonElement controlEl)
        {
            var actions = new List<JsonElement>();

            // Companion v3: steps["0"].action_sets.down
            if (controlEl.TryGetProperty("steps", out var stepsEl) && stepsEl.ValueKind == JsonValueKind.Object)
            {
                foreach (var stepProp in stepsEl.EnumerateObject())
                {
                    if (stepProp.Value.ValueKind != JsonValueKind.Object)
                        continue;

                    if (stepProp.Value.TryGetProperty("action_sets", out var setsEl) && setsEl.ValueKind == JsonValueKind.Object)
                    {
                        CollectActionsFromSet(setsEl, "down", actions);
                        if (actions.Count == 0)
                            CollectActionsFromSet(setsEl, "up", actions);
                    }
                    if (actions.Count > 0)
                        break;
                }
            }

            // Companion v2 / simplified: action_sets.down or actions[]
            if (actions.Count == 0 && controlEl.TryGetProperty("action_sets", out var directSets) && directSets.ValueKind == JsonValueKind.Object)
            {
                CollectActionsFromSet(directSets, "down", actions);
                if (actions.Count == 0)
                    CollectActionsFromSet(directSets, "up", actions);
            }

            if (actions.Count == 0 && controlEl.TryGetProperty("actions", out var directActions) && directActions.ValueKind == JsonValueKind.Array)
            {
                foreach (var item in directActions.EnumerateArray())
                {
                    if (item.ValueKind == JsonValueKind.Object)
                        actions.Add(item);
                }
            }

            return actions;
        }

        private static void CollectActionsFromSet(JsonElement actionSets, string setName, List<JsonElement> dest)
        {
            if (!actionSets.TryGetProperty(setName, out var arr) || arr.ValueKind != JsonValueKind.Array)
                return;

            foreach (var item in arr.EnumerateArray())
            {
                if (item.ValueKind == JsonValueKind.Object)
                    dest.Add(item);
            }
        }

        private static DeckAction? MapAction(
            JsonElement actionEl,
            Dictionary<string, string> pageKeyToProfileId,
            out string? rawType)
        {
            var instanceId = GetString(actionEl, "instance", "connectionId", "module") ?? "";
            var definitionId = GetString(actionEl, "definitionId", "action", "actionId", "type") ?? "unknown";
            rawType = string.IsNullOrWhiteSpace(instanceId)
                ? definitionId
                : $"{instanceId}:{definitionId}";

            var lower = rawType.ToLowerInvariant();
            var opts = ExtractOptions(actionEl);

            // Internal page switching
            if (lower.Contains("internal", StringComparison.Ordinal) ||
                lower.Contains("set_page", StringComparison.Ordinal) ||
                lower.Contains("page_", StringComparison.Ordinal))
            {
                if (lower.Contains("page_up", StringComparison.Ordinal) || lower.Contains("next", StringComparison.Ordinal))
                {
                    return new DeckAction
                    {
                        Type = "page_next",
                        Parameters = new Dictionary<string, string>(),
                    };
                }
                if (lower.Contains("page_down", StringComparison.Ordinal) || lower.Contains("prev", StringComparison.Ordinal))
                {
                    return new DeckAction
                    {
                        Type = "page_prev",
                        Parameters = new Dictionary<string, string>(),
                    };
                }
                var pageTarget = GetOpt(opts, "page", "page_from_variable", "targetPage");
                if (!string.IsNullOrWhiteSpace(pageTarget))
                {
                    if (pageKeyToProfileId.TryGetValue(pageTarget, out var profileId))
                    {
                        return new DeckAction
                        {
                            Type = "switch_profile",
                            Parameters = new Dictionary<string, string> { ["profileId"] = profileId },
                        };
                    }
                    return new DeckAction
                    {
                        Type = "page_goto",
                        Parameters = new Dictionary<string, string> { ["page"] = pageTarget },
                    };
                }
            }

            // OBS actions
            if (lower.Contains("obs", StringComparison.Ordinal) ||
                lower.Contains("setcurrentprogramscene", StringComparison.Ordinal) ||
                lower.Contains("togglerecord", StringComparison.Ordinal) ||
                lower.Contains("togglestream", StringComparison.Ordinal))
            {
                var parameters = new Dictionary<string, string>();
                if (lower.Contains("scene", StringComparison.Ordinal))
                {
                    parameters["command"] = "set_scene";
                    var scene = GetOpt(opts, "scene", "sceneName", "custom_scene");
                    if (!string.IsNullOrWhiteSpace(scene)) parameters["scene"] = scene;
                }
                else if (lower.Contains("record", StringComparison.Ordinal))
                {
                    parameters["command"] = "toggle_record";
                }
                else if (lower.Contains("stream", StringComparison.Ordinal))
                {
                    parameters["command"] = "toggle_stream";
                }
                else if (lower.Contains("mute", StringComparison.Ordinal))
                {
                    parameters["command"] = "toggle_mute";
                    var source = GetOpt(opts, "source", "sourceName", "inputName");
                    if (!string.IsNullOrWhiteSpace(source)) parameters["source"] = source;
                }

                if (parameters.Count > 0)
                    return new DeckAction { Type = "obs", Parameters = parameters };
            }

            // HTTP / generic-http / webhook
            if (lower.Contains("http", StringComparison.Ordinal) || lower.Contains("webhook", StringComparison.Ordinal))
            {
                var url = GetOpt(opts, "url", "uri", "endpoint");
                if (!string.IsNullOrWhiteSpace(url))
                {
                    var method = GetOpt(opts, "method");
                    if (string.IsNullOrWhiteSpace(method))
                    {
                        if (lower.Contains("get", StringComparison.Ordinal)) method = "GET";
                        else if (lower.Contains("put", StringComparison.Ordinal)) method = "PUT";
                        else if (lower.Contains("delete", StringComparison.Ordinal)) method = "DELETE";
                        else method = "POST";
                    }

                    var parameters = new Dictionary<string, string>
                    {
                        ["url"] = url,
                        ["method"] = method.ToUpperInvariant(),
                    };
                    var body = GetOpt(opts, "body", "payload");
                    if (!string.IsNullOrWhiteSpace(body)) parameters["body"] = body;
                    return new DeckAction { Type = "http", Parameters = parameters };
                }
            }

            // Hotkey / keyboard
            if (lower.Contains("hotkey", StringComparison.Ordinal) ||
                lower.Contains("keypress", StringComparison.Ordinal) ||
                lower.Contains("keyboard", StringComparison.Ordinal))
            {
                var keys = GetOpt(opts, "keys", "hotkey", "key", "shortcut");
                if (!string.IsNullOrWhiteSpace(keys))
                {
                    return new DeckAction
                    {
                        Type = "hotkey",
                        Parameters = new Dictionary<string, string> { ["keys"] = keys },
                    };
                }
            }

            // Media / volume
            if (lower.Contains("media", StringComparison.Ordinal) || lower.Contains("volume", StringComparison.Ordinal))
            {
                string? op = null;
                if (lower.Contains("play_pause", StringComparison.Ordinal) || lower.Contains("playpause", StringComparison.Ordinal)) op = "play_pause";
                else if (lower.Contains("next", StringComparison.Ordinal)) op = "next";
                else if (lower.Contains("prev", StringComparison.Ordinal)) op = "prev";
                else if (lower.Contains("stop", StringComparison.Ordinal)) op = "stop";
                else if (lower.Contains("mute", StringComparison.Ordinal)) op = "mute";
                else if (lower.Contains("up", StringComparison.Ordinal)) op = "vol_up";
                else if (lower.Contains("down", StringComparison.Ordinal)) op = "vol_down";
                else op = GetOpt(opts, "command", "operation", "action");

                if (!string.IsNullOrWhiteSpace(op))
                {
                    return new DeckAction
                    {
                        Type = "media",
                        Parameters = new Dictionary<string, string> { ["command"] = op },
                    };
                }
            }

            // Open URL
            if (lower.Contains("open_url", StringComparison.Ordinal) || lower.Contains("website", StringComparison.Ordinal))
            {
                var url = GetOpt(opts, "url", "uri", "link");
                if (!string.IsNullOrWhiteSpace(url))
                {
                    return new DeckAction
                    {
                        Type = "open_url",
                        Parameters = new Dictionary<string, string> { ["url"] = url },
                    };
                }
            }

            // Launch app
            if (lower.Contains("launch", StringComparison.Ordinal) || lower.Contains("open_app", StringComparison.Ordinal))
            {
                var path = GetOpt(opts, "path", "executable", "application");
                if (!string.IsNullOrWhiteSpace(path))
                {
                    var parameters = new Dictionary<string, string> { ["path"] = path };
                    var args = GetOpt(opts, "args", "arguments");
                    if (!string.IsNullOrWhiteSpace(args)) parameters["arguments"] = args;
                    return new DeckAction { Type = "launch_app", Parameters = parameters };
                }
            }

            return null;
        }

        private static Dictionary<string, string> ExtractOptions(JsonElement actionEl)
        {
            var result = new Dictionary<string, string>(StringComparer.OrdinalIgnoreCase);
            if (actionEl.TryGetProperty("options", out var optionsEl) && optionsEl.ValueKind == JsonValueKind.Object)
                CopyFlatProperties(optionsEl, result);
            if (actionEl.TryGetProperty("parameters", out var paramsEl) && paramsEl.ValueKind == JsonValueKind.Object)
                CopyFlatProperties(paramsEl, result);
            CopyFlatProperties(actionEl, result, overwrite: false);
            return result;
        }

        private static void CopyFlatProperties(JsonElement obj, Dictionary<string, string> dest, bool overwrite = true)
        {
            if (obj.ValueKind != JsonValueKind.Object) return;
            foreach (var prop in obj.EnumerateObject())
            {
                if (!overwrite && dest.ContainsKey(prop.Name)) continue;
                switch (prop.Value.ValueKind)
                {
                    case JsonValueKind.String:
                        var s = prop.Value.GetString();
                        if (s != null) dest[prop.Name] = s;
                        break;
                    case JsonValueKind.Number:
                        dest[prop.Name] = prop.Value.GetRawText();
                        break;
                    case JsonValueKind.True:
                        dest[prop.Name] = "true";
                        break;
                    case JsonValueKind.False:
                        dest[prop.Name] = "false";
                        break;
                }
            }
        }

        private static string? ExtractColorHex(JsonElement obj, params string[] names)
        {
            foreach (var name in names)
            {
                if (!obj.TryGetProperty(name, out var prop))
                    continue;

                if (prop.ValueKind == JsonValueKind.Number && prop.TryGetInt32(out var rgb))
                {
                    int masked = rgb & 0xFFFFFF;
                    return $"#{masked:X6}";
                }

                if (prop.ValueKind == JsonValueKind.String)
                {
                    var raw = prop.GetString()?.Trim();
                    if (!string.IsNullOrWhiteSpace(raw))
                        return raw;
                }
            }
            return null;
        }

        private static string? ExtractIconDataUrl(JsonElement obj)
        {
            var raw = GetString(obj, "png64", "icon", "iconBase64");
            if (string.IsNullOrWhiteSpace(raw))
                return null;

            if (raw.StartsWith("data:image/", StringComparison.OrdinalIgnoreCase))
            {
                var commaIdx = raw.IndexOf(',');
                if (commaIdx < 0) return null;
                var b64Part = raw[(commaIdx + 1)..];
                if (EstimateDecodedBytes(b64Part) > MaxIconBytes)
                    return null;
                return raw;
            }

            if (EstimateDecodedBytes(raw) > MaxIconBytes)
                return null;

            try
            {
                var decoded = Convert.FromBase64String(raw);
                if (decoded.Length == 0 || decoded.Length > MaxIconBytes)
                    return null;
                return $"data:image/png;base64,{raw}";
            }
            catch (FormatException)
            {
                return null;
            }
        }

        private static int EstimateDecodedBytes(string base64) => (base64.Length * 3) / 4;

        private static ReadOnlySpan<byte> TrimUtf8BomAndWhitespace(ReadOnlySpan<byte> data)
        {
            int offset = 0;
            if (data.Length >= 3 && data[0] == 0xEF && data[1] == 0xBB && data[2] == 0xBF)
                offset = 3;

            while (offset < data.Length && (data[offset] == (byte)' ' || data[offset] == (byte)'\t' || data[offset] == (byte)'\r' || data[offset] == (byte)'\n'))
                offset++;

            return data.Slice(offset);
        }

        private static string BuildSafeProfileId(string pageKey, string pageName, int seq)
        {
            var sb = new StringBuilder("companion_p");
            foreach (var c in pageKey.ToLowerInvariant())
            {
                if (char.IsAsciiLetterOrDigit(c))
                    sb.Append(c);
            }
            if (sb.Length == "companion_p".Length)
                sb.Append(seq);

            if (!string.IsNullOrWhiteSpace(pageName))
            {
                sb.Append('_');
                foreach (var c in pageName.ToLowerInvariant())
                {
                    if (char.IsAsciiLetterOrDigit(c) || c == '_' || c == '-')
                        sb.Append(c);
                    else if (sb[^1] != '_')
                        sb.Append('_');
                    if (sb.Length >= 48) break;
                }
            }

            var candidate = sb.ToString().TrimEnd('_');
            return StreamDeckConfigService.IsValidProfileId(candidate)
                ? candidate
                : $"companion_page_{seq}";
        }

        private static string? GetOpt(Dictionary<string, string> opts, params string[] keys)
        {
            foreach (var key in keys)
            {
                if (opts.TryGetValue(key, out var val) && !string.IsNullOrWhiteSpace(val))
                    return val.Trim();
            }
            return null;
        }

        private static string? GetString(JsonElement obj, params string[] names)
        {
            foreach (var name in names)
            {
                if (obj.TryGetProperty(name, out var prop) && prop.ValueKind == JsonValueKind.String)
                {
                    var val = prop.GetString();
                    if (!string.IsNullOrWhiteSpace(val))
                        return val.Trim();
                }
            }
            return null;
        }

        private static int? GetIntNullable(JsonElement obj, params string[] names)
        {
            foreach (var name in names)
            {
                if (!obj.TryGetProperty(name, out var prop))
                    continue;
                if (prop.ValueKind == JsonValueKind.Number && prop.TryGetInt32(out var n))
                    return n;
                if (prop.ValueKind == JsonValueKind.String &&
                    int.TryParse(prop.GetString(), NumberStyles.Integer, CultureInfo.InvariantCulture, out var parsed))
                    return parsed;
            }
            return null;
        }

        private sealed record ParsedPage(
            string PageKey,
            string Name,
            (int Rows, int Cols)? GridSize,
            List<ParsedControl> Controls);

        private sealed record ParsedControl(int Row, int Col, JsonElement Element);
    }
}
