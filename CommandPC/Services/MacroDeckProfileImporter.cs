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
    /// Converte arquivos exportados do Macro Deck (.zip / .macrodeck) em perfis do Command,
    /// preservando grade, pastas, rótulos, ícones (até 2 MB) e ações principais,
    /// registrando plugins não suportados em SkippedActions sem abortar a importação.
    /// </summary>
    public static class MacroDeckProfileImporter
    {
        private const long MaxTotalUncompressedBytes = BackupService.MaxSize; // 50 MB
        private const int MaxIconBytes = 2 * 1024 * 1024;
        private const int MaxJsonBytes = 8 * 1024 * 1024;

        private static readonly JsonSerializerOptions JsonOptions = new()
        {
            PropertyNamingPolicy = JsonNamingPolicy.CamelCase,
            PropertyNameCaseInsensitive = true,
        };

        /// <summary>Detecta se o ZIP possui estrutura de backup/perfil do Macro Deck.</summary>
        public static bool IsMacroDeckArchive(ZipArchive zip)
        {
            ArgumentNullException.ThrowIfNull(zip);
            foreach (var entry in zip.Entries)
            {
                var normalized = ElgatoProfileImporter.NormalizeEntryPath(entry.FullName);
                if (normalized == null || entry.FullName.EndsWith('/') || entry.FullName.EndsWith('\\'))
                    continue;

                if (normalized.EndsWith(".json", StringComparison.OrdinalIgnoreCase))
                {
                    var fileName = Path.GetFileName(normalized);
                    if (fileName.Equals("macrodeck.json", StringComparison.OrdinalIgnoreCase) ||
                        fileName.Equals("folders.json", StringComparison.OrdinalIgnoreCase))
                    {
                        return true;
                    }

                    if (fileName.Equals("profiles.json", StringComparison.OrdinalIgnoreCase) ||
                        fileName.Equals("profile.json", StringComparison.OrdinalIgnoreCase))
                    {
                        if (LooksLikeMacroDeckJson(entry))
                            return true;
                    }
                }
            }
            return false;
        }

        public static BackupReadResult Read(ZipArchive zip)
        {
            ArgumentNullException.ThrowIfNull(zip);

            var safeEntries = new Dictionary<string, ZipArchiveEntry>(StringComparer.OrdinalIgnoreCase);
            long totalLength = 0;

            foreach (var entry in zip.Entries)
            {
                var normalized = ElgatoProfileImporter.NormalizeEntryPath(entry.FullName);
                if (normalized == null)
                    throw new InvalidDataException("Arquivo Macro Deck contém caminhos inválidos.");

                totalLength += Math.Max(0, entry.Length);
                if (totalLength > MaxTotalUncompressedBytes)
                    throw new InvalidDataException("Arquivo Macro Deck excede o limite máximo de 50 MB.");

                if (!entry.FullName.EndsWith('/') && !entry.FullName.EndsWith('\\'))
                    safeEntries[normalized] = entry;
            }

            var rootEntry = FindPrimaryJsonEntry(safeEntries);
            if (rootEntry == null)
                throw new InvalidDataException("Não foi possível encontrar perfis válidos do Macro Deck no arquivo.");

            using var doc = ReadJsonDocument(rootEntry);
            var result = new BackupReadResult { Format = "macrodeck" };

            var folderElements = ExtractFolders(doc.RootElement);
            if (folderElements.Count == 0)
                throw new InvalidDataException("Arquivo Macro Deck não contém pastas ou botões.");

            // Pre-assign safe Command profile IDs for every Macro Deck folder ID so folder switches resolve cleanly.
            var folderIdToProfileId = new Dictionary<string, string>(StringComparer.OrdinalIgnoreCase);
            int seq = 0;
            foreach (var folder in folderElements)
            {
                seq++;
                var rawId = GetString(folder, "FolderId", "Id", "ProfileId") ?? $"folder_{seq}";
                var displayName = GetString(folder, "DisplayName", "Name") ?? $"Macro Deck {seq}";
                var profileId = BuildSafeProfileId(rawId, displayName, seq);
                folderIdToProfileId[rawId] = profileId;
            }

            seq = 0;
            foreach (var folder in folderElements)
            {
                seq++;
                var rawId = GetString(folder, "FolderId", "Id", "ProfileId") ?? $"folder_{seq}";
                var displayName = GetString(folder, "DisplayName", "Name") ?? $"Macro Deck {seq}";
                var profileId = folderIdToProfileId[rawId];

                int rows = Math.Clamp(GetInt(folder, 3, "Rows", "ButtonRows"), 1, 8);
                int cols = Math.Clamp(GetInt(folder, 5, "Columns", "Cols", "ButtonColumns"), 1, 8);

                var profile = new DeckProfile
                {
                    Id = profileId,
                    Name = displayName,
                    Rows = rows,
                    Columns = cols,
                    Buttons = new List<DeckButton>(),
                };

                if (TryGetArray(folder, out var buttonsArray, "ActionButtons", "Buttons"))
                {
                    int btnIndex = 0;
                    foreach (var btnEl in buttonsArray.EnumerateArray())
                    {
                        btnIndex++;
                        var converted = ConvertButton(btnEl, profile, btnIndex, folderIdToProfileId, safeEntries, result);
                        if (converted != null)
                        {
                            profile.Buttons.Add(converted);
                            result.ConvertedButtons++;
                        }
                    }
                }

                result.Profiles.Add(profile);
            }

            return result;
        }

        private static DeckButton? ConvertButton(
            JsonElement btnEl,
            DeckProfile profile,
            int index,
            Dictionary<string, string> folderIdToProfileId,
            Dictionary<string, ZipArchiveEntry> safeEntries,
            BackupReadResult result)
        {
            if (btnEl.ValueKind != JsonValueKind.Object) return null;

            int col = Math.Clamp(GetInt(btnEl, (index - 1) % profile.Columns, "Position_X", "Column", "Col", "X"), 0, profile.Columns - 1);
            int row = Math.Clamp(GetInt(btnEl, (index - 1) / profile.Columns, "Position_Y", "Row", "Y"), 0, profile.Rows - 1);

            var label = ExtractLabel(btnEl);
            var bgColor = GetString(btnEl, "BackColorHex", "BackgroundColorHex", "Color");
            var iconData = ExtractIconDataUrl(btnEl, safeEntries);

            var rawActions = new List<JsonElement>();
            if (TryGetArray(btnEl, out var actionsArr, "Actions", "EventListeners"))
            {
                foreach (var a in actionsArr.EnumerateArray())
                {
                    if (a.ValueKind == JsonValueKind.Object)
                        rawActions.Add(a);
                }
            }
            else if (btnEl.TryGetProperty("Action", out var singleAction) && singleAction.ValueKind == JsonValueKind.Object)
            {
                rawActions.Add(singleAction);
            }

            var mappedSteps = new List<DeckAction>();
            foreach (var actionEl in rawActions)
            {
                var mapped = MapAction(actionEl, folderIdToProfileId, out var rawType);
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
                        ActionType = rawType ?? "macrodeck.unknown",
                        Reason = "unsupported_macrodeck_plugin",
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
                BackgroundColor = string.IsNullOrWhiteSpace(bgColor) ? null : bgColor.Trim(),
                IconBase64 = iconData,
                Action = finalAction,
            };
        }

        private static DeckAction? MapAction(
            JsonElement actionEl,
            Dictionary<string, string> folderIdToProfileId,
            out string? rawType)
        {
            rawType = GetString(actionEl, "ActionType", "Type", "Name", "PluginActionId", "FullName") ?? "unknown";
            var lower = rawType.ToLowerInvariant();
            var cfg = ParseConfiguration(actionEl);

            // Folder switch
            if (lower.Contains("folder", StringComparison.Ordinal) || lower.Contains("profile", StringComparison.Ordinal))
            {
                var targetFolder = GetCfg(cfg, "folderId", "targetFolderId", "profileId", "folder");
                if (!string.IsNullOrWhiteSpace(targetFolder) &&
                    folderIdToProfileId.TryGetValue(targetFolder, out var mappedProfileId))
                {
                    return new DeckAction
                    {
                        Type = "switch_profile",
                        Parameters = new Dictionary<string, string> { ["profileId"] = mappedProfileId },
                    };
                }
            }

            // Hotkey
            if (lower.Contains("hotkey", StringComparison.Ordinal) ||
                lower.Contains("keypress", StringComparison.Ordinal) ||
                lower.Contains("presskey", StringComparison.Ordinal))
            {
                var keys = GetCfg(cfg, "keys", "hotkey", "shortcut", "key");
                if (!string.IsNullOrWhiteSpace(keys))
                {
                    return new DeckAction
                    {
                        Type = "hotkey",
                        Parameters = new Dictionary<string, string> { ["keys"] = keys },
                    };
                }
            }

            // Launch app
            if (lower.Contains("openapplication", StringComparison.Ordinal) ||
                lower.Contains("startapplication", StringComparison.Ordinal) ||
                lower.Contains("launchapp", StringComparison.Ordinal) ||
                lower.Contains("openfile", StringComparison.Ordinal))
            {
                var path = GetCfg(cfg, "path", "filePath", "application", "executable");
                if (!string.IsNullOrWhiteSpace(path))
                {
                    var parameters = new Dictionary<string, string> { ["path"] = path };
                    var args = GetCfg(cfg, "arguments", "args");
                    if (!string.IsNullOrWhiteSpace(args)) parameters["arguments"] = args;
                    return new DeckAction { Type = "launch_app", Parameters = parameters };
                }
            }

            // Open URL
            if (lower.Contains("openurl", StringComparison.Ordinal) ||
                lower.Contains("website", StringComparison.Ordinal))
            {
                var url = GetCfg(cfg, "url", "uri", "link");
                if (!string.IsNullOrWhiteSpace(url))
                {
                    return new DeckAction
                    {
                        Type = "open_url",
                        Parameters = new Dictionary<string, string> { ["url"] = url },
                    };
                }
            }

            // Media controls
            if (lower.Contains("media", StringComparison.Ordinal) || lower.Contains("volume", StringComparison.Ordinal))
            {
                string? op = null;
                if (lower.Contains("playpause", StringComparison.Ordinal) || lower.Contains("play_pause", StringComparison.Ordinal)) op = "play_pause";
                else if (lower.Contains("next", StringComparison.Ordinal)) op = "next";
                else if (lower.Contains("prev", StringComparison.Ordinal)) op = "prev";
                else if (lower.Contains("stop", StringComparison.Ordinal)) op = "stop";
                else if (lower.Contains("mute", StringComparison.Ordinal)) op = "mute";
                else if (lower.Contains("volup", StringComparison.Ordinal) || lower.Contains("volumeup", StringComparison.Ordinal)) op = "vol_up";
                else if (lower.Contains("voldown", StringComparison.Ordinal) || lower.Contains("volumedown", StringComparison.Ordinal)) op = "vol_down";
                else op = GetCfg(cfg, "command", "operation", "action");

                if (!string.IsNullOrWhiteSpace(op))
                {
                    return new DeckAction
                    {
                        Type = "media",
                        Parameters = new Dictionary<string, string> { ["command"] = op },
                    };
                }
            }

            // OBS
            if (lower.Contains("obs", StringComparison.Ordinal))
            {
                var parameters = new Dictionary<string, string>();
                if (lower.Contains("scene", StringComparison.Ordinal))
                {
                    parameters["command"] = "set_scene";
                    var scene = GetCfg(cfg, "scene", "sceneName");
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
                    var source = GetCfg(cfg, "source", "sourceName", "inputName");
                    if (!string.IsNullOrWhiteSpace(source)) parameters["source"] = source;
                }

                if (parameters.Count > 0)
                {
                    return new DeckAction { Type = "obs", Parameters = parameters };
                }
            }

            // Soundboard
            if (lower.Contains("sound", StringComparison.Ordinal) || lower.Contains("audioplay", StringComparison.Ordinal))
            {
                var file = GetCfg(cfg, "file", "filePath", "soundFile", "path");
                if (!string.IsNullOrWhiteSpace(file))
                {
                    return new DeckAction
                    {
                        Type = "soundboard",
                        Parameters = new Dictionary<string, string> { ["file"] = file },
                    };
                }
            }

            // HTTP / Webhook
            if (lower.Contains("http", StringComparison.Ordinal) || lower.Contains("webhook", StringComparison.Ordinal))
            {
                var url = GetCfg(cfg, "url", "uri", "endpoint");
                if (!string.IsNullOrWhiteSpace(url))
                {
                    var parameters = new Dictionary<string, string>
                    {
                        ["url"] = url,
                        ["method"] = GetCfg(cfg, "method") ?? "POST",
                    };
                    var body = GetCfg(cfg, "body", "payload");
                    if (!string.IsNullOrWhiteSpace(body)) parameters["body"] = body;
                    return new DeckAction { Type = "http", Parameters = parameters };
                }
            }

            return null;
        }

        private static Dictionary<string, string> ParseConfiguration(JsonElement actionEl)
        {
            var result = new Dictionary<string, string>(StringComparer.OrdinalIgnoreCase);

            if (actionEl.TryGetProperty("Configuration", out var cfgEl))
            {
                if (cfgEl.ValueKind == JsonValueKind.String)
                {
                    var raw = cfgEl.GetString();
                    if (!string.IsNullOrWhiteSpace(raw) && raw.TrimStart().StartsWith('{'))
                    {
                        try
                        {
                            using var cfgDoc = JsonDocument.Parse(raw);
                            CopyFlatProperties(cfgDoc.RootElement, result);
                        }
                        catch (JsonException) { }
                    }
                }
                else if (cfgEl.ValueKind == JsonValueKind.Object)
                {
                    CopyFlatProperties(cfgEl, result);
                }
            }

            if (actionEl.TryGetProperty("Parameters", out var paramsEl) && paramsEl.ValueKind == JsonValueKind.Object)
            {
                CopyFlatProperties(paramsEl, result);
            }

            // Also copy direct scalar fields on the action element as fallback.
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

        private static string? GetCfg(Dictionary<string, string> cfg, params string[] keys)
        {
            foreach (var key in keys)
            {
                if (cfg.TryGetValue(key, out var val) && !string.IsNullOrWhiteSpace(val))
                    return val.Trim();
            }
            return null;
        }

        private static string? ExtractLabel(JsonElement btnEl)
        {
            var direct = GetString(btnEl, "Label", "Title", "Name");
            if (!string.IsNullOrWhiteSpace(direct)) return direct;

            if (btnEl.TryGetProperty("LabelOff", out var labelOff))
            {
                if (labelOff.ValueKind == JsonValueKind.String)
                    return labelOff.GetString();
                if (labelOff.ValueKind == JsonValueKind.Object)
                    return GetString(labelOff, "LabelText", "Text");
            }
            return null;
        }

        private static string? ExtractIconDataUrl(JsonElement btnEl, Dictionary<string, ZipArchiveEntry> safeEntries)
        {
            var iconRef = GetString(btnEl, "IconOff", "Icon", "IconPath");
            if (string.IsNullOrWhiteSpace(iconRef)) return null;

            if (iconRef.StartsWith("data:image/", StringComparison.OrdinalIgnoreCase))
                return iconRef.Length <= MaxIconBytes * 2 ? iconRef : null;

            var normalizedRef = ElgatoProfileImporter.NormalizeEntryPath(iconRef);
            if (normalizedRef == null) return null;

            if (!safeEntries.TryGetValue(normalizedRef, out var entry))
            {
                var fileName = Path.GetFileName(normalizedRef);
                entry = safeEntries.FirstOrDefault(kv =>
                    Path.GetFileName(kv.Key).Equals(fileName, StringComparison.OrdinalIgnoreCase)).Value;
            }
            if (entry == null || entry.Length <= 0 || entry.Length > MaxIconBytes) return null;

            var ext = Path.GetExtension(entry.FullName).ToLowerInvariant();
            var mime = ext switch
            {
                ".png" => "image/png",
                ".jpg" or ".jpeg" => "image/jpeg",
                ".webp" => "image/webp",
                ".svg" => "image/svg+xml",
                _ => null,
            };
            if (mime == null) return null;

            using var stream = entry.Open();
            using var ms = new MemoryStream();
            var buffer = new byte[16 * 1024];
            int total = 0;
            int read;
            while ((read = stream.Read(buffer, 0, buffer.Length)) > 0)
            {
                total += read;
                if (total > MaxIconBytes) return null;
                ms.Write(buffer, 0, read);
            }
            return $"data:{mime};base64,{Convert.ToBase64String(ms.ToArray())}";
        }

        private static List<JsonElement> ExtractFolders(JsonElement root)
        {
            var folders = new List<JsonElement>();
            if (root.ValueKind == JsonValueKind.Array)
            {
                foreach (var item in root.EnumerateArray())
                {
                    if (item.ValueKind == JsonValueKind.Object)
                        CollectFoldersFromObject(item, folders);
                }
            }
            else if (root.ValueKind == JsonValueKind.Object)
            {
                CollectFoldersFromObject(root, folders);
            }
            return folders;
        }

        private static void CollectFoldersFromObject(JsonElement obj, List<JsonElement> dest)
        {
            if (TryGetArray(obj, out var profilesArr, "Profiles"))
            {
                foreach (var p in profilesArr.EnumerateArray())
                {
                    if (p.ValueKind == JsonValueKind.Object)
                        CollectFoldersFromObject(p, dest);
                }
                return;
            }

            if (TryGetArray(obj, out var foldersArr, "Folders"))
            {
                foreach (var f in foldersArr.EnumerateArray())
                {
                    if (f.ValueKind == JsonValueKind.Object)
                        dest.Add(f);
                }
                return;
            }

            if (obj.TryGetProperty("ActionButtons", out _) || obj.TryGetProperty("Buttons", out _))
            {
                dest.Add(obj);
            }
        }

        private static ZipArchiveEntry? FindPrimaryJsonEntry(Dictionary<string, ZipArchiveEntry> safeEntries)
        {
            string[] preferred = { "profiles.json", "macrodeck.json", "folders.json", "profile.json" };
            foreach (var name in preferred)
            {
                var found = safeEntries.FirstOrDefault(kv =>
                    Path.GetFileName(kv.Key).Equals(name, StringComparison.OrdinalIgnoreCase)).Value;
                if (found != null) return found;
            }
            return safeEntries.FirstOrDefault(kv =>
                kv.Key.EndsWith(".json", StringComparison.OrdinalIgnoreCase)).Value;
        }

        private static bool LooksLikeMacroDeckJson(ZipArchiveEntry entry)
        {
            if (entry.Length > MaxJsonBytes) return false;
            try
            {
                using var doc = ReadJsonDocument(entry);
                var raw = doc.RootElement.GetRawText();
                return raw.Contains("ActionButtons", StringComparison.OrdinalIgnoreCase) ||
                       raw.Contains("FolderId", StringComparison.OrdinalIgnoreCase) ||
                       raw.Contains("MacroDeck", StringComparison.OrdinalIgnoreCase);
            }
            catch (InvalidDataException) { return false; }
            catch (JsonException) { return false; }
        }

        private static JsonDocument ReadJsonDocument(ZipArchiveEntry entry)
        {
            if (entry.Length > MaxJsonBytes)
                throw new InvalidDataException("Arquivo JSON do Macro Deck excede o limite permitido.");
            using var s = entry.Open();
            return JsonDocument.Parse(s);
        }

        private static string BuildSafeProfileId(string rawId, string displayName, int seq)
        {
            var source = string.IsNullOrWhiteSpace(rawId) ? displayName : rawId;
            var sb = new StringBuilder("macrodeck_");
            foreach (var c in source.ToLowerInvariant())
            {
                if (char.IsAsciiLetterOrDigit(c) || c == '_' || c == '-')
                    sb.Append(c);
                else if (sb.Length > 0 && sb[^1] != '_')
                    sb.Append('_');
                if (sb.Length >= 48) break;
            }
            var candidate = sb.ToString().TrimEnd('_');
            if (candidate.Length <= "macrodeck_".Length)
                candidate = $"macrodeck_folder_{seq}";
            return StreamDeckConfigService.IsValidProfileId(candidate)
                ? candidate
                : $"macrodeck_folder_{seq}";
        }

        private static bool TryGetArray(JsonElement obj, out JsonElement array, params string[] names)
        {
            foreach (var name in names)
            {
                if (obj.TryGetProperty(name, out var prop) && prop.ValueKind == JsonValueKind.Array)
                {
                    array = prop;
                    return true;
                }
            }
            array = default;
            return false;
        }

        private static string? GetString(JsonElement obj, params string[] names)
        {
            foreach (var name in names)
            {
                if (obj.TryGetProperty(name, out var prop) && prop.ValueKind == JsonValueKind.String)
                {
                    var val = prop.GetString();
                    if (!string.IsNullOrWhiteSpace(val)) return val.Trim();
                }
            }
            return null;
        }

        private static int GetInt(JsonElement obj, int fallback, params string[] names)
        {
            foreach (var name in names)
            {
                if (obj.TryGetProperty(name, out var prop))
                {
                    if (prop.ValueKind == JsonValueKind.Number && prop.TryGetInt32(out var n))
                        return n;
                    if (prop.ValueKind == JsonValueKind.String &&
                        int.TryParse(prop.GetString(), NumberStyles.Integer, CultureInfo.InvariantCulture, out var parsed))
                        return parsed;
                }
            }
            return fallback;
        }
    }
}
